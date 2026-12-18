#!/usr/bin/env bash
# concept-e2e.sh <repo-dir> <work-dir> <venv-python>
# Task 27 (ADR-0017) end-to-end proof on the real dev stack (Kafka, MinIO, PostgreSQL,
# TimescaleDB, Redis) with a real Temporal dev server (pinned by digest, harness only):
#   1. tenants T and U, each with a model version whose performance_spec has a binary target
#      with a score (is_fraud / fraud_score) and a multiclass target (segment);
#   2. predictions through the real ingestion-service (some with inline labels); delayed labels
#      through its POST /v1/ground-truth: partial labels, a correction, a label for an unknown
#      event and one naming tenant U's event with tenant T's key;
#   3. the real archival-worker archives predictions, a second instance (ARCHIVE_SOURCE=
#      ground_truth) archives the labels under ground_truth/;
#   4. ConceptDay for T: every stored metric equals a separate direct computation over the same
#      archived predictions and labels (latest label wins); the correction counts, the unknown
#      and the other tenant's event are unmatched; nothing is written for U; a re-run changes
#      nothing; with 20 seeded earlier days of accuracy 0.9 and today's 0.5, cusum_accuracy
#      reaches 5 today and stays below 5 on the seeded days;
#   5. the reader sees T's concept rows only through the view with T's assertion;
#   6. NightlyBatch runs ConceptDay for both tenants with no failed target.
# The ingestion-service runs as fddp_app (the kits' login, ADR-0015); the gateway path of
# POST /v1/ground-truth is proven by gateway-e2e (T23 decision matrix). A label older than the
# lookback is covered by the batch worker's unit tests (writing a 31-day-old archive is not
# possible through the real services).
set -euo pipefail
R="$(cd "${1:?repo}" && pwd)"; W="${2:?work dir}"; PY="${3:?venv python}"
H="$(cd "$(dirname "$0")" && pwd)"
TEMPORAL_IMAGE="temporalio/temporal:1.10.2@sha256:ab03d4a30532dab7c630599232e4c85b860e8bc874e0d3cb839855d7c373ac00"
TEMPORAL_NAME=fddp-harness-temporal-concept
TEMPORAL_PORT=17333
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
BATCHENV=("${S3ENV[@]}" TEMPORAL_ADDRESS=127.0.0.1:$TEMPORAL_PORT BATCH_TASK_QUEUE=fddp-concept-e2e BATCH_CONCEPT_MIN_LABELS=20
          POSTGRES_USER=fddp_batch POSTGRES_PASSWORD=fddp_batch_local_only POSTGRES_SSLMODE=disable
          TIMESCALE_USER=fddp_metrics_batch TIMESCALE_PASSWORD=fddp_metrics_batch_local_only TIMESCALE_SSLMODE=disable)

# ---- helpers ----
# post.py <url> <key> <model> <version> <n> <prefix> <out.json>: predictions; i < 10 carry inline
# labels. Truth: correct for i < 20, wrong for i >= 20 (is_fraud); segment wrong when i % 4 == 0.
cat > post.py <<'EOF'
import json, sys, urllib.request, urllib.error
url, key, model, version, n, out = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4], int(sys.argv[5]), sys.argv[6]
def send(path, body):
    req = urllib.request.Request(url + path, data=json.dumps(body).encode(), method="POST",
                                 headers={"Content-Type": "application/json", "X-Api-Key": key})
    try:
        with urllib.request.urlopen(req, timeout=15) as r:
            return r.status, json.loads(r.read() or b"{}")
    except urllib.error.HTTPError as e:
        return e.code, {}
segs = ["a", "b", "c"]
ids = []
for i in range(n):
    score = 0.9 if i % 2 else 0.1
    pred = {"fraud_score": score, "is_fraud": score >= 0.5, "segment": segs[i % 3]}
    ev = {"features": {"x": float(i)}, "prediction": pred}
    if i < 10:
        ev["ground_truth"] = {"is_fraud": pred["is_fraud"], "segment": segs[i % 3] if i % 4 else segs[(i + 1) % 3]}
    code, body = send("/v1/predictions", {"model_id": model, "model_version_id": version, "events": [ev]})
    if code != 202:
        sys.exit(f"prediction {i}: HTTP {code}")
    ids.append(body["event_id"])
