#!/usr/bin/env bash
# backfill-e2e.sh <repo-dir> <work-dir> <venv-python>
# Task 28 (ADR-0018) end-to-end proof on the real dev stack (Kafka, MinIO, PostgreSQL,
# TimescaleDB, Redis) with a real Temporal dev server (pinned by digest, harness only):
#   1. tenants T and U; predictions through the real ingestion-service, archived by the real
#      archival-worker; earlier archive days are copies of today's files with occurred_at moved back
#      (D-1, D-2 and D-20 for T, D-1 for U), so the archive holds several days;
#   2. the batch worker computes T's live series with baseline B1 (TenantDay); then T gets a newer
#      baseline B2;
#   3. the backfill pool (python -m batch_worker backfill-worker, logins fddp_backfill and
#      fddp_metrics_backfill): a running job whose cancel was requested stops before any day;
#      then jobs J1 (T, D-20..D, B2), J2 (T, D-1, B2), J4 (U, D, B1) and J5 (U, D-1, a baseline with
#      unusable statistics) are claimed by the pool's poller and run:
#      - at most one running job per tenant at any time; J2 starts only after J1 finished;
#      - J1's rows equal an independent computation over the same archive with B2 (5-minute windows
#        only for days inside the 14-day horizon), J2's equal J1's for the same day, and they differ
#        from the live series, which the jobs never change;
#      - J5 fails with error code baseline_unusable and its day; progress and expiry are recorded;
#      - rows carry their own tenant only; the reader sees them only through the view with T's
#        assertion; the purge deletes an expired job's rows and nothing else.
# Jobs are written by SQL as the model registry would (its validation, limits, cancel and audit
# are proven by its integration test against the real database; the gateway route by gateway-e2e).
set -euo pipefail
R="$(cd "${1:?repo}" && pwd)"; W="${2:?work dir}"; PY="${3:?venv python}"
H="$(cd "$(dirname "$0")" && pwd)"
TEMPORAL_IMAGE="temporalio/temporal:1.10.2@sha256:ab03d4a30532dab7c630599232e4c85b860e8bc874e0d3cb839855d7c373ac00"
TEMPORAL_NAME=fddp-harness-temporal-backfill
TEMPORAL_PORT=17433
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
BATCHENV=("${S3ENV[@]}" TEMPORAL_ADDRESS=127.0.0.1:$TEMPORAL_PORT BATCH_TASK_QUEUE=fddp-backfill-e2e-batch
          POSTGRES_USER=fddp_batch POSTGRES_PASSWORD=fddp_batch_local_only POSTGRES_SSLMODE=disable
          TIMESCALE_USER=fddp_metrics_batch TIMESCALE_PASSWORD=fddp_metrics_batch_local_only TIMESCALE_SSLMODE=disable)
BACKENV=("${S3ENV[@]}" TEMPORAL_ADDRESS=127.0.0.1:$TEMPORAL_PORT BACKFILL_TASK_QUEUE=fddp-backfill-e2e BACKFILL_POLL_SECONDS=2
         POSTGRES_USER=fddp_backfill POSTGRES_PASSWORD=fddp_backfill_local_only POSTGRES_SSLMODE=disable
         TIMESCALE_USER=fddp_metrics_backfill TIMESCALE_PASSWORD=fddp_metrics_backfill_local_only TIMESCALE_SSLMODE=disable)
