#!/usr/bin/env bash
# concept-alert-e2e.sh <repo-dir> <work-dir> <venv-python>
# Task 29 (ADR-0019) end-to-end proof on the real dev stack (Kafka, MinIO, PostgreSQL,
# TimescaleDB, Redis) with a real Temporal dev server (pinned by digest, harness only):
#   1. as concept-e2e: tenants T and U with performance specs, predictions and labels through the
#      real ingestion-service, both archive modes; 20 seeded earlier days of accuracy 0.9 for T;
#   2. concept rules for T (accuracy lt 0.8 with 7d suppression; cusum_accuracy gte 5 with the
#      default) and for U (accuracy lt 0.8), written as the alert-rule service would (its validation
#      is proven by its integration test on the real database);
#   3. the real batch worker's ConceptDay queues the written target-days (concept_enqueue, 0030);
#      the real alert engine (its own login) claims and evaluates them: each T rule raises exactly
#      one alert with its alert.created audit record and an outbox row the relay publishes to
#      alerts.triggered; nothing is raised for U (no accuracy below the minimum labels) and no row
#      crosses tenants; the queue is drained;
#   4. a revision of the same day (more labels) is queued again and adds evidence only (no second
#      alert, no notification); a re-run with unchanged values queues nothing;
#   5. no label value and no password in the engine's or the batch worker's log.
set -euo pipefail
R="$(cd "${1:?repo}" && pwd)"; W="${2:?work dir}"; PY="${3:?venv python}"
H="$(cd "$(dirname "$0")" && pwd)"
TEMPORAL_IMAGE="temporalio/temporal:1.10.2@sha256:ab03d4a30532dab7c630599232e4c85b860e8bc874e0d3cb839855d7c373ac00"
TEMPORAL_NAME=fddp-harness-temporal-alert
TEMPORAL_PORT=17533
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
BATCHENV=("${S3ENV[@]}" TEMPORAL_ADDRESS=127.0.0.1:$TEMPORAL_PORT BATCH_TASK_QUEUE=fddp-concept-alert-e2e BATCH_CONCEPT_MIN_LABELS=20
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

# ---- 0. Temporal dev server (pinned), binaries ----
docker rm -f "$TEMPORAL_NAME" >/dev/null 2>&1 || true
docker run -d --name "$TEMPORAL_NAME" --network host "$TEMPORAL_IMAGE" \
  server start-dev --ip 127.0.0.1 --port $TEMPORAL_PORT --headless >/dev/null || fail "start Temporal"
wait_for 90 "Temporal dev server healthy ($TEMPORAL_IMAGE)" \
  docker exec "$TEMPORAL_NAME" temporal operator cluster health --address 127.0.0.1:$TEMPORAL_PORT
for m in apps/ingestion-service workers/archival-worker workers/alert-engine; do
  (cd "$R/$m" && go build -o "$W/$(basename "$m")" .) || fail "go build $m"
done
ok "built ingestion-service, archival-worker, alert-engine"

# ---- 1. tenants T and U with performance specs ----
T=$(q "SELECT gen_random_uuid()"); U=$(q "SELECT gen_random_uuid()")
MT=$(q "SELECT gen_random_uuid()"); VT=$(q "SELECT gen_random_uuid()")
MU=$(q "SELECT gen_random_uuid()"); VU=$(q "SELECT gen_random_uuid()")
KT="c29-$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')"; KU="c29-$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')"
( umask 077; printf '%s\n%s\n' "$KT" "$KU" > "$W/.api-keys" )  # for sanitize-results.py; the work dir is never uploaded
HT=$(printf '%s' "$KT" | sha256sum | cut -d' ' -f1); HU=$(printf '%s' "$KU" | sha256sum | cut -d' ' -f1)
FS='{"x":"number"}'
PS='{"is_fraud":"boolean","fraud_score":"number","segment":"string"}'
# The registry-normalized form (the registry's PATCH and audit are proven by its integration test).
SPEC='{"targets":[{"label":"is_fraud","task":"binary","score":"fraud_score","positive":true,"threshold":0.5},{"label":"segment","task":"multiclass"}]}'
q "INSERT INTO tenants (id,name,tier,region) VALUES ('$T','c29-t','free','eu'),('$U','c29-u','free','eu');
   INSERT INTO models (id,tenant_id,name) VALUES ('$MT','$T','c29'),('$MU','$U','c29');
   INSERT INTO model_versions (id,model_id,tenant_id,version_label,feature_schema,prediction_schema,status,performance_spec)
     VALUES ('$VT','$MT','$T','v1','$FS','$PS','active','$SPEC'),('$VU','$MU','$U','v1','$FS','$PS','active','$SPEC');
   INSERT INTO api_keys (tenant_id,hashed_key,scopes) VALUES ('$T','$HT','{ingest}'),('$U','$HU','{ingest}')" >/dev/null
[ "$(PGPASSWORD=fddp_batch_local_only psql -X -q -tA -h localhost -U fddp_batch -d fddp -c "SELECT count(*) FROM list_concept_targets() WHERE model_version_id IN ('$VT','$VU')")" = 2 ] \
  || fail "list_concept_targets does not list T's and U's versions"
ok "tenants T=$T U=$U with performance specs"

# ---- 2. ingest predictions and labels; archive both ----
env POSTGRES_USER=fddp_app POSTGRES_PASSWORD=fddp_app_local_only REDIS_PASSWORD=fddp_dev_local_only PORT=18680 \
  "$W/ingestion-service" > logs/ingestion.log 2>&1 & PIDS+=($!)
URL=http://localhost:18680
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

# ---- 3. seed 20 earlier days of accuracy 0.9 (the CUSUM reference) and the rules ----
PD=$(echo "$PDAYS" | tr ' ' '\n' | tail -1)
tq "INSERT INTO drift_metrics_rollups (tenant_id, model_version_id, feature_name, metric_type, resolution, window_start, window_end, value, sample_count)
    SELECT '$T', '$VT', 'is_fraud', 'accuracy', '1d', d, d + interval '1 day', CASE WHEN k % 2 = 0 THEN 0.89 ELSE 0.91 END, 50
      FROM generate_series(6, 25) k, LATERAL (SELECT ('$PD'::date - k)::timestamp AT TIME ZONE 'UTC' AS d) x" >/dev/null
RA=$(q "INSERT INTO alert_rules (model_version_id, tenant_id, feature_name, metric_type, threshold, comparison, suppression_window, enabled)
        VALUES ('$VT', '$T', 'is_fraud', 'accuracy', 0.8, 'lt', '7d', true) RETURNING id")
RC=$(q "INSERT INTO alert_rules (model_version_id, tenant_id, feature_name, metric_type, threshold, comparison, enabled)
        VALUES ('$VT', '$T', 'is_fraud', 'cusum_accuracy', 5, 'gte', true) RETURNING id")
RU=$(q "INSERT INTO alert_rules (model_version_id, tenant_id, feature_name, metric_type, threshold, comparison, enabled)
        VALUES ('$VU', '$U', 'is_fraud', 'accuracy', 0.8, 'lt', true) RETURNING id")
ok "seeded 20 earlier days of accuracy; rules for T (accuracy lt 0.8 / 7d, cusum_accuracy gte 5) and U (accuracy lt 0.8)"

# ---- 4. the alert engine (own logins), then the batch worker's ConceptDay ----
env POSTGRES_USER=fddp_alert_engine POSTGRES_PASSWORD=fddp_alert_engine_local_only POSTGRES_HOST=localhost POSTGRES_DB=fddp \
    ALERT_RELAY_POSTGRES_USER=fddp_alert_relay ALERT_RELAY_POSTGRES_PASSWORD=fddp_alert_relay_local_only \
    KAFKA_BOOTSTRAP_SERVERS=localhost:9092 ALERT_ENGINE_CONCEPT_POLL_INTERVAL=2s ALERT_RELAY_POLL_INTERVAL=500ms \
  "$W/alert-engine" > logs/alert-engine.log 2>&1 & PIDS+=($!)
wait_for 60 "alert engine running with its concept loop" grep -q 'concept=true' logs/alert-engine.log
env "${BATCHENV[@]}" "$PY" -m batch_worker worker > logs/batch-worker.log 2>&1 & PIDS+=($!)
wait_for 60 "batch worker running" grep -q "worker running on task queue" logs/batch-worker.log
cday() { env "${BATCHENV[@]}" "$PY" -m batch_worker concept-day --tenant "$1" --day "$2"; }
for D in $LDAYS; do
  out=$(cday "$T" "$D") || fail "concept-day T $D: $out"
  echo "$out" | grep -q '"status": "done"' || fail "concept-day T $D: $out"
  EQ=$(grep -o '"enqueued": [0-9]*' <<<"$out" | grep -o '[0-9]*$')
  [ "${EQ:-0}" -gt 0 ] || fail "ConceptDay T $D queued nothing: $out"
  ok "ConceptDay T $D: $out"
  outu=$(cday "$U" "$D") || fail "concept-day U $D: $outu"
done
[ "$(q "SELECT count(*) FROM concept_evaluation_queue WHERE tenant_id = '$T' AND day = '$PD' AND metrics ? 'accuracy' AND metrics ? 'cusum_accuracy'")" -ge 1 ] \
  || fail "T's day $PD was not queued with accuracy and cusum_accuracy"
drained() { [ "$(q "SELECT count(*) FROM concept_evaluation_queue WHERE tenant_id IN ('$T','$U') AND processed_at IS NULL")" = 0 ]; }
wait_for 120 "the alert engine drained T's and U's queued days" drained
[ "$(q "SELECT count(*) FROM concept_evaluation_queue WHERE tenant_id IN ('$T','$U') AND error_code IS NOT NULL")" = 0 ] \
  || fail "queued days failed: $(q "SELECT string_agg(DISTINCT error_code, ',') FROM concept_evaluation_queue WHERE tenant_id IN ('$T','$U')")"

# ---- 5. alerts, audit, notification intent ----
st() { q "SELECT count(*) || '|' || coalesce(max(breach_count), 0) FROM alerts WHERE alert_rule_id = '$1' AND status = 'new'"; }
[ "$(st "$RA")" = "1|1" ] || fail "accuracy rule: open alerts|breaches $(st "$RA"), want 1|1"
[ "$(st "$RC")" = "1|1" ] || fail "cusum rule: open alerts|breaches $(st "$RC"), want 1|1"
[ "$(q "SELECT count(*) FROM alerts WHERE alert_rule_id = '$RU'")" = 0 ] || fail "U's rule raised an alert (U has no accuracy below the minimum labels)"
[ "$(q "SELECT count(*) FROM alerts a JOIN alert_rules r ON r.id = a.alert_rule_id WHERE r.id IN ('$RA','$RC') AND a.tenant_id <> r.tenant_id")" = 0 ] || fail "an alert crossed tenants"
[ "$(q "SELECT first_window_start = '$PD'::date::timestamp AT TIME ZONE 'UTC' AND threshold_at_trigger = 0.8 AND comparison_at_trigger = 'lt' AND last_observed_value = 0.5 FROM alerts WHERE alert_rule_id = '$RA'")" = t ] \
  || fail "the accuracy alert does not name day $PD with observed 0.5 against lt 0.8"
[ "$(q "SELECT suppressed_until = '$PD'::date::timestamp AT TIME ZONE 'UTC' + interval '8 days' FROM alerts WHERE alert_rule_id = '$RA'")" = t ] \
  || fail "the accuracy alert's suppression is not the day's end + 7 days"
ok "one alert per T rule on $PD (accuracy 0.5 lt 0.8, suppressed 7 days; the CUSUM change point), none for U"
[ "$(q "SELECT count(*) FROM audit_outbox WHERE tenant_id = '$T' AND action = 'alert.created' AND actor_type = 'system'")" = 2 ] || fail "alert.created audit rows for T"
wait_for 60 "both notifications published to alerts.triggered" bash -c \
  "[ \"\$(PGPASSWORD=fddp_dev_local_only psql -X -q -tA -h localhost -U fddp_dev -d fddp -c \"SELECT count(*) FROM alert_event_outbox WHERE tenant_id = '$T' AND published_at IS NOT NULL\")\" = 2 ]"
ok "2 alert.created audit records (system actor) and 2 notifications published to alerts.triggered"

# ---- 6. a revision of the same day: evidence only; unchanged values: nothing queued ----
NEW=0
# no new predictions: later labels on existing ones change the day's values
for i in $(seq 0 9); do
  E=$(eid ids-t.json "$i")
  [ "$(lab "$KT" "$MT" "$VT" "$E" '{"is_fraud": false}')" = 202 ] || fail "revision label $i"
  NEW=$((NEW + 1))
done
wait_for 120 "T's $((NL + NEW)) labels archived" bash -c "[ \"\$($PY -I $W/count.py ground_truth/ $T)\" = $((NL + NEW)) ]"
LDAYS=$("$PY" -I days.py ground_truth/ "$T")  # the label arrival days, now including the revision's
BEFORE_Q=$(q "SELECT count(*) FROM concept_evaluation_queue WHERE tenant_id = '$T'")
for D in $LDAYS; do out=$(cday "$T" "$D") || fail "re-run concept-day T $D: $out"; done
[ "$(q "SELECT count(*) FROM concept_evaluation_queue WHERE tenant_id = '$T'")" -gt "$BEFORE_Q" ] || fail "the revised day was not queued again"
wait_for 120 "the alert engine drained the revision" drained
[ "$(st "$RA" | cut -d'|' -f1)" = 1 ] && [ "$(st "$RA" | cut -d'|' -f2)" -ge 2 ] || fail "the revision: accuracy rule $(st "$RA"), want one alert with more evidence"
[ "$(q "SELECT count(*) FROM alert_event_outbox WHERE tenant_id = '$T'")" = 2 ] || fail "the revision notified again"
[ "$(q "SELECT count(*) FROM audit_outbox WHERE tenant_id = '$T' AND action LIKE 'alert.%'")" = 2 ] || fail "the revision wrote an audit record"
ok "the revised day was queued again and added evidence only (no second alert, no notification)"
AFTER_Q=$(q "SELECT count(*) FROM concept_evaluation_queue WHERE tenant_id = '$T'")
for D in $LDAYS; do out=$(cday "$T" "$D") || fail "second re-run concept-day T $D: $out"; done
[ "$(q "SELECT count(*) FROM concept_evaluation_queue WHERE tenant_id = '$T'")" = "$AFTER_Q" ] || fail "an unchanged re-run queued new rows"
ok "a re-run with unchanged values queued nothing"

grep -q '"concept_evaluated"' logs/alert-engine.log || fail "the engine logged no concept evaluation"
if grep -E -q 'is_fraud|fraud_score|"segment"|fddp_[a-z_]*_local_only' logs/alert-engine.log; then
  fail "a label name or a password reached the alert engine's log"; fi
if grep -E -q 'fddp_[a-z_]*_local_only' logs/batch-worker.log; then fail "a password reached the batch worker's log"; fi
echo "concept alert e2e: all checks passed"
