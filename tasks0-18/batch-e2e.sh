#!/usr/bin/env bash
# batch-e2e.sh <repo-dir> <work-dir> <venv-python>
# Task 26 (ADR-0016) end-to-end proof on the real dev stack (Kafka, MinIO, PostgreSQL,
# TimescaleDB, Redis) with a real Temporal dev server (pinned by digest, harness only):
#   1. predictions of two tenants (T and U) go through the real ingestion-service, the real
#      archival-worker writes them to MinIO, the real stream-worker writes their 5-min windows;
#   2. the batch worker (python -m batch_worker worker) registers its schedules with Temporal;
#   3. a TenantDay for T recomputes T's day from the archive:
#      - every batch 5-min window equals the stream's (same features, metrics, values, counts);
#      - hourly and daily rollups equal a separate direct computation over the same events;
#      - no row of tenant U is written; a re-run changes nothing;
#   4. the reader sees rollups only through the view, only with a verified tenant (Task 25);
#   5. NightlyBatch for the same day completes with no failed target;
#   6. the Purge workflow deletes 5-min rows older than 14 days and hourly rows older than 90,
#      keeps newer rows and every daily row.
# The ingestion-service runs as fddp_app here (the kits' login, not cut over, ADR-0015): this
# proof is about the batch path; the gateway path is proven by gateway-e2e and e2e-chain.
# Every check prints "OK ..." or exits non-zero with the reason. Passwords are the repository's
# *_local_only placeholders for throw-away containers.
set -euo pipefail
R="$(cd "${1:?repo}" && pwd)"; W="${2:?work dir}"; PY="${3:?venv python}"
H="$(cd "$(dirname "$0")" && pwd)"
TEMPORAL_IMAGE="temporalio/temporal:1.10.2@sha256:ab03d4a30532dab7c630599232e4c85b860e8bc874e0d3cb839855d7c373ac00"
TEMPORAL_NAME=fddp-harness-temporal
TEMPORAL_PORT=17233
rm -rf "$W" && mkdir -p "$W/logs" && cd "$W"