# r38: the logins are set explicitly: run-acceptance.sh exports POSTGRES_USER=fddp_app and
# TIMESCALE_USER=fddp_metrics_app for every step, which override the pool's defaults (run #36).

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
S3LIB=$(cat <<'EOF'
from pyarrow import fs
S3 = fs.S3FileSystem(access_key="fddp_dev", secret_key="fddp_dev_local_only", region="us-east-1",
                     scheme="http", endpoint_override="localhost:9000")
def files(prefix):
    sel = fs.FileSelector(prefix, recursive=True, allow_not_found=True)
    return sorted(i.path for i in S3.get_file_info(sel) if i.type == fs.FileType.File and i.path.endswith(".parquet"))
EOF
)
withs3() { { printf '%s\n' "$S3LIB"; cat; } > "$1"; }  # withs3 <file> < body: the body may use S3 and files()
# rows.py <tenant>: archived rows of the tenant (all days)
withs3 rows.py <<'EOF'
import sys
import pyarrow.parquet as pq
print(sum(pq.ParquetFile(S3.open_input_file(p)).metadata.num_rows for p in files(f"fddp-raw-predictions/tenant_id={sys.argv[1]}")))
EOF
# days.py <tenant>: the tenant's date folders
withs3 days.py <<'EOF'
import sys
print(" ".join(sorted({p.split("/date=")[1].split("/")[0] for p in files(f"fddp-raw-predictions/tenant_id={sys.argv[1]}")})))
EOF
# shiftday.py <tenant> <day> <k>...: copies the day's archive files to day-k with occurred_at moved k days back
withs3 shiftday.py <<'EOF'
import sys
from datetime import date, timedelta
import pyarrow as pa, pyarrow.compute as pc, pyarrow.parquet as pq
tenant, day, ks = sys.argv[1], sys.argv[2], [int(k) for k in sys.argv[3:]]
src = files(f"fddp-raw-predictions/tenant_id={tenant}/date={day}")
if not src:
    sys.exit("no archive files to copy")
for k in ks:
    nd = (date.fromisoformat(day) - timedelta(days=k)).isoformat()
    for n, path in enumerate(src):
        t = pq.ParquetFile(S3.open_input_file(path)).read()
        col = t.column("occurred_at")
        moved = pc.subtract(col.cast(pa.int64()), k * 86400 * 10**9).cast(col.type)
        t = t.set_column(t.schema.get_field_index("occurred_at"), "occurred_at", moved)
        with S3.open_output_stream(f"fddp-raw-predictions/tenant_id={tenant}/date={nd}/shifted-{n}.parquet") as out:
            pq.write_table(t, out)
print(f"copied {len(src)} file(s) to {len(ks)} earlier day(s)")
EOF
# An independent computation of a job's rows: its own archive reading and grouping per day, then the
# frozen drift engine with the job's baseline, compared with drift_metrics_reprocess.
withs3 reprocheck.py <<'EOF'
import json, sys
from collections import defaultdict
from datetime import date, datetime, timezone
import psycopg, pyarrow as pa, pyarrow.parquet as pq
from drift_engine import BaselineStats, DetectorConfig, compute
tenant, version, job, baseline_id, days = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5:]
oltp = psycopg.connect(host="localhost", port=5432, dbname="fddp", user="fddp_dev", password="fddp_dev_local_only")
stats = oltp.execute("SELECT computed_stats FROM baselines WHERE id = %s", (baseline_id,)).fetchone()[0]
baseline = BaselineStats.from_dict(stats if isinstance(stats, dict) else json.loads(stats))
today = datetime.now(timezone.utc).date()
want = {}
for day in days:
    events = {}
    for path in files(f"fddp-raw-predictions/tenant_id={tenant}/date={day}"):
        t = pq.ParquetFile(S3.open_input_file(path)).read(
            columns=["model_version_id", "occurred_at", "kafka_partition", "kafka_offset", "features"])
        ns = t.column("occurred_at").cast(pa.int64()).to_pylist()
        for k, r in enumerate(t.drop_columns(["occurred_at"]).to_pylist()):
            if r["model_version_id"] == version:
                events[(r["kafka_partition"], r["kafka_offset"])] = (ns[k], r["features"])
    res = [("1h", 3600), ("1d", 86400)]
    if (today - date.fromisoformat(day)).days < 14:
        res.insert(0, ("5m", 300))
    for name, sec in res:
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
                        want[(name, start, fr.name, d.metric_type)] = (d.value, fr.window_count)
ts = psycopg.connect(host="localhost", port=5433, dbname="fddp_metrics", user="fddp_dev", password="fddp_dev_local_only")
got = {(r[0], int(r[1].timestamp()), r[2], r[3]): (r[4], r[5]) for r in ts.execute(
    "SELECT resolution, window_start, feature_name, metric_type, value, sample_count FROM drift_metrics_reprocess "
    "WHERE job_id = %s AND tenant_id = %s AND baseline_id = %s", (job, tenant, baseline_id)).fetchall()}