json.dump(ids, open(out, "w"))
print(f"posted {n}")
EOF
# label.py <url> <key> <model> <version> <event-id> <json-labels>: one delayed label; prints the HTTP code
cat > label.py <<'EOF'
import json, sys, urllib.request, urllib.error
url, key, model, version, eid, labels = sys.argv[1:7]
body = {"model_id": model, "model_version_id": version, "event_id": eid, "labels": json.loads(labels)}
req = urllib.request.Request(url + "/v1/ground-truth", data=json.dumps(body).encode(), method="POST",
                             headers={"Content-Type": "application/json", "X-Api-Key": key})
try:
    with urllib.request.urlopen(req, timeout=15) as r:
        print(r.status)
except urllib.error.HTTPError as e:
    print(e.code)
EOF
# count.py <prefix> <tenant>: archived rows under <bucket>/<prefix>tenant_id=<tenant>/
cat > count.py <<'EOF'
import sys
import pyarrow.parquet as pq
from pyarrow import fs
s3 = fs.S3FileSystem(access_key="fddp_dev", secret_key="fddp_dev_local_only", region="us-east-1",
                     scheme="http", endpoint_override="localhost:9000")
sel = fs.FileSelector(f"fddp-raw-predictions/{sys.argv[1]}tenant_id={sys.argv[2]}", recursive=True, allow_not_found=True)
print(sum(pq.ParquetFile(s3.open_input_file(i.path)).metadata.num_rows
          for i in s3.get_file_info(sel) if i.type == fs.FileType.File and i.path.endswith(".parquet")))
EOF
# days.py <prefix> <tenant>: the date folders under <prefix>tenant_id=<tenant>/
cat > days.py <<'EOF'
import sys
from pyarrow import fs
s3 = fs.S3FileSystem(access_key="fddp_dev", secret_key="fddp_dev_local_only", region="us-east-1",
                     scheme="http", endpoint_override="localhost:9000")
sel = fs.FileSelector(f"fddp-raw-predictions/{sys.argv[1]}tenant_id={sys.argv[2]}", recursive=True, allow_not_found=True)
print(" ".join(sorted({p.split("/date=")[1].split("/")[0] for p in (i.path for i in s3.get_file_info(sel)) if "/date=" in p})))
EOF
# An independent computation of the concept metrics (its own archive reading, label merge and
# formulas), compared with what the batch worker stored for T.
cat > conceptcheck.py <<'EOF'
import sys
from collections import defaultdict
import psycopg, pyarrow as pa, pyarrow.parquet as pq
from pyarrow import fs
tenant, version = sys.argv[1:3]
s3 = fs.S3FileSystem(access_key="fddp_dev", secret_key="fddp_dev_local_only", region="us-east-1",
                     scheme="http", endpoint_override="localhost:9000")
def files(prefix):
    sel = fs.FileSelector(f"fddp-raw-predictions/{prefix}tenant_id={tenant}", recursive=True, allow_not_found=True)
    return [i.path for i in s3.get_file_info(sel) if i.type == fs.FileType.File and i.path.endswith(".parquet")]
def val(v):
    return {"boolean": v["boolean"], "categorical": v["categorical"], "numeric": v["numeric"]}.get(v["kind"])
preds, labels = {}, defaultdict(dict)
# Only the needed columns: other TIMESTAMP(NANOS) columns (observed_at) do not convert to datetime.
for p in files(""):
    t = pq.ParquetFile(s3.open_input_file(p)).read(
        columns=["event_id", "model_version_id", "occurred_at", "prediction", "has_ground_truth", "ground_truth_labels"])
    ns = t.column("occurred_at").cast(pa.int64()).to_pylist()
    for k, r in enumerate(t.drop_columns(["occurred_at"]).to_pylist()):
        if r["model_version_id"] != version:
            continue
        day = p.split("/date=")[1].split("/")[0]
        preds[r["event_id"]] = (day, {v["name"]: val(v) for v in r["prediction"]})
        if r["has_ground_truth"]:
            for v in r["ground_truth_labels"]:
                cur = labels[r["event_id"]].get(v["name"])
                if cur is None or (ns[k], -1, -1) > cur[0]:
                    labels[r["event_id"]][v["name"]] = ((ns[k], -1, -1), val(v))
for p in files("ground_truth/"):
    t = pq.ParquetFile(s3.open_input_file(p)).read(
        columns=["model_version_id", "prediction_event_id", "labels", "occurred_at", "kafka_partition", "kafka_offset"])
    ns = t.column("occurred_at").cast(pa.int64()).to_pylist()
    for k, r in enumerate(t.drop_columns(["occurred_at"]).to_pylist()):
        if r["model_version_id"] != version:
            continue
        order = (ns[k], r["kafka_partition"], r["kafka_offset"])
        for v in r["labels"]:
            cur = labels[r["prediction_event_id"]].get(v["name"])
            if cur is None or order > cur[0]:
                labels[r["prediction_event_id"]][v["name"]] = (order, val(v))