q()  { PGPASSWORD=fddp_dev_local_only psql -X -q -v ON_ERROR_STOP=1 -tA -h localhost -p 5432 -U fddp_dev -d fddp -c "$1"; }
tq() { PGPASSWORD=fddp_dev_local_only psql -X -q -v ON_ERROR_STOP=1 -tA -h localhost -p 5433 -U fddp_dev -d fddp_metrics -c "$1"; }
fail() { echo "FAIL: $*"; for f in logs/*.log; do echo "--- $f (tail)"; tail -n 30 "$f"; done; exit 1; }
ok() { echo "OK $*"; }
PIDS=()
stop_all() {
  for p in "${PIDS[@]:-}"; do [ -n "$p" ] && kill "$p" 2>/dev/null || true; done; wait 2>/dev/null || true
  docker logs "$TEMPORAL_NAME" > logs/temporal.log 2>&1 || true
  docker rm -f "$TEMPORAL_NAME" >/dev/null 2>&1 || true
}
trap stop_all EXIT
wait_for() {  # wait_for <seconds> <description> <command...>
  local deadline=$((SECONDS + $1)) what="$2"; shift 2
  until "$@" >/dev/null 2>&1; do [ $SECONDS -ge $deadline ] && fail "timed out waiting for: $what"; sleep 2; done
  ok "$what"
}

S3ENV=(ARCHIVE_S3_ENDPOINT=http://localhost:9000 ARCHIVE_S3_ACCESS_KEY_ID=fddp_dev ARCHIVE_S3_SECRET_ACCESS_KEY=fddp_dev_local_only ARCHIVE_BUCKET=fddp-raw-predictions)
BATCHENV=("${S3ENV[@]}" TEMPORAL_ADDRESS=127.0.0.1:$TEMPORAL_PORT BATCH_TASK_QUEUE=fddp-batch-e2e
          POSTGRES_USER=fddp_batch POSTGRES_PASSWORD=fddp_batch_local_only POSTGRES_SSLMODE=disable
          TIMESCALE_USER=fddp_metrics_batch TIMESCALE_PASSWORD=fddp_metrics_batch_local_only TIMESCALE_SSLMODE=disable)

# ---- helpers ----
cat > post.py <<'EOF'
import json, random, sys, urllib.request, urllib.error
url, key, model, version, n, seed, shift = sys.argv[1:8]
rnd = random.Random(int(seed))
for i in range(int(n)):
    ev = {"features": {"x": rnd.gauss(float(shift), 1.0), "c": rnd.choice(["a", "b", "c"]),
                       "flag": rnd.random() < 0.3}, "prediction": {"score": rnd.random()}}
    body = json.dumps({"model_id": model, "model_version_id": version, "events": [ev]}).encode()
    req = urllib.request.Request(url, data=body, method="POST",
                                 headers={"Content-Type": "application/json", "X-Api-Key": key})
    try:
        with urllib.request.urlopen(req, timeout=15) as r:
            code = r.status
    except urllib.error.HTTPError as e:
        code = e.code
    if code != 202:
        sys.exit(f"event {i}: HTTP {code}")
print(f"posted {n}")
EOF
cat > rows.py <<'EOF'
import sys
import pyarrow.parquet as pq
from pyarrow import fs
s3 = fs.S3FileSystem(access_key="fddp_dev", secret_key="fddp_dev_local_only", region="us-east-1",
                     scheme="http", endpoint_override="localhost:9000")
sel = fs.FileSelector(f"fddp-raw-predictions/tenant_id={sys.argv[1]}", recursive=True, allow_not_found=True)
print(sum(pq.ParquetFile(s3.open_input_file(i.path)).metadata.num_rows
          for i in s3.get_file_info(sel) if i.type == fs.FileType.File and i.path.endswith(".parquet")))
EOF
# An independent computation of the rollups: its own archive reading and hour/day grouping,
# then the frozen drift engine (EDD §18), compared with what the batch worker stored.
cat > rollcheck.py <<'EOF'
import json, sys
from collections import defaultdict
from datetime import datetime, timezone
import psycopg, pyarrow as pa, pyarrow.parquet as pq
from pyarrow import fs
from drift_engine import BaselineStats, DetectorConfig, compute
tenant, version, day = sys.argv[1:4]
s3 = fs.S3FileSystem(access_key="fddp_dev", secret_key="fddp_dev_local_only", region="us-east-1",
                     scheme="http", endpoint_override="localhost:9000")
sel = fs.FileSelector(f"fddp-raw-predictions/tenant_id={tenant}/date={day}", recursive=True, allow_not_found=True)
events = {}
for i in s3.get_file_info(sel):
    if i.type != fs.FileType.File or not i.path.endswith(".parquet"):
        continue
    t = pq.ParquetFile(s3.open_input_file(i.path)).read(
        columns=["model_version_id", "occurred_at", "kafka_partition", "kafka_offset", "features"])
    ns = t.column("occurred_at").cast(pa.int64()).to_pylist()
    for k, r in enumerate(t.drop_columns(["occurred_at"]).to_pylist()):
        if r["model_version_id"] == version:
            events[(r["kafka_partition"], r["kafka_offset"])] = (ns[k], r["features"])
oltp = psycopg.connect(host="localhost", port=5432, dbname="fddp", user="fddp_dev", password="fddp_dev_local_only")
stats = oltp.execute("SELECT computed_stats FROM baselines WHERE tenant_id=%s AND model_version_id=%s "
                     "AND computed_stats IS NOT NULL ORDER BY created_at DESC, id DESC LIMIT 1", (tenant, version)).fetchone()[0]
baseline = BaselineStats.from_dict(stats if isinstance(stats, dict) else json.loads(stats))
want = {}
for res, sec in (("1h", 3600), ("1d", 86400)):
    groups = defaultdict(lambda: defaultdict(list))
    for ns, feats in events.values():
        start = (ns // 10**9) // sec * sec
        for f in feats:
            if f["kind"] == "numeric":
                groups[start][f["name"]].append(float(f["numeric"]))
            elif f["kind"] == "categorical":
                groups[start][f["name"]].append(f["categorical"])
            elif f["kind"] == "boolean":
                groups[start][f["name"]].append(bool(f["boolean"]))
    for start, data in groups.items():
        report = compute(dict(data), baseline, DetectorConfig())
        for fr in report.features:
            for d in fr.detector_results:
                if d.status == "ok" and d.value is not None:
                    want[(res, start, fr.name, d.metric_type)] = (d.value, fr.window_count)
ts = psycopg.connect(host="localhost", port=5433, dbname="fddp_metrics", user="fddp_dev", password="fddp_dev_local_only")
got = {(r[0], int(r[1].timestamp()), r[2], r[3]): (r[4], r[5]) for r in ts.execute(
    "SELECT resolution, window_start, feature_name, metric_type, value, sample_count FROM drift_metrics_rollups "
    "WHERE tenant_id=%s AND model_version_id=%s AND window_start >= %s::date AND window_start < %s::date + 1",
    (tenant, version, day, day)).fetchall()}
bad = [k for k in set(want) | set(got) if k not in want or k not in got
       or abs(want[k][0] - got[k][0]) > 1e-9 or want[k][1] != got[k][1]]
print(f"rollups compared: {len(want)} expected, {len(got)} stored, {len(bad)} different")
sys.exit(1 if bad or not want else 0)
EOF

# ---- 0. Temporal dev server (pinned), binaries ----
docker rm -f "$TEMPORAL_NAME" >/dev/null 2>&1 || true
docker run -d --name "$TEMPORAL_NAME" --network host "$TEMPORAL_IMAGE" \
  server start-dev --ip 127.0.0.1 --port $TEMPORAL_PORT --headless >/dev/null || fail "start Temporal"
wait_for 90 "Temporal dev server healthy ($TEMPORAL_IMAGE)" \
  docker exec "$TEMPORAL_NAME" temporal operator cluster health --address 127.0.0.1:$TEMPORAL_PORT
for m in apps/ingestion-service workers/archival-worker workers/stream-worker; do
  (cd "$R/$m" && go build -o "$W/$(basename "$m")" .) || fail "go build $m"
done
ok "built ingestion-service, archival-worker, stream-worker"

# ---- 1. tenants T and U: models, versions, API keys, ready baselines ----
T=$(q "SELECT gen_random_uuid()"); U=$(q "SELECT gen_random_uuid()")
MT=$(q "SELECT gen_random_uuid()"); VT=$(q "SELECT gen_random_uuid()")
MU=$(q "SELECT gen_random_uuid()"); VU=$(q "SELECT gen_random_uuid()")
KT="b26-$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')"; KU="b26-$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')"
( umask 077; printf '%s\n%s\n' "$KT" "$KU" > "$W/.api-keys" )  # for sanitize-results.py; the work dir is never uploaded
HT=$(printf '%s' "$KT" | sha256sum | cut -d' ' -f1); HU=$(printf '%s' "$KU" | sha256sum | cut -d' ' -f1)
SCHEMA='{"x":"number","c":"string","flag":"boolean"}'
STATS='{"format_version":1,"features":{"x":{"feature_type":"numeric","bin_edges":[-1.28,-0.84,-0.52,-0.25,0.0,0.25,0.52,0.84,1.28],"counts":[10,10,10,10,10,10,10,10,10,10]},"c":{"feature_type":"categorical","counts":{"a":34,"b":33,"c":33}},"flag":{"feature_type":"categorical","counts":{"true":30,"false":70}}}}'
q "INSERT INTO tenants (id,name,tier,region) VALUES ('$T','b26-t','free','eu'),('$U','b26-u','free','eu');
   INSERT INTO models (id,tenant_id,name) VALUES ('$MT','$T','b26'),('$MU','$U','b26');
   INSERT INTO model_versions (id,model_id,tenant_id,version_label,feature_schema,status)
     VALUES ('$VT','$MT','$T','v1','$SCHEMA','active'),('$VU','$MU','$U','v1','$SCHEMA','active');
   INSERT INTO api_keys (tenant_id,hashed_key,scopes) VALUES ('$T','$HT','{ingest}'),('$U','$HU','{ingest}');
   INSERT INTO baselines (model_version_id,tenant_id,type,reference_pointer) VALUES ('$VT','$T','static','s3://b/k'),('$VU','$U','static','s3://b/k')" >/dev/null
q "UPDATE baselines SET computed_stats = '$STATS' WHERE model_version_id IN ('$VT','$VU')" >/dev/null
[ "$(q "SELECT string_agg(stats_status, ',') FROM baselines WHERE model_version_id IN ('$VT','$VU')")" = "ready,ready" ] || fail "baselines not ready"
ok "tenants T=$T U=$U with ready baselines"

# ---- 2. ingest, archive, stream ----
env POSTGRES_USER=fddp_app POSTGRES_PASSWORD=fddp_app_local_only REDIS_PASSWORD=fddp_dev_local_only PORT=18380 \
  "$W/ingestion-service" > logs/ingestion.log 2>&1 & PIDS+=($!)
URL=http://localhost:18380/v1/predictions
wait_for 60 "ingestion-service listening" bash -c "curl -s -o /dev/null -w '%{http_code}' -X POST $URL | grep -qv '^000$'"
env "${S3ENV[@]}" ARCHIVE_FLUSH_INTERVAL=2s ARCHIVE_RETENTION_ENABLED=false "$W/archival-worker" > logs/archival.log 2>&1 & PIDS+=($!)
env POSTGRES_USER=fddp_stream POSTGRES_PASSWORD=fddp_stream_local_only TIMESCALE_PASSWORD=fddp_metrics_app_local_only \
    BRIDGE_PYTHON="$PY" BRIDGE_SCRIPT="$R/workers/stream-worker/bridge/drift_bridge.py" WINDOW_GRACE_PERIOD=5s \
  "$W/stream-worker" > logs/stream.log 2>&1 & PIDS+=($!)
"$PY" -I post.py "$URL" "$KT" "$MT" "$VT" 120 11 1.0 || fail "posting T's events"
"$PY" -I post.py "$URL" "$KU" "$MU" "$VU" 60 12 0.0 || fail "posting U's events"
POST_END=$(date +%s)
ok "posted 120 events for T and 60 for U (202)"
wait_for 120 "T's 120 and U's 60 events archived" bash -c "[ \"\$($PY -I $W/rows.py $T)\" = 120 ] && [ \"\$($PY -I $W/rows.py $U)\" = 60 ]"
# Every window closed: occurred_at is the server's ingestion time, so the last window ends at
# the next 5-minute boundary after the last post; the stream closes it after its 5 s grace.
CLOSE=$(( (POST_END / 300) * 300 + 300 + 45 ))
while [ "$(date +%s)" -lt "$CLOSE" ]; do sleep 5; done
streamed() { tq "SELECT count(*) || ':' || coalesce(sum(sample_count), 0) FROM drift_metrics WHERE model_version_id = '$1' AND computed_by = 'stream'"; }
deadline=$((SECONDS + 180)); prev=""
while :; do
  cur="$(streamed "$VT")/$(streamed "$VU")"
  case "$cur" in 0:*|*/0:*) ;; *) [ "$cur" = "$prev" ] && break ;; esac
  [ $SECONDS -ge $deadline ] && fail "the stream worker's windows for T and U did not settle ($cur)"
  prev="$cur"; sleep 15