bad = [k for k in set(want) | set(got) if k not in want or k not in got
       or abs(want[k][0] - got[k][0]) > 1e-9 or want[k][1] != got[k][1]]
by = {r: sum(1 for k in got if k[0] == r) for r in ("5m", "1h", "1d")}
print(f"reprocess rows compared: {len(want)} expected, {len(got)} stored ({by}), {len(bad)} different {sorted(bad)[:3]}")
sys.exit(1 if bad or not want else 0)
EOF

# ---- 0. Temporal dev server (pinned), binaries ----
docker rm -f "$TEMPORAL_NAME" >/dev/null 2>&1 || true
docker run -d --name "$TEMPORAL_NAME" --network host "$TEMPORAL_IMAGE" \
  server start-dev --ip 127.0.0.1 --port $TEMPORAL_PORT --headless >/dev/null || fail "start Temporal"
wait_for 90 "Temporal dev server healthy ($TEMPORAL_IMAGE)" \
  docker exec "$TEMPORAL_NAME" temporal operator cluster health --address 127.0.0.1:$TEMPORAL_PORT
for m in apps/ingestion-service workers/archival-worker; do
  (cd "$R/$m" && go build -o "$W/$(basename "$m")" .) || fail "go build $m"
done
ok "built ingestion-service, archival-worker"

# ---- 1. tenants T and U, baseline B1 for both ----
T=$(q "SELECT gen_random_uuid()"); U=$(q "SELECT gen_random_uuid()")
MT=$(q "SELECT gen_random_uuid()"); VT=$(q "SELECT gen_random_uuid()")
MU=$(q "SELECT gen_random_uuid()"); VU=$(q "SELECT gen_random_uuid()")
KT="f28-$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')"; KU="f28-$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')"
( umask 077; printf '%s\n%s\n' "$KT" "$KU" > "$W/.api-keys" )  # for sanitize-results.py; the work dir is never uploaded
HT=$(printf '%s' "$KT" | sha256sum | cut -d' ' -f1); HU=$(printf '%s' "$KU" | sha256sum | cut -d' ' -f1)
SCHEMA='{"x":"number","c":"string","flag":"boolean"}'
STATS1='{"format_version":1,"features":{"x":{"feature_type":"numeric","bin_edges":[-1.28,-0.84,-0.52,-0.25,0.0,0.25,0.52,0.84,1.28],"counts":[10,10,10,10,10,10,10,10,10,10]},"c":{"feature_type":"categorical","counts":{"a":34,"b":33,"c":33}},"flag":{"feature_type":"categorical","counts":{"true":30,"false":70}}}}'
# B2: the "retrained" reference, centred near the data (x ~ N(1, 1)) with other category shares.
STATS2='{"format_version":1,"features":{"x":{"feature_type":"numeric","bin_edges":[-0.28,0.16,0.48,0.75,1.0,1.25,1.52,1.84,2.28],"counts":[10,10,10,10,10,10,10,10,10,10]},"c":{"feature_type":"categorical","counts":{"a":50,"b":25,"c":25}},"flag":{"feature_type":"categorical","counts":{"true":50,"false":50}}}}'
q "INSERT INTO tenants (id,name,tier,region) VALUES ('$T','f28-t','free','eu'),('$U','f28-u','free','eu');
   INSERT INTO models (id,tenant_id,name) VALUES ('$MT','$T','f28'),('$MU','$U','f28');
   INSERT INTO model_versions (id,model_id,tenant_id,version_label,feature_schema,status)
     VALUES ('$VT','$MT','$T','v1','$SCHEMA','active'),('$VU','$MU','$U','v1','$SCHEMA','active');
   INSERT INTO api_keys (tenant_id,hashed_key,scopes) VALUES ('$T','$HT','{ingest}'),('$U','$HU','{ingest}')" >/dev/null