want = {}
by_day = defaultdict(list)
for eid, (day, pred) in preds.items():
    if eid in labels:
        by_day[day].append((pred, {n: v for n, (_, v) in labels[eid].items()}))
for day, rows in by_day.items():
    b = [(l["is_fraud"], p["fraud_score"]) for p, l in rows if "is_fraud" in l]
    n = len(b)
    want[(day, "is_fraud", "label_count")] = (n, n)
    if n >= 20:
        tp = sum(1 for y, s in b if y and s >= 0.5); fp = sum(1 for y, s in b if not y and s >= 0.5)
        fn = sum(1 for y, s in b if y and s < 0.5)
        want[(day, "is_fraud", "accuracy")] = (sum(1 for y, s in b if y == (s >= 0.5)) / n, n)
        if tp + fp + fn:
            want[(day, "is_fraud", "f1")] = (2 * tp / (2 * tp + fp + fn), n)
        pos = [s for y, s in b if y]; neg = [s for y, s in b if not y]
        if pos and neg:
            wins = sum(1.0 if a > c else 0.5 if a == c else 0.0 for a in pos for c in neg)
            want[(day, "is_fraud", "auc")] = (wins / (len(pos) * len(neg)), n)
        want[(day, "is_fraud", "brier")] = (sum((s - y) ** 2 for y, s in b) / n, n)
        bins = defaultdict(list)
        for y, s in b:
            bins[min(int(s * 10), 9)].append((y, s))
        want[(day, "is_fraud", "ece")] = (sum(len(v) / n * abs(sum(y for y, _ in v) / len(v) - sum(s for _, s in v) / len(v)) for v in bins.values()), n)
    m = [(l["segment"], p["segment"]) for p, l in rows if "segment" in l]
    n = len(m)
    want[(day, "segment", "label_count")] = (n, n)
    if n >= 20:
        want[(day, "segment", "accuracy")] = (sum(1 for a, c in m if a == c) / n, n)
        f1 = []
        for cl in sorted({a for a, _ in m} | {c for _, c in m}):
            tp = sum(1 for a, c in m if a == cl and c == cl); fp = sum(1 for a, c in m if a != cl and c == cl)
            fn = sum(1 for a, c in m if a == cl and c != cl)
            f1.append(2 * tp / (2 * tp + fp + fn))
        want[(day, "segment", "macro_f1")] = (sum(f1) / len(f1), n)
ts = psycopg.connect(host="localhost", port=5433, dbname="fddp_metrics", user="fddp_dev", password="fddp_dev_local_only")
days = sorted(by_day)
got = {(r[0].strftime("%Y-%m-%d"), r[1], r[2]): (r[3], r[4]) for r in ts.execute(
    "SELECT window_start AT TIME ZONE 'UTC', feature_name, metric_type, value, sample_count FROM drift_metrics_rollups "
    "WHERE tenant_id=%s AND model_version_id=%s AND resolution='1d' AND metric_type NOT LIKE 'cusum%%' "
    "AND to_char(window_start AT TIME ZONE 'UTC', 'YYYY-MM-DD') = ANY(%s)", (tenant, version, days)).fetchall()}
bad = [k for k in set(want) | set(got) if k not in want or k not in got
       or abs(want[k][0] - got[k][0]) > 1e-9 or want[k][1] != got[k][1]]
print(f"concept metrics compared: {len(want)} expected, {len(got)} stored, {len(bad)} different {sorted(bad)[:5]}")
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