done
ok "the stream worker wrote T's and U's windows (rows:samples $cur)"
DAYS=$(tq "SELECT string_agg(DISTINCT to_char(window_start AT TIME ZONE 'UTC', 'YYYY-MM-DD'), ' ') FROM drift_metrics WHERE model_version_id = '$VT' AND computed_by = 'stream'")
ok "stream windows on day(s): $DAYS"

# ---- 3. the batch worker: schedules, then T's day ----
env "${BATCHENV[@]}" "$PY" -m batch_worker worker > logs/batch-worker.log 2>&1 & PIDS+=($!)
wait_for 60 "batch worker running" grep -q "worker running on task queue" logs/batch-worker.log
for sid in fddp-batch-nightly fddp-batch-purge; do
  docker exec "$TEMPORAL_NAME" temporal schedule describe --schedule-id "$sid" --address 127.0.0.1:$TEMPORAL_PORT > "logs/schedule-$sid.log" 2>&1 \
    || fail "schedule $sid not registered"
done
grep -q "0 2 \* \* \*\|02:00\|hour.*2" logs/schedule-fddp-batch-nightly.log || echo "note: nightly schedule description: $(head -c 400 logs/schedule-fddp-batch-nightly.log)"
ok "schedules fddp-batch-nightly and fddp-batch-purge registered"
run_day() { env "${BATCHENV[@]}" "$PY" -m batch_worker run-day --tenant "$1" --version "$2" --day "$3"; }
for D in $DAYS; do
  out=$(run_day "$T" "$VT" "$D") || fail "run-day T $D: $out"
  echo "$out" | grep -q '"status": "done"' || fail "run-day T $D: $out"
  ok "TenantDay T $D: $out"