baseline() {  # baseline <tenant> <version> <stats-json> -> id (statistics ready)
  local b; b=$(q "INSERT INTO baselines (model_version_id,tenant_id,type,reference_pointer) VALUES ('$2','$1','static','s3://b/k') RETURNING id")
  q "UPDATE baselines SET computed_stats = '$3' WHERE id = '$b'" >/dev/null; echo "$b"
}
B1T=$(baseline "$T" "$VT" "$STATS1"); B1U=$(baseline "$U" "$VU" "$STATS1")
ok "tenants T=$T U=$U with baseline B1"

# ---- 2. ingest and archive today; earlier days are copies ----
env POSTGRES_USER=fddp_app POSTGRES_PASSWORD=fddp_app_local_only REDIS_PASSWORD=fddp_dev_local_only PORT=18580 \
  "$W/ingestion-service" > logs/ingestion.log 2>&1 & PIDS+=($!)
URL=http://localhost:18580/v1/predictions
wait_for 60 "ingestion-service listening" bash -c "curl -s -o /dev/null -w '%{http_code}' -X POST $URL | grep -qv '^000$'"
env "${S3ENV[@]}" ARCHIVE_FLUSH_INTERVAL=2s ARCHIVE_RETENTION_ENABLED=false "$W/archival-worker" > logs/archival.log 2>&1 & PIDS+=($!)
"$PY" -I post.py "$URL" "$KT" "$MT" "$VT" 120 21 1.0 || fail "posting T's events"
"$PY" -I post.py "$URL" "$KU" "$MU" "$VU" 60 22 0.0 || fail "posting U's events"
wait_for 120 "T's 120 and U's 60 events archived" bash -c "[ \"\$($PY -I $W/rows.py $T)\" = 120 ] && [ \"\$($PY -I $W/rows.py $U)\" = 60 ]"
PD=$("$PY" -I days.py "$T" | tr ' ' '\n' | tail -1)
[ "$("$PY" -I days.py "$T")" = "$PD" ] || fail "T's events span two days ($("$PY" -I days.py "$T")); run again after midnight UTC"
"$PY" -I shiftday.py "$T" "$PD" 1 2 20 || fail "copy T's day"
"$PY" -I shiftday.py "$U" "$("$PY" -I days.py "$U" | tr ' ' '\n' | tail -1)" 1 || fail "copy U's day"
dayback() { date -u -d "$PD - $1 day" +%F; }
D1=$(dayback 1); D2=$(dayback 2); D20=$(dayback 20)
[ "$("$PY" -I days.py "$T")" = "$D20 $D2 $D1 $PD" ] || fail "T's archive days: $("$PY" -I days.py "$T")"
ok "archive days for T: $D20 $D2 $D1 $PD (the last real, the others copies); for U: $D1 $PD"

# ---- 3. the live series of T with B1, then the newer baseline B2 ----
env "${BATCHENV[@]}" "$PY" -m batch_worker worker > logs/batch-worker.log 2>&1 & PIDS+=($!)
wait_for 60 "batch worker running" grep -q "worker running on task queue" logs/batch-worker.log
for D in $D20 $D2 $D1 $PD; do
  out=$(env "${BATCHENV[@]}" "$PY" -m batch_worker run-day --tenant "$T" --version "$VT" --day "$D") || fail "run-day T $D: $out"
  echo "$out" | grep -q '"status": "done"' || fail "run-day T $D: $out"
done
LIVE() { tq "SELECT count(*) || ':' || md5(coalesce(string_agg(x, '|' ORDER BY x), '')) FROM (
          SELECT feature_name||metric_type||computed_by||window_start||value||sample_count AS x FROM drift_metrics WHERE model_version_id IN ('$VT','$VU')
          UNION ALL SELECT feature_name||metric_type||resolution||window_start||value||sample_count FROM drift_metrics_rollups WHERE model_version_id IN ('$VT','$VU')) s"; }
BEFORE=$(LIVE)
ok "T's live series computed with B1 for 4 days (${BEFORE%%:*} rows)"
sleep 1
B2=$(baseline "$T" "$VT" "$STATS2")
B3=$(baseline "$U" "$VU" '{"format_version":99,"features":{}}')  # statistics the drift engine cannot use
ok "T's newer baseline B2=$B2; U's unusable baseline B3"