# ---- 1. tenants T and U with performance specs ----
T=$(q "SELECT gen_random_uuid()"); U=$(q "SELECT gen_random_uuid()")
MT=$(q "SELECT gen_random_uuid()"); VT=$(q "SELECT gen_random_uuid()")
MU=$(q "SELECT gen_random_uuid()"); VU=$(q "SELECT gen_random_uuid()")
KT="c27-$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')"; KU="c27-$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')"
( umask 077; printf '%s\n%s\n' "$KT" "$KU" > "$W/.api-keys" )  # for sanitize-results.py; the work dir is never uploaded
HT=$(printf '%s' "$KT" | sha256sum | cut -d' ' -f1); HU=$(printf '%s' "$KU" | sha256sum | cut -d' ' -f1)
FS='{"x":"number"}'
PS='{"is_fraud":"boolean","fraud_score":"number","segment":"string"}'
# The registry-normalized form (the registry's PATCH and audit are proven by its integration test).
SPEC='{"targets":[{"label":"is_fraud","task":"binary","score":"fraud_score","positive":true,"threshold":0.5},{"label":"segment","task":"multiclass"}]}'
q "INSERT INTO tenants (id,name,tier,region) VALUES ('$T','c27-t','free','eu'),('$U','c27-u','free','eu');
   INSERT INTO models (id,tenant_id,name) VALUES ('$MT','$T','c27'),('$MU','$U','c27');
   INSERT INTO model_versions (id,model_id,tenant_id,version_label,feature_schema,prediction_schema,status,performance_spec)
     VALUES ('$VT','$MT','$T','v1','$FS','$PS','active','$SPEC'),('$VU','$MU','$U','v1','$FS','$PS','active','$SPEC');
   INSERT INTO api_keys (tenant_id,hashed_key,scopes) VALUES ('$T','$HT','{ingest}'),('$U','$HU','{ingest}')" >/dev/null
[ "$(PGPASSWORD=fddp_batch_local_only psql -X -q -tA -h localhost -U fddp_batch -d fddp -c "SELECT count(*) FROM list_concept_targets() WHERE model_version_id IN ('$VT','$VU')")" = 2 ] \
  || fail "list_concept_targets does not list T's and U's versions"
ok "tenants T=$T U=$U with performance specs"

# ---- 2. ingest predictions and labels; archive both ----
env POSTGRES_USER=fddp_app POSTGRES_PASSWORD=fddp_app_local_only REDIS_PASSWORD=fddp_dev_local_only PORT=18480 \
  "$W/ingestion-service" > logs/ingestion.log 2>&1 & PIDS+=($!)
URL=http://localhost:18480
wait_for 60 "ingestion-service listening" bash -c "curl -s -o /dev/null -w '%{http_code}' -X POST $URL/v1/predictions | grep -qv '^000$'"
grep -q "topic ground_truth.raw" logs/ingestion.log || fail "ingestion did not ensure ground_truth.raw"
env "${S3ENV[@]}" ARCHIVE_FLUSH_INTERVAL=2s ARCHIVE_RETENTION_ENABLED=false "$W/archival-worker" > logs/archival.log 2>&1 & PIDS+=($!)
env "${S3ENV[@]}" ARCHIVE_SOURCE=ground_truth ARCHIVE_FLUSH_INTERVAL=2s ARCHIVE_RETENTION_ENABLED=false \
  "$W/archival-worker" > logs/archival-labels.log 2>&1 & PIDS+=($!)
"$PY" -I post.py "$URL" "$KT" "$MT" "$VT" 40 ids-t.json || fail "posting T's predictions"
"$PY" -I post.py "$URL" "$KU" "$MU" "$VU" 30 ids-u.json || fail "posting U's predictions"
ok "posted 40 predictions for T and 30 for U (10 each with inline labels)"
lab() { "$PY" -I label.py "$URL" "$1" "$2" "$3" "$4" "$5"; }
eid() { "$PY" -I -c "import json,sys; print(json.load(open(sys.argv[1]))[int(sys.argv[2])])" "$1" "$2"; }
SEGS=(a b c)
NL=0
for i in $(seq 10 39); do
  E=$(eid ids-t.json "$i")
  P=$([ $((i % 2)) = 1 ] && echo true || echo false)
  Y=$([ "$i" -lt 20 ] && echo "$P" || { [ "$P" = true ] && echo false || echo true; })
  [ "$i" = 39 ] && Y=$P  # first label of 39 is correct; the correction below makes it wrong
  S=${SEGS[$((i % 3))]}; [ $((i % 4)) = 0 ] && S=${SEGS[$(((i + 1) % 3))]}
  if [ "$i" -ge 30 ] && [ "$i" -lt 35 ]; then L="{\"is_fraud\": $Y}"; else L="{\"is_fraud\": $Y, \"segment\": \"$S\"}"; fi
  [ "$(lab "$KT" "$MT" "$VT" "$E" "$L")" = 202 ] || fail "label $i"
  NL=$((NL + 1))