done
[ "$(tq "SELECT count(*) FROM drift_metrics WHERE model_version_id = '$VU' AND computed_by = 'batch'")" = 0 ] || fail "T's job wrote U's rows"
[ "$(tq "SELECT count(*) FROM drift_metrics_rollups WHERE model_version_id = '$VU'")" = 0 ] || fail "T's job wrote U's rollups"
ok "T's job wrote nothing for tenant U"

# Stream/batch parity for every window.
DIFF=$(tq "WITH s AS (SELECT feature_name f, metric_type m, window_start w, value v, sample_count n FROM drift_metrics WHERE model_version_id = '$VT' AND computed_by = 'stream'),
               b AS (SELECT feature_name f, metric_type m, window_start w, value v, sample_count n FROM drift_metrics WHERE model_version_id = '$VT' AND computed_by = 'batch')
          SELECT count(*) FROM s FULL JOIN b USING (f, m, w) WHERE s.v IS NULL OR b.v IS NULL OR abs(s.v - b.v) > 1e-9 OR s.n <> b.n")
NB=$(tq "SELECT count(*) FROM drift_metrics WHERE model_version_id = '$VT' AND computed_by = 'batch'")
[ "$NB" -gt 0 ] && [ "$DIFF" = 0 ] || fail "stream/batch parity: $DIFF of $NB rows differ"
ok "batch equals stream: $NB rows, every window, feature, metric, value and count"
for D in $DAYS; do "$PY" -I rollcheck.py "$T" "$VT" "$D" || fail "rollups of $D differ from a direct computation"; done
ok "hourly and daily rollups equal a direct computation over the same events"

SNAP() { tq "SELECT md5(string_agg(x, '|' ORDER BY x)) FROM (SELECT feature_name||metric_type||window_start||value||sample_count||computed_by x FROM drift_metrics WHERE model_version_id = '$VT' UNION ALL SELECT feature_name||metric_type||resolution||window_start||value||sample_count FROM drift_metrics_rollups WHERE model_version_id = '$VT') z"; }
BEFORE=$(SNAP)
for D in $DAYS; do run_day "$T" "$VT" "$D" > /dev/null || fail "re-run T $D"; done
[ "$(SNAP)" = "$BEFORE" ] || fail "a re-run changed T's rows"
ok "a re-run of the same day changes nothing"
for D in $DAYS; do run_day "$U" "$VU" "$D" > /dev/null || fail "run-day U $D"; done
[ "$(SNAP)" = "$BEFORE" ] || fail "U's job changed T's rows"
[ "$(tq "SELECT count(*) FROM drift_metrics WHERE model_version_id = '$VU' AND computed_by = 'batch'")" -gt 0 ] || fail "U's batch rows missing"
ok "U's day recomputed; T's rows unchanged"

# ---- 4. the reader: rollups only through the view, only with a verified tenant ----
rq() { PGPASSWORD=fddp_metrics_reader_local_only psql -X -q -v ON_ERROR_STOP=1 -tA -h localhost -p 5433 -U fddp_metrics_reader -d fddp_metrics "$@"; }
TOK=$("$PY" -I "$H/assertions.py" mint "$T" fddp_metrics_reader) || fail "mint an assertion"
[ "$(rq -c "SELECT count(*) FROM drift_metrics_rollups_reader_v")" = 0 ] || fail "the view shows rollups without a verified tenant"
SEEN=$(rq -c "BEGIN" -c "SELECT fddp_auth.begin_tenant('$TOK')" -c "SELECT count(*) || '|' || count(*) FILTER (WHERE tenant_id = '$T') FROM drift_metrics_rollups_reader_v" -c "COMMIT" | tail -1)
N=${SEEN%%|*}; [ "$N" -gt 0 ] && [ "$SEEN" = "$N|$N" ] || fail "the reader's view with T's assertion: $SEEN"
ok "the reader sees T's $N rollups through the view with T's assertion, and nothing without"

# ---- 5. NightlyBatch for the same day ----
for D in $DAYS; do
  out=$(env "${BATCHENV[@]}" "$PY" -m batch_worker nightly --day "$D") || fail "nightly $D: $out"
  echo "$out" | grep -q '"failed": 0' || fail "nightly $D: $out"
  ok "NightlyBatch $D: $out"
done
[ "$(SNAP)" = "$BEFORE" ] || fail "the nightly run changed T's rows"

# ---- 6. the purge (defaults 14 / 90 days) ----
OLD="now() - interval '20 days'"; NEW="now() - interval '10 days'"
tq "INSERT INTO drift_metrics VALUES ('$T','$VT','purge','psi',date_trunc('hour',$OLD),date_trunc('hour',$OLD)+interval '5 minutes',0.1,1,'stream'),
                                     ('$T','$VT','purge','psi',date_trunc('hour',$NEW),date_trunc('hour',$NEW)+interval '5 minutes',0.1,1,'batch');
    INSERT INTO drift_metrics_rollups VALUES
      ('$T','$VT','purge','psi','1h',date_trunc('hour',now()-interval '100 days'),date_trunc('hour',now()-interval '100 days')+interval '1 hour',0.1,1),
      ('$T','$VT','purge','psi','1h',date_trunc('hour',now()-interval '50 days'),date_trunc('hour',now()-interval '50 days')+interval '1 hour',0.1,1),
      ('$T','$VT','purge','psi','1d',date_trunc('day',now()-interval '400 days'),date_trunc('day',now()-interval '400 days')+interval '1 day',0.1,1)" >/dev/null
out=$(env "${BATCHENV[@]}" "$PY" -m batch_worker purge) || fail "purge: $out"
ok "Purge: $out"
[ "$(tq "SELECT string_agg(computed_by, ',' ORDER BY computed_by) FROM drift_metrics WHERE model_version_id = '$VT' AND feature_name = 'purge'")" = batch ] \
  || fail "5-min purge: the 20-day row must go, the 10-day row stay"
[ "$(tq "SELECT string_agg(resolution || ':' || (now() - window_start > interval '60 days'), ',' ORDER BY resolution, window_start) FROM drift_metrics_rollups WHERE model_version_id = '$VT' AND feature_name = 'purge'")" = "1d:true,1h:false" ] \
  || fail "rollup purge: the 100-day hourly row must go, the 50-day hourly and the daily rows stay"
ok "the purge removed the 20-day 5-min and 100-day hourly rows, kept the 10-day, 50-day and daily rows"
grep -q "day done" logs/batch-worker.log || fail "no day logged as done"
echo "batch e2e: all checks passed"