# ---- 4. the backfill pool; a running job whose cancel was requested stops before any day ----
J3=$(q "INSERT INTO reprocess_jobs (tenant_id, model_id, model_version_id, baseline_id, from_day, to_day, days_total, status, started_at, cancel_requested)
        VALUES ('$U', '$MU', '$VU', '$B1U', '$D1', '$PD', 2, 'running', now(), true) RETURNING id")
env "${BACKENV[@]}" "$PY" -m batch_worker backfill-worker > logs/backfill-worker.log 2>&1 & PIDS+=($!)
wait_for 60 "backfill worker running" grep -q "backfill worker running on task queue fddp-backfill-e2e" logs/backfill-worker.log
grep -q "as fddp_backfill" logs/backfill-worker.log && grep -q "as fddp_metrics_backfill" logs/backfill-worker.log || fail "the backfill pool does not use its own logins"
wait_for 90 "the cancelled running job J3 finished as cancelled" bash -c "[ \"\$(PGPASSWORD=fddp_dev_local_only psql -X -q -tA -h localhost -U fddp_dev -d fddp -c \"SELECT status FROM reprocess_jobs WHERE id = '$J3'\")\" = cancelled ]"
[ "$(q "SELECT days_done || '|' || (finished_at IS NOT NULL) FROM reprocess_jobs WHERE id = '$J3'")" = "0|true" ] || fail "J3 progress"
[ "$(tq "SELECT count(*) FROM drift_metrics_reprocess WHERE job_id = '$J3'")" = 0 ] || fail "J3 wrote rows"
grep -q "backfill job resumed: job=$J3" logs/backfill-worker.log || fail "the running job J3 was not resumed by the poller"
ok "a running job with a requested cancel is resumed and stops before its first day (0 rows)"

# ---- 5. four jobs through the poller ----
newjob() {  # newjob <tenant> <model> <version> <baseline> <from> <to>
  local n; n=$(( ( $(date -u -d "$6" +%s) - $(date -u -d "$5" +%s) ) / 86400 + 1 ))
  q "INSERT INTO reprocess_jobs (tenant_id, model_id, model_version_id, baseline_id, from_day, to_day, days_total)
     VALUES ('$1', '$2', '$3', '$4', '$5', '$6', $n) RETURNING id"
}
J1=$(newjob "$T" "$MT" "$VT" "$B2" "$D20" "$PD"); sleep 0.2
J2=$(newjob "$T" "$MT" "$VT" "$B2" "$D1" "$D1"); sleep 0.2
J4=$(newjob "$U" "$MU" "$VU" "$B1U" "$PD" "$PD"); sleep 0.2
J5=$(newjob "$U" "$MU" "$VU" "$B3" "$D1" "$D1")
# Each sample is one statement, so one snapshot: the most running jobs of one
# tenant, the number of second jobs (J2, J5) that have left 'pending' while
# their tenant's first job (J1, J4) is still pending or running, and the jobs
# not yet finished. (started_at and finished_at are each now(), the start of
# their own transaction, so they cannot order two transactions: r47.)
MAXR=0; EARLY=0; deadline=$((SECONDS + 600))
while :; do
  IFS='|' read -r r e left <<< "$(q "SELECT
      (SELECT coalesce(max(n), 0) FROM (SELECT count(*) n FROM reprocess_jobs WHERE status = 'running' AND tenant_id IN ('$T','$U') GROUP BY tenant_id) s),
      (SELECT count(*) FROM reprocess_jobs a JOIN reprocess_jobs b ON (a.id, b.id) IN (('$J1'::uuid, '$J2'::uuid), ('$J4'::uuid, '$J5'::uuid))
        WHERE a.status IN ('pending','running') AND b.status <> 'pending'),
      (SELECT count(*) FROM reprocess_jobs WHERE id IN ('$J1','$J2','$J4','$J5') AND status IN ('pending','running'))")"
  [ "$r" -gt "$MAXR" ] && MAXR=$r
  [ "$e" -gt "$EARLY" ] && EARLY=$e
  [ "$left" = 0 ] && break
  [ $SECONDS -ge $deadline ] && fail "jobs still pending or running after 600 s: $(q "SELECT string_agg(status || ':' || days_done, ' ') FROM reprocess_jobs WHERE id IN ('$J1','$J2','$J4','$J5')")"
  sleep 0.1
done
[ "$MAXR" -le 1 ] || fail "a tenant had $MAXR running jobs at once"
[ "$EARLY" = 0 ] || fail "a tenant's second job left 'pending' while its first was still pending or running"
# Claims are separate transactions in sequence, so their now() values are ordered.
[ "$(q "SELECT (SELECT started_at FROM reprocess_jobs WHERE id = '$J2') > (SELECT started_at FROM reprocess_jobs WHERE id = '$J1')
          AND (SELECT started_at FROM reprocess_jobs WHERE id = '$J5') > (SELECT started_at FROM reprocess_jobs WHERE id = '$J4')")" = t ] \
  || fail "a tenant's second job was claimed before its first"
ok "all jobs finished; at most one running job per tenant; each tenant's jobs ran in order"
st() { q "SELECT status || '|' || days_done || '/' || days_total || '|' || coalesce(error_code, '-') || '|' || coalesce(error_day::text, '-') FROM reprocess_jobs WHERE id = '$1'"; }
[ "$(st "$J1")" = "completed|21/21|-|-" ] || fail "J1: $(st "$J1")"
[ "$(st "$J2")" = "completed|1/1|-|-" ] || fail "J2: $(st "$J2")"
[ "$(st "$J4")" = "completed|1/1|-|-" ] || fail "J4: $(st "$J4")"
[ "$(st "$J5")" = "failed|0/1|baseline_unusable|$D1" ] || fail "J5: $(st "$J5")"
ok "J1 completed 21/21, J2 and J4 completed, J5 failed with baseline_unusable on $D1"
[ "$(q "SELECT bool_and(expires_at BETWEEN finished_at + interval '89 days' AND finished_at + interval '91 days' AND started_at IS NOT NULL) FROM reprocess_jobs WHERE id IN ('$J1','$J2','$J4','$J5')")" = t ] \
  || fail "start, finish or expiry not recorded"
ok "start, finish and expiry (90 days) recorded"

# ---- 6. the results ----
"$PY" -I reprocheck.py "$T" "$VT" "$J1" "$B2" "$D20" "$D2" "$D1" "$PD" || fail "J1's rows differ from a direct computation with B2"
ok "J1's rows equal an independent computation over the archive with B2"
[ "$(tq "SELECT count(*) FROM drift_metrics_reprocess WHERE job_id = '$J1' AND resolution = '5m' AND window_start < '$D20'::date + 1")" = 0 ] \
  && [ "$(tq "SELECT count(*) FROM drift_metrics_reprocess WHERE job_id = '$J1' AND resolution = '1d' AND window_start = '$D20'::date")" -gt 0 ] \
  || fail "day $D20 (outside the 14-day horizon): 5-minute rows present or daily rows missing"
[ "$(tq "SELECT count(DISTINCT date_trunc('day', window_start, 'UTC')) FROM drift_metrics_reprocess WHERE job_id = '$J1'")" = 4 ] || fail "J1 wrote rows for days without data"
ok "no 5-minute rows for $D20 (hourly and daily only); rows only for the 4 days with data"
SAME() { tq "SELECT md5(string_agg(feature_name||metric_type||resolution||window_start||value||sample_count, '|' ORDER BY feature_name, metric_type, resolution, window_start))
             FROM drift_metrics_reprocess WHERE job_id = '$1' AND window_start >= '$D1'::date AND window_start < '$D1'::date + 1"; }
[ "$(SAME "$J1")" = "$(SAME "$J2")" ] || fail "J2's rows for $D1 differ from J1's (same baseline, same day)"
ok "J2 reproduces J1's rows for $D1"
DIFF=$(tq "SELECT count(*) FROM drift_metrics_reprocess p JOIN drift_metrics_rollups r ON r.model_version_id = p.model_version_id AND r.feature_name = p.feature_name
             AND r.metric_type = p.metric_type AND r.resolution = p.resolution AND r.window_start = p.window_start
            WHERE p.job_id = '$J1' AND p.resolution = '1d' AND abs(p.value - r.value) > 1e-9")
[ "$DIFF" -gt 0 ] || fail "J1's daily values equal the live B1 values: the job's baseline was not used"
[ "$(LIVE)" = "$BEFORE" ] || fail "the live series changed"
ok "J1's daily values differ from the live (B1) values in $DIFF rows; the live series is unchanged"
[ "$(tq "SELECT count(*) FILTER (WHERE job_id = '$J1' AND tenant_id <> '$T') + count(*) FILTER (WHERE job_id = '$J4' AND tenant_id <> '$U') + count(*) FILTER (WHERE job_id IN ('$J1','$J2') AND model_version_id <> '$VT') FROM drift_metrics_reprocess")" = 0 ] \
  || fail "a job wrote another tenant's or version's rows"
[ "$(tq "SELECT count(*) FROM drift_metrics_reprocess WHERE job_id = '$J5'")" = 0 ] || fail "the failed job J5 wrote rows"
ok "every job's rows carry its own tenant and version; the failed job wrote nothing"

# ---- 7. the reader: only through the view, only with a verified tenant ----
rq() { PGPASSWORD=fddp_metrics_reader_local_only psql -X -q -v ON_ERROR_STOP=1 -tA -h localhost -p 5433 -U fddp_metrics_reader -d fddp_metrics "$@"; }
TOK=$("$PY" -I "$H/assertions.py" mint "$T" fddp_metrics_reader) || fail "mint an assertion"
N1=$(tq "SELECT count(*) FROM drift_metrics_reprocess WHERE job_id IN ('$J1','$J2')")
SEEN=$(rq -c "BEGIN" -c "SELECT fddp_auth.begin_tenant('$TOK')" -c "SELECT count(*) FILTER (WHERE job_id IN ('$J1','$J2')) || '|' || count(*) FILTER (WHERE tenant_id <> '$T') FROM drift_metrics_reprocess_reader_v" -c "COMMIT" | tail -1)
[ "$SEEN" = "$N1|0" ] || fail "the reader's view with T's assertion: $SEEN, want $N1|0"
ok "the reader sees T's $N1 reprocess rows through the view with T's assertion, and no other tenant's"

# ---- 8. expiry ----
N4=$(tq "SELECT count(*) FROM drift_metrics_reprocess WHERE job_id = '$J4'")
[ "$N4" -gt 0 ] || fail "J4 has no rows"
q "UPDATE reprocess_jobs SET expires_at = now() - interval '1 minute' WHERE id = '$J4'" >/dev/null
out=$(env "${BACKENV[@]}" "$PY" -m batch_worker backfill-purge) || fail "backfill-purge: $out"
echo "$out" | grep -q '"jobs": [1-9]' || fail "backfill-purge: $out"
[ "$(tq "SELECT count(*) FROM drift_metrics_reprocess WHERE job_id = '$J4'")" = 0 ] || fail "J4's rows survived the purge"
[ "$(tq "SELECT count(*) FROM drift_metrics_reprocess WHERE job_id IN ('$J1','$J2')")" = "$N1" ] || fail "the purge deleted a live job's rows"
[ "$(q "SELECT results_purged_at IS NOT NULL FROM reprocess_jobs WHERE id = '$J4'")" = t ] || fail "J4 not marked purged"
ok "the purge deleted the expired job's $N4 rows only ($out)"

grep -q "backfill job started: job=$J1" logs/backfill-worker.log && grep -q "backfill job completed: job=$J1" logs/backfill-worker.log \
  || fail "the job's start and completion were not logged"
if grep -E -q '"x":|"features"|"c": "[abc]"|fddp_[a-z_]*_local_only' logs/backfill-worker.log; then
  fail "a feature value or a password reached the backfill worker's log"; fi
echo "backfill e2e: all checks passed"