done
sleep 1
E39=$(eid ids-t.json 39); P39=true
[ "$(lab "$KT" "$MT" "$VT" "$E39" '{"is_fraud": false}')" = 202 ] || fail "correction"
[ "$(lab "$KT" "$MT" "$VT" "$(q "SELECT gen_random_uuid()")" '{"is_fraud": true}')" = 202 ] || fail "unknown-event label"
[ "$(lab "$KT" "$MT" "$VT" "$(eid ids-u.json 15)" '{"is_fraud": true}')" = 202 ] || fail "U's event with T's key"
NL=$((NL + 3))
# refused at intake: no event_id, undeclared label, another tenant's model version
[ "$("$PY" -I -c "
import json,sys,urllib.request,urllib.error
b=json.dumps({'model_id':'$MT','model_version_id':'$VT','labels':{'is_fraud':True}}).encode()
r=urllib.request.Request('$URL/v1/ground-truth',data=b,method='POST',headers={'Content-Type':'application/json','X-Api-Key':'$KT'})
try: print(urllib.request.urlopen(r,timeout=15).status)
except urllib.error.HTTPError as e: print(e.code)")" = 400 ] || fail "a label without event_id was accepted"
[ "$(lab "$KT" "$MT" "$VT" "$E39" '{"nope": 1}')" = 400 ] || fail "an undeclared label was accepted"
[ "$(lab "$KT" "$MU" "$VU" "$(eid ids-u.json 1)" '{"is_fraud": true}')" = 404 ] || fail "T's key labelled U's model version"
ok "33 delayed labels accepted (partial, a correction, an unknown and another tenant's event); 3 refused at intake"
wait_for 120 "T's and U's 70 predictions archived" bash -c "[ \"\$($PY -I $W/count.py '' $T)\" = 40 ] && [ \"\$($PY -I $W/count.py '' $U)\" = 30 ]"
wait_for 120 "T's $NL labels archived under ground_truth/" bash -c "[ \"\$($PY -I $W/count.py ground_truth/ $T)\" = $NL ]"
[ "$("$PY" -I count.py ground_truth/ "$U")" = 0 ] || fail "labels archived for U"
grep -q "ground_truth/tenant_id=$T/" logs/archival-labels.log || fail "the label worker did not log its ground_truth/ keys"
! grep -q "ground_truth.raw" logs/archival.log || fail "the predictions worker touched ground_truth.raw"
PDAYS=$("$PY" -I days.py "" "$T"); LDAYS=$("$PY" -I days.py ground_truth/ "$T")
ok "archived: prediction day(s) $PDAYS, label arrival day(s) $LDAYS"

# ---- 3. seed 20 earlier days of accuracy 0.9 for the CUSUM (days PD-25 ... PD-6) ----
PD=$(echo "$PDAYS" | tr ' ' '\n' | tail -1)
tq "INSERT INTO drift_metrics_rollups (tenant_id, model_version_id, feature_name, metric_type, resolution, window_start, window_end, value, sample_count)
    SELECT '$T', '$VT', 'is_fraud', 'accuracy', '1d', d, d + interval '1 day', CASE WHEN k % 2 = 0 THEN 0.89 ELSE 0.91 END, 50
      FROM generate_series(6, 25) k, LATERAL (SELECT ('$PD'::date - k)::timestamp AT TIME ZONE 'UTC' AS d) x" >/dev/null
ok "seeded 20 earlier days of is_fraud accuracy (0.89 / 0.91)"

# ---- 4. the batch worker: ConceptDay for T ----
env "${BATCHENV[@]}" "$PY" -m batch_worker worker > logs/batch-worker.log 2>&1 & PIDS+=($!)
wait_for 60 "batch worker running" grep -q "worker running on task queue" logs/batch-worker.log
cday() { env "${BATCHENV[@]}" "$PY" -m batch_worker concept-day --tenant "$1" --day "$2"; }
for D in $LDAYS; do
  out=$(cday "$T" "$D") || fail "concept-day T $D: $out"
  echo "$out" | grep -q '"status": "done"' || fail "concept-day T $D: $out"
  ok "ConceptDay T $D: $out"
done
UNM=$(grep -o '"unmatched": [0-9]*' <<<"$out" | grep -o '[0-9]*$')
[ "$UNM" = 2 ] || fail "unmatched labels: $UNM, want 2 (the unknown event and U's event)"
ok "the unknown event's and U's event's labels were unmatched"
[ "$(tq "SELECT count(*) FROM drift_metrics_rollups WHERE model_version_id = '$VU'")" = 0 ] || fail "T's job wrote U's rows"
ok "T's job wrote nothing for tenant U"
"$PY" -I conceptcheck.py "$T" "$VT" || fail "T's concept metrics differ from a direct computation"
ok "T's concept metrics equal a direct computation (latest label wins, inline and delayed)"
[ "$(tq "SELECT value FROM drift_metrics_rollups WHERE model_version_id = '$VT' AND feature_name = 'is_fraud' AND metric_type = 'accuracy' AND resolution = '1d' AND window_start = '$PD'::date::timestamp AT TIME ZONE 'UTC'")" = 0.5 ] \
  || fail "T's accuracy on $PD is not 0.5 (the correction of event 39 must count)"
ok "today's is_fraud accuracy is 0.5 with the correction"
C=$(tq "SELECT count(*) || '|' || (coalesce(max(value) FILTER (WHERE window_start < '$PD'::date::timestamp AT TIME ZONE 'UTC'), -1) < 5) || '|' || (coalesce(max(value) FILTER (WHERE window_start = '$PD'::date::timestamp AT TIME ZONE 'UTC'), -1) >= 5)
        FROM drift_metrics_rollups WHERE model_version_id = '$VT' AND feature_name = 'is_fraud' AND metric_type = 'cusum_accuracy'")
[ "$C" = "21|true|true" ] || fail "cusum_accuracy rows|seeded below 5|today at least 5: $C"
ok "cusum_accuracy: 21 days, below 5 on the seeded days, at least 5 today"
SNAP() { tq "SELECT md5(string_agg(feature_name||metric_type||window_start||value||sample_count, '|' ORDER BY feature_name, metric_type, window_start)) FROM drift_metrics_rollups WHERE model_version_id = '$VT'"; }
BEFORE=$(SNAP)
for D in $LDAYS; do cday "$T" "$D" > /dev/null || fail "re-run concept-day T $D"; done
[ "$(SNAP)" = "$BEFORE" ] || fail "a re-run changed T's rows"
ok "a re-run of T's concept day changes nothing"

# ---- 5. the reader: concept rows only through the view, only with a verified tenant ----
rq() { PGPASSWORD=fddp_metrics_reader_local_only psql -X -q -v ON_ERROR_STOP=1 -tA -h localhost -p 5433 -U fddp_metrics_reader -d fddp_metrics "$@"; }
TOK=$("$PY" -I "$H/assertions.py" mint "$T" fddp_metrics_reader) || fail "mint an assertion"
N=$(tq "SELECT count(*) FROM drift_metrics_rollups WHERE model_version_id = '$VT'")
SEEN=$(rq -c "BEGIN" -c "SELECT fddp_auth.begin_tenant('$TOK')" -c "SELECT count(*) FILTER (WHERE model_version_id = '$VT') || '|' || count(*) FILTER (WHERE tenant_id <> '$T') FROM drift_metrics_rollups_reader_v" -c "COMMIT" | tail -1)
[ "$SEEN" = "$N|0" ] || fail "the reader's view with T's assertion: $SEEN, want $N|0"
ok "the reader sees T's $N concept rows through the view with T's assertion, and no other tenant's"

# ---- 6. NightlyBatch runs ConceptDay for both tenants ----
for D in $LDAYS; do
  out=$(env "${BATCHENV[@]}" "$PY" -m batch_worker nightly --day "$D") || fail "nightly $D: $out"
  echo "$out" | grep -q '"failed": 0' || fail "nightly $D: $out"
  CT=$(grep -o '"concept_tenants": [0-9]*' <<<"$out" | grep -o '[0-9]*$')
  [ "${CT:-0}" -ge 2 ] || fail "nightly $D ran ConceptDay for $CT tenants, want at least T and U"
  ok "NightlyBatch $D: $out"
done
[ "$(SNAP)" = "$BEFORE" ] || fail "the nightly run changed T's rows"
[ "$(tq "SELECT count(*) FROM drift_metrics_rollups WHERE model_version_id = '$VU' AND metric_type = 'label_count'")" -gt 0 ] || fail "U's concept rows missing after the nightly run"
ok "U's concept day ran in the nightly run; T's rows unchanged"
grep -q "concept day done" logs/batch-worker.log || fail "no concept day logged as done"
if grep -E -q "decline|fraud_score\": 0\.|\"segment\": \"[abc]\"" logs/batch-worker.log logs/archival-labels.log logs/ingestion.log; then
  fail "a label or prediction value reached a log"; fi
echo "concept e2e: all checks passed"
