#!/usr/bin/env bash
# rolling-regression-e2e.sh <repo-dir> <work-dir> <venv-python> [<envoy-log-out>]
# Task 39B (ADR-0030, migrations 0040 and timeseries/0009) end-to-end proof on the real dev stack (Kafka,
# MinIO, PostgreSQL, TimescaleDB, Redis) with a real Temporal dev server (pinned by digest, harness only):
#   1. through the real gateway: a model version with a regression target, a rolling baseline of 7 days
#      (a window of 5 days is refused), alert rules on mae and cusum_mae (accuracy is refused);
#   2. predictions through the real ingestion-service and archival-worker; nine earlier archive days are
#      copies of today's files, each day with its own values, event ids and Kafka offsets;
#   3. the nightly batch of day D-2 makes the baseline due; the stats worker computes exactly the days
#      D-8 to D-2 (compared with a separate count over the archive);
#   4. the nightly batch of D-1 compares D-1 with that window, then makes the baseline due again; the
#      stats worker is killed (SIGKILL) while it stores the new window: the old statistics stay whole and
#      in use; restarted, it moves the window to D-7 to D-1; a repeated night and the day in progress
#      change nothing;
#   5. the API shows the window; a reprocess job with the rolling baseline is refused (409);
#   6. delayed labels: mae, rmse and bias equal the values worked out by hand and a separate computation;
#      cusum_mae passes 5 after 20 steady days; the alert engine raises a critical mae alert and a
#      warning for cusum_mae, and its events are sent; the series are read through the gateway;
#   7. no secret or password in any log.
# Delivery of an alert's notification is proven by escalation-e2e and notify-e2e. The ingestion-service is
# called directly with an API key; its gateway route is proven by gateway-e2e.
set -euo pipefail
R="$(cd "${1:?repo}" && pwd)"; W="${2:?work dir}"; PY="${3:?venv python}"; ENVOY_LOG_OUT="${4:-}"
H="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=gateway-lib.sh
. "$H/gateway-lib.sh"
TEMPORAL_IMAGE="temporalio/temporal:1.10.2@sha256:ab03d4a30532dab7c630599232e4c85b860e8bc874e0d3cb839855d7c373ac00"
TEMPORAL_NAME=fddp-harness-temporal-rolling; TEMPORAL_PORT=17533
ENVOY_NAME=fddp-harness-envoy-rolling
GW_PORT=18500; AUTH_PORT=18590; ISS_ADDR=127.0.0.1:18592; INGEST_PORT=18582
CLIENT=fddp-rolling-e2e
rm -rf "$W" && mkdir -p "$W/logs" && cd "$W"
q()  { PGPASSWORD=fddp_dev_local_only psql -X -q -v ON_ERROR_STOP=1 -tA -h localhost -p 5432 -U fddp_dev -d fddp -c "$1"; }
tq() { PGPASSWORD=fddp_dev_local_only psql -X -q -v ON_ERROR_STOP=1 -tA -h localhost -p 5433 -U fddp_dev -d fddp_metrics -c "$1"; }
fail() { echo "FAIL: $*"; for f in logs/*.log; do echo "--- $f (tail)"; tail -n 30 "$f"; done; exit 1; }
ok() { echo "OK $*"; }
PIDS=()
stop_all() {
  docker stop -t 10 "$ENVOY_NAME" >/dev/null 2>&1 || true
  docker logs "$ENVOY_NAME" > logs/envoy.log 2>&1 || true
  if [ -n "$ENVOY_LOG_OUT" ]; then cp logs/envoy.log "$ENVOY_LOG_OUT" || true; fi
  docker rm -f "$ENVOY_NAME" >/dev/null 2>&1 || true
  for p in "${PIDS[@]:-}"; do [ -n "$p" ] && kill "$p" 2>/dev/null || true; done; wait 2>/dev/null || true
  docker logs "$TEMPORAL_NAME" > logs/temporal.log 2>&1 || true
  docker rm -f "$TEMPORAL_NAME" >/dev/null 2>&1 || true
}
trap stop_all EXIT
wait_for() {  # wait_for <seconds> <description> <command...>
  local deadline=$((SECONDS + $1)) what="$2"; shift 2
  until "$@" >/dev/null 2>&1; do [ $SECONDS -ge $deadline ] && fail "timed out waiting for: $what"; sleep 1; done
  ok "$what"
}

# Environments in arrays: bash's "Killed" notice prints the command as written (R-77).
S3ENV=(ARCHIVE_S3_ENDPOINT=http://localhost:9000 ARCHIVE_S3_ACCESS_KEY_ID=fddp_dev ARCHIVE_S3_SECRET_ACCESS_KEY=fddp_dev_local_only ARCHIVE_BUCKET=fddp-raw-predictions)
BATCHENV=("${S3ENV[@]}" TEMPORAL_ADDRESS=127.0.0.1:$TEMPORAL_PORT BATCH_TASK_QUEUE=fddp-rolling-e2e BATCH_CONCEPT_MIN_LABELS=20
          POSTGRES_USER=fddp_batch POSTGRES_PASSWORD=fddp_batch_local_only POSTGRES_SSLMODE=disable
          TIMESCALE_USER=fddp_metrics_batch TIMESCALE_PASSWORD=fddp_metrics_batch_local_only TIMESCALE_SSLMODE=disable)
STATSENV=("${S3ENV[@]}" POSTGRES_USER=fddp_baseline_stats POSTGRES_PASSWORD=fddp_baseline_stats_local_only
          POSTGRES_SSLMODE=disable STATS_POLL_INTERVAL=1s STATS_BATCH_SIZE=100)
start_stats() { env "${STATSENV[@]}" "$PY" -m baseline_stats_worker >> logs/stats-worker.log 2>&1 & STATS_PID=$!; PIDS+=("$STATS_PID"); }

# ---- helpers ----
# post.py <url> <key> <model> <version> <n> <out.json>: x = i, predicted price = 100 + i
cat > post.py <<'EOF'
import json, sys, urllib.request
url, key, model, version, n, out = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4], int(sys.argv[5]), sys.argv[6]
def send(path, body):
    req = urllib.request.Request(url + path, data=json.dumps(body).encode(), method="POST",
                                 headers={"Content-Type": "application/json", "X-Api-Key": key})
    with urllib.request.urlopen(req, timeout=15) as r:
        return json.loads(r.read() or b"{}")
ids = [send("/v1/predictions", {"model_id": model, "model_version_id": version,
            "events": [{"features": {"x": float(i)}, "prediction": {"price": 100.0 + i}}]})["event_id"] for i in range(n)]
json.dump(ids, open(out, "w"))
print(f"posted {n}")
EOF
# label.py <url> <key> <model> <version> <ids.json>: the true prices: 10 below an even prediction, 6 above an odd one
cat > label.py <<'EOF'
import json, sys, urllib.request
url, key, model, version, ids = sys.argv[1:6]
for i, eid in enumerate(json.load(open(ids))):
    body = {"model_id": model, "model_version_id": version, "event_id": eid,
            "labels": {"price": 100.0 + i + (6.0 if i % 2 else -10.0)}}
    req = urllib.request.Request(url + "/v1/ground-truth", data=json.dumps(body).encode(), method="POST",
                                 headers={"Content-Type": "application/json", "X-Api-Key": key})
    with urllib.request.urlopen(req, timeout=15) as r:
        assert r.status == 202, r.status
print("labelled")
EOF
S3LIB=$(cat <<'EOF'
from pyarrow import fs
S3 = fs.S3FileSystem(access_key="fddp_dev", secret_key="fddp_dev_local_only", region="us-east-1",
                     scheme="http", endpoint_override="localhost:9000")
def files(prefix):
    sel = fs.FileSelector("fddp-raw-predictions/" + prefix, recursive=True, allow_not_found=True)
    return sorted(i.path for i in S3.get_file_info(sel) if i.type == fs.FileType.File and i.path.endswith(".parquet"))
EOF
)
withs3() { { printf '%s\n' "$S3LIB"; cat; } > "$1"; }
# count.py <prefix>: archived rows; days.py <prefix>: the date folders
withs3 count.py <<'EOF'
import sys
import pyarrow.parquet as pq
print(sum(pq.ParquetFile(S3.open_input_file(p)).metadata.num_rows for p in files(sys.argv[1])))
EOF
withs3 days.py <<'EOF'
import sys
print(" ".join(sorted({p.split("/date=")[1].split("/")[0] for p in files(sys.argv[1])})))
EOF
# earlier.py <tenant> <day> <n>: the day's files again on each of the n days before it. A copy is a day of
# its own: other event ids and Kafka offsets (the stats worker drops repeated offsets), x + 1000 per day back.
withs3 earlier.py <<'EOF'
import sys, uuid
from datetime import date, timedelta
import pyarrow as pa, pyarrow.compute as pc, pyarrow.parquet as pq
tenant, day, n = sys.argv[1], sys.argv[2], int(sys.argv[3])
src = files(f"tenant_id={tenant}/date={day}")
if not src:
    sys.exit("no archive files to copy")
def put(t, name, values):
    i = t.schema.get_field_index(name)
    return t.set_column(i, t.schema.field(i), values)
for k in range(1, n + 1):
    nd = (date.fromisoformat(day) - timedelta(days=k)).isoformat()
    for j, path in enumerate(src):
        t = pq.ParquetFile(S3.open_input_file(path)).read()
        ts = t.column("occurred_at")
        t = put(t, "occurred_at", pc.subtract(ts.cast(pa.int64()), k * 86400 * 10**9).cast(ts.type))
        t = put(t, "kafka_offset", pc.add(t.column("kafka_offset"), k * 10**9).cast(t.schema.field("kafka_offset").type))
        t = put(t, "event_id", pa.array([str(uuid.uuid4()) for _ in range(t.num_rows)], t.schema.field("event_id").type))
        feats = t.column("features").to_pylist()
        for row in feats:
            for f in row:
                if f["name"] == "x":
                    f["numeric"] += 1000.0 * k
        t = put(t, "features", pa.array(feats, t.schema.field("features").type))
        with S3.open_output_stream(f"fddp-raw-predictions/tenant_id={tenant}/date={nd}/earlier-{j}.parquet") as out:
            pq.write_table(t, out)
print(f"copied {len(src)} file(s) to each of {n} earlier days")
EOF
# windowcheck.py <tenant> <version> <baseline> <first> <last>: the stored statistics against a separate count
# of the archive's rows of exactly those days (its own reading; bins counted from the stored edges).
withs3 windowcheck.py <<'EOF'
import sys
from bisect import bisect_right
import psycopg, pyarrow.parquet as pq
tenant, version, baseline, first, last = sys.argv[1:6]
db = psycopg.connect(host="localhost", port=5432, dbname="fddp", user="fddp_dev", password="fddp_dev_local_only")
status, wf, wt, days, stats = db.execute(
    "SELECT stats_status, window_from::text, window_to::text, window_data_days, computed_stats FROM baselines WHERE id = %s",
    (baseline,)).fetchone()
xs, held = [], set()
for p in files(f"tenant_id={tenant}/"):
    d = p.split("/date=")[1].split("/")[0]
    if not first <= d <= last:
        continue
    for r in pq.ParquetFile(S3.open_input_file(p)).read(columns=["model_version_id", "features"]).to_pylist():
        if r["model_version_id"] == version:
            xs += [f["numeric"] for f in r["features"] if f["name"] == "x"]
            held.add(d)
b = stats["features"]["x"]
want = [0] * (len(b["bin_edges"]) + 1)
for x in xs:
    want[bisect_right(b["bin_edges"], x)] += 1
got = (status, wf, wt, days, b["counts"], b["bin_edges"][0])
exp = ("ready", first, last, len(held), want, min(xs))
print(f"window {wf} to {wt}: {days} days, {sum(b['counts'])} values; counted separately: {len(held)} days, {len(xs)} values")
sys.exit(0 if got == exp and len(held) == 7 else f"stored {got}, want {exp}")
EOF
# regcheck.py <tenant> <version> <day>: mae, rmse and bias from the archives (its own join and formulas)
withs3 regcheck.py <<'EOF'
import math, sys
import psycopg, pyarrow.parquet as pq
tenant, version, day = sys.argv[1:4]
def vals(prefix, idcol, col):
    out = {}
    for p in files(prefix):
        for r in pq.ParquetFile(S3.open_input_file(p)).read(columns=["model_version_id", idcol, col]).to_pylist():
            if r["model_version_id"] == version:
                out.update({r[idcol]: f["numeric"] for f in r[col] if f["name"] == "price"})
    return out
pred = vals(f"tenant_id={tenant}/date={day}", "event_id", "prediction")
truth = vals(f"ground_truth/tenant_id={tenant}", "prediction_event_id", "labels")
e = [pred[k] - truth[k] for k in pred if k in truth]
want = {"mae": sum(map(abs, e)) / len(e), "rmse": math.sqrt(sum(x * x for x in e) / len(e)), "bias": sum(e) / len(e), "label_count": len(e)}
ts = psycopg.connect(host="localhost", port=5433, dbname="fddp_metrics", user="fddp_dev", password="fddp_dev_local_only")
got = dict(ts.execute("SELECT metric_type, value FROM drift_metrics_rollups WHERE tenant_id = %s AND model_version_id = %s AND feature_name = 'price' "
                      "AND resolution = '1d' AND metric_type NOT LIKE 'cusum%%' AND window_start = %s::date::timestamp AT TIME ZONE 'UTC'",
                      (tenant, version, day)).fetchall())
by_hand = {"mae": 8.0, "rmse": math.sqrt(68), "bias": 2.0, "label_count": 40}
same = lambda a, b: a.keys() == b.keys() and all(abs(a[k] - b[k]) < 1e-9 for k in a)
print(f"stored {got}")
sys.exit(0 if same(got, want) and same(got, by_hand) else f"separate computation {want}, by hand {by_hand}")
EOF

# ---- 0. Temporal, binaries, services, gateway ----
docker rm -f "$TEMPORAL_NAME" >/dev/null 2>&1 || true
docker run -d --name "$TEMPORAL_NAME" --network host "$TEMPORAL_IMAGE" \
  server start-dev --ip 127.0.0.1 --port $TEMPORAL_PORT --headless >/dev/null || fail "start Temporal"
wait_for 90 "Temporal dev server healthy" docker exec "$TEMPORAL_NAME" temporal operator cluster health --address 127.0.0.1:$TEMPORAL_PORT
for m in apps/ingestion-service workers/archival-worker workers/alert-engine apps/model-registry-service apps/baseline-service \
         apps/alert-rule-service apps/query-service; do
  (cd "$R/$m" && go build -o "$W/$(basename "$m")" .) || fail "go build $m"
done
gw_build "$R" "$W/gw" || fail "build auth service / oidc stub"
ok "built the services and the gateway's auth service"
( umask 077; : > "$W/.keyring" )  # API key and tokens: sanitizer values
"$W/gw/oidcstub" "$ISS_ADDR" > logs/oidcstub.log 2>&1 & PIDS+=($!)
ISS="http://$ISS_ADDR"
wait_for 20 "OIDC stub serving discovery" curl -sf "$ISS/.well-known/openid-configuration"
declare -A PORT=([model-registry-service]=18581 [baseline-service]=18583 [query-service]=18584 [alert-rule-service]=18585)
declare -A LOGIN=([model-registry-service]=fddp_registry [baseline-service]=fddp_baseline [query-service]=fddp_query [alert-rule-service]=fddp_alert_rules)
COMMON=(POSTGRES_HOST=localhost POSTGRES_PORT=5432 POSTGRES_DB=fddp REDIS_ADDR=localhost:6379 REDIS_PASSWORD=fddp_dev_local_only
        OIDC_ISSUER_URL="$ISS" OIDC_CLIENT_ID=$CLIENT TIMESCALE_HOST=localhost TIMESCALE_PORT=5433 TIMESCALE_DB=fddp_metrics
        TIMESCALE_USER=fddp_metrics_reader TIMESCALE_PASSWORD=fddp_metrics_reader_local_only)
args=()
for m in "${!PORT[@]}"; do
  env "${COMMON[@]}" PORT="${PORT[$m]}" POSTGRES_USER="${LOGIN[$m]}" POSTGRES_PASSWORD="${LOGIN[$m]}_local_only" "$W/$m" > "logs/$m.log" 2>&1 & PIDS+=($!)
  args+=("$m=${PORT[$m]}")
done
for m in "${!PORT[@]}"; do
  wait_for 60 "$m listening" bash -c "[ \"\$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:${PORT[$m]}/v1/none)\" != 000 ]"
done
# shellcheck disable=SC2046
env $(gw_auth_env $AUTH_PORT "$ISS" $CLIENT) RATE_LIMIT_TENANT_RPS=500 RATE_LIMIT_TENANT_BURST=1000 \
  "$W/gw/api-gateway" > logs/auth-service.log 2>&1 & PIDS+=($!)
wait_for 30 "gateway auth service healthy" curl -sf http://127.0.0.1:$AUTH_PORT/healthz
gw_render_envoy "$R" "$PY" "$W/envoy-rolling.json" $GW_PORT $AUTH_PORT "${args[@]}" || fail "render envoy config"
gw_start_envoy "$ENVOY_NAME" "$W/envoy-rolling.json" || fail "envoy --mode validate / start"
GW="http://127.0.0.1:$GW_PORT"
wait_for 60 "gateway answering (401 without a credential)" bash -c "[ \"\$(curl -s -o /dev/null -w '%{http_code}' $GW/v1/models)\" = 401 ]"
api() {  # api <method> <path> [<json body>]: prints "<status> <body>"
  local out a=()
  [ -n "${3:-}" ] && a=(-H 'Content-Type: application/json' -d "$3")
  out=$(curl -s --max-time 15 -o "$W/resp.json" -w '%{http_code}' -X "$1" -H "Authorization: Bearer $TOK" "${a[@]}" "$GW$2")
  printf '%s %s' "$out" "$(cat "$W/resp.json")"
}
field() { "$PY" -I -c 'import json,sys; print(json.loads(sys.argv[1])[sys.argv[2]])' "$1" "$2"; }

# ---- 1. tenant, regression version, rolling baseline, alert rules, all through the gateway ----
T=$(q "SELECT gen_random_uuid()")
KT="r39-$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')"
printf '%s\n' "$KT" > "$W/.api-keys"; chmod 600 "$W/.api-keys"; printf '%s\n' "$KT" >> "$W/.keyring"
q "INSERT INTO tenants (id,name,tier,region) VALUES ('$T','r39-t','free','eu');
   INSERT INTO api_keys (tenant_id,hashed_key,scopes) VALUES ('$T','$(printf '%s' "$KT" | sha256sum | cut -d' ' -f1)','{ingest}')" >/dev/null
TOK=$(curl -sf -X POST "$ISS/mint" -d "{\"sub\":\"r39-owner\",\"aud\":\"$CLIENT\",\"tenant_id\":\"$T\",\"role\":\"owner\"}") || fail "mint a token"
printf '%s\n' "$TOK" >> "$W/.keyring"
read -r code body <<< "$(api POST /v1/models '{"name":"prices"}')"; [ "$code" = 201 ] || fail "create model: $code $body"
M=$(field "$body" id)
read -r code body <<< "$(api POST "/v1/models/$M/versions" '{"version_label":"v1","feature_schema":{"x":"number"},"prediction_schema":{"price":"number"},"performance_spec":{"targets":[{"label":"price","task":"regression"}]}}')"
[ "$code" = 201 ] || fail "create version with a regression target: $code $body"
MV=$(field "$body" id); VP="/v1/models/$M/versions/$MV"
[ "$(q "SELECT status FROM model_versions WHERE id = '$MV'")" = active ] || fail "the new version is not active"
read -r code body <<< "$(api POST "$VP/baselines" '{"type":"rolling","rolling_window_config":{"days":5}}')"
[ "$code" = 400 ] && grep -q "7 to 90" <<< "$body" || fail "a 5-day window: $code $body"
read -r code body <<< "$(api POST "$VP/baselines" '{"type":"rolling","rolling_window_config":{"days":7}}')"
[ "$code" = 201 ] && grep -q '"stats_status":"pending"' <<< "$body" || fail "rolling baseline: $code $body"
BL=$(field "$body" id)
read -r code body <<< "$(api POST "$VP/alert-rules" '{"feature_name":"price","metric_type":"accuracy","threshold":0.8,"comparison":"lt"}')"
[ "$code" = 400 ] || fail "an accuracy rule on a regression target: $code $body"
read -r code body <<< "$(api POST "$VP/alert-rules" '{"feature_name":"price","metric_type":"mae","threshold":5,"comparison":"gt","critical_threshold":7}')"
[ "$code" = 201 ] || fail "mae rule: $code $body"
R_MAE=$(field "$body" id)
read -r code body <<< "$(api POST "$VP/alert-rules" '{"feature_name":"price","metric_type":"cusum_mae","threshold":5,"comparison":"gte"}')"
[ "$code" = 201 ] || fail "cusum_mae rule: $code $body"
R_CUSUM=$(field "$body" id)
ok "through the gateway: a regression version, a rolling baseline of 7 days, two alert rules; what does not fit is refused"

# ---- 2. predictions, labels, earlier archive days ----
env POSTGRES_USER=fddp_app POSTGRES_PASSWORD=fddp_app_local_only REDIS_PASSWORD=fddp_dev_local_only PORT=$INGEST_PORT \
  "$W/ingestion-service" > logs/ingestion.log 2>&1 & PIDS+=($!)
URL=http://localhost:$INGEST_PORT
wait_for 60 "ingestion-service listening" bash -c "[ \"\$(curl -s -o /dev/null -w '%{http_code}' -X POST $URL/v1/predictions)\" != 000 ]"
env "${S3ENV[@]}" ARCHIVE_FLUSH_INTERVAL=2s ARCHIVE_RETENTION_ENABLED=false "$W/archival-worker" > logs/archival.log 2>&1 & PIDS+=($!)
env "${S3ENV[@]}" ARCHIVE_SOURCE=ground_truth ARCHIVE_FLUSH_INTERVAL=2s ARCHIVE_RETENTION_ENABLED=false \
  "$W/archival-worker" > logs/archival-labels.log 2>&1 & PIDS+=($!)
"$PY" -I post.py "$URL" "$KT" "$M" "$MV" 40 ids.json || fail "posting predictions"
"$PY" -I label.py "$URL" "$KT" "$M" "$MV" ids.json || fail "posting labels"
wait_for 180 "40 predictions archived" bash -c "[ \"\$($PY -I $W/count.py tenant_id=$T)\" = 40 ]"
wait_for 180 "40 labels archived" bash -c "[ \"\$($PY -I $W/count.py ground_truth/tenant_id=$T)\" = 40 ]"
D=$("$PY" -I days.py "tenant_id=$T"); LD=$("$PY" -I days.py "ground_truth/tenant_id=$T")
[ "$D" = "$(date -u +%F)" ] && [ "$LD" = "$D" ] || fail "the run crossed midnight UTC (predictions $D, labels $LD); run it again"
"$PY" -I earlier.py "$T" "$D" 9 || fail "earlier archive days"
ago() { date -u -d "$D - $1 days" +%F; }

# ---- 3. the night of D-2: due; the window is exactly D-8 to D-2 ----
env "${BATCHENV[@]}" "$PY" -m batch_worker worker > logs/batch-worker.log 2>&1 & PIDS+=($!)
wait_for 60 "batch worker running" grep -q "worker running on task queue" logs/batch-worker.log
# Other steps' tenants are in this database too: only this tenant's rows and rolling_due are judged.
nightly() { env "${BATCHENV[@]}" "$PY" -m batch_worker nightly --day "$1" > nightly.json || true; grep -q '"rolling_due": [0-9]' nightly.json || fail "nightly $1: $(cat nightly.json)"; }
bl() { q "SELECT coalesce($1::text, '-') FROM baselines WHERE id = '$BL'"; }
nightly "$(ago 2)"
[ "$(bl refresh_day)" = "$(ago 2)" ] || fail "after the night of $(ago 2) the baseline is due for $(bl refresh_day)"
start_stats
wait_for 60 "the first window computed" bash -c "[ \"\$(PGPASSWORD=fddp_dev_local_only psql -X -tA -h localhost -U fddp_dev -d fddp -c \"SELECT stats_status FROM baselines WHERE id = '$BL'\")\" = ready ]"
"$PY" -I windowcheck.py "$T" "$MV" "$BL" "$(ago 8)" "$(ago 2)" || fail "the first window"
kill "$STATS_PID"; wait "$STATS_PID" 2>/dev/null || true
CREATED=$(bl created_at); OLD=$(bl "md5(computed_stats::text)")
ok "the window holds exactly the 7 days $(ago 8) to $(ago 2)"

# ---- 4. the night of D-1: compared first, then due; the worker killed while it stores the new window ----
nightly "$(ago 1)"
PSI=$(tq "SELECT value FROM drift_metrics_rollups WHERE model_version_id = '$MV' AND feature_name = 'x' AND metric_type = 'psi' AND resolution = '1d' AND window_start = '$(ago 1)'::date::timestamp AT TIME ZONE 'UTC'")
[ -n "$PSI" ] && "$PY" -I -c 'import sys; sys.exit(0 if float(sys.argv[1]) > 1 else 1)' "$PSI" \
  || fail "psi of $(ago 1) against the window before it: '$PSI' (that day's values lie outside the window)"
[ "$(bl refresh_day) $(bl window_to)" = "$(ago 1) $(ago 2)" ] || fail "after the night: due $(bl refresh_day), window to $(bl window_to)"
ok "$(ago 1) was compared with the days before it, then the baseline became due"
q "SELECT id FROM baselines WHERE id = '$BL' FOR UPDATE; SELECT pg_sleep(120)" > /dev/null 2>&1 & PIDS+=($!)  # one transaction: holds the row
wait_for 20 "the row is held" bash -c "[ \"\$(PGPASSWORD=fddp_dev_local_only psql -X -tA -h localhost -U fddp_dev -d fddp -c \"SELECT count(*) FROM pg_stat_activity WHERE wait_event = 'PgSleep' AND query LIKE '%$BL%'\")\" = 1 ]"
start_stats
wait_for 60 "the stats worker is storing the new window" bash -c "[ \"\$(PGPASSWORD=fddp_dev_local_only psql -X -tA -h localhost -U fddp_dev -d fddp -c \"SELECT count(*) FROM pg_stat_activity WHERE usename = 'fddp_baseline_stats' AND wait_event_type = 'Lock'\")\" = 1 ]"
kill -9 "$STATS_PID"; wait "$STATS_PID" 2>/dev/null || true
q "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE usename = 'fddp_baseline_stats'" >/dev/null
wait_for 20 "the killed worker's session is gone" bash -c "[ \"\$(PGPASSWORD=fddp_dev_local_only psql -X -tA -h localhost -U fddp_dev -d fddp -c \"SELECT count(*) FROM pg_stat_activity WHERE usename = 'fddp_baseline_stats'\")\" = 0 ]"
q "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE wait_event = 'PgSleep' AND query LIKE '%$BL%'" >/dev/null
[ "$(bl stats_status) $(bl window_to) $(bl refresh_day) $(bl "md5(computed_stats::text)")" = "ready $(ago 2) $(ago 1) $OLD" ] \
  || fail "after the kill: $(bl stats_status), window to $(bl window_to), due $(bl refresh_day)"
ok "killed while storing: the old statistics are whole, in use, and the refresh is still due"
start_stats
wait_for 60 "the restarted worker moved the window" bash -c "[ \"\$(PGPASSWORD=fddp_dev_local_only psql -X -tA -h localhost -U fddp_dev -d fddp -c \"SELECT window_to FROM baselines WHERE id = '$BL'\")\" = $(ago 1) ]"
"$PY" -I windowcheck.py "$T" "$MV" "$BL" "$(ago 7)" "$(ago 1)" || fail "the moved window"
[ "$(bl created_at)" = "$CREATED" ] && [ "$(q "SELECT count(*) FROM baselines WHERE model_version_id = '$MV'")" = 1 ] || fail "the refresh made a new baseline"
NEW=$(bl "md5(computed_stats::text)|| refreshed_at::text")
nightly "$(ago 1)"; [ "$(bl refresh_day)" = - ] || fail "the same night again made the baseline due"
nightly "$D"; grep -q '"rolling_due": 0' nightly.json || fail "the day in progress made a baseline due: $(cat nightly.json)"
[ "$(bl "md5(computed_stats::text)|| refreshed_at::text")" = "$NEW" ] || fail "a repeated night changed the statistics"
ok "the window moved to $(ago 7) to $(ago 1) in the same baseline; a repeated night and today change nothing"

# ---- 5. the API ----
read -r code body <<< "$(api GET "$VP/baselines/$BL")"
[ "$code" = 200 ] || fail "get baseline: $code $body"
"$PY" -I - "$body" "$(ago 7)" "$(ago 1)" <<'EOF' || fail "the API's window: $body"
import json, sys
b = json.loads(sys.argv[1])
assert b["rolling_window_config"] == {"days": 7} and b["window"] == {"from": sys.argv[2], "to": sys.argv[3], "days_with_data": 7}
assert b["refreshed_at"] and "refresh_error" not in b
EOF
read -r code body <<< "$(api POST "$VP/reprocess" "{\"baseline_id\":\"$BL\",\"from\":\"$(ago 3)\",\"to\":\"$(ago 1)\"}")"
[ "$code" = 409 ] && grep -q "static baseline" <<< "$body" || fail "reprocess with a rolling baseline: $code $body"
ok "the API shows the window; a reprocess job needs a static baseline (409)"

# ---- 6. regression metrics, change point, alerts ----
tq "DELETE FROM drift_metrics_rollups WHERE model_version_id = '$MV' AND feature_name = 'price';
    INSERT INTO drift_metrics_rollups (tenant_id, model_version_id, feature_name, metric_type, resolution, window_start, window_end, value, sample_count)
    SELECT '$T', '$MV', 'price', 'mae', '1d', d, d + interval '1 day', CASE WHEN k % 2 = 0 THEN 2.0 ELSE 2.1 END, 50
      FROM generate_series(1, 20) k, LATERAL (SELECT ('$D'::date - k)::timestamp AT TIME ZONE 'UTC' AS d) x" >/dev/null
q "DELETE FROM concept_evaluation_queue WHERE tenant_id = '$T'" >/dev/null  # the night of today above has already computed it
out=$(env "${BATCHENV[@]}" "$PY" -m batch_worker concept-day --tenant "$T" --day "$D") || fail "concept-day: $out"
"$PY" -I regcheck.py "$T" "$MV" "$D" || fail "the regression metrics"
C=$(tq "SELECT count(*) || '|' || (max(value) FILTER (WHERE window_start < '$D'::date::timestamp AT TIME ZONE 'UTC') < 5) || '|' || (max(value) FILTER (WHERE window_start = '$D'::date::timestamp AT TIME ZONE 'UTC') >= 5)
        FROM drift_metrics_rollups WHERE model_version_id = '$MV' AND metric_type = 'cusum_mae'")
[ "$C" = "21|true|true" ] || fail "cusum_mae days|steady below 5|today at least 5: $C"
[ "$(tq "SELECT count(*) FROM drift_metrics_rollups WHERE model_version_id = '$MV' AND metric_type = 'cusum_bias'")" = 0 ] || fail "a CUSUM of bias"
ok "mae 8, rmse 8.246, bias 2 (by hand and from the archive); cusum_mae passes 5 only today"
env POSTGRES_USER=fddp_alert_engine POSTGRES_PASSWORD=fddp_alert_engine_local_only POSTGRES_HOST=localhost POSTGRES_DB=fddp \
    ALERT_RELAY_POSTGRES_USER=fddp_alert_relay ALERT_RELAY_POSTGRES_PASSWORD=fddp_alert_relay_local_only \
    KAFKA_BOOTSTRAP_SERVERS=localhost:9092 ALERT_ENGINE_CONCEPT_POLL_INTERVAL=2s ALERT_RELAY_POLL_INTERVAL=500ms \
  "$W/alert-engine" > logs/alert-engine.log 2>&1 & PIDS+=($!)
alerts() { q "SELECT coalesce(string_agg(severity, ','), '') FROM alerts WHERE alert_rule_id = '$1'"; }
raised() { [ -n "$(alerts "$R_MAE")" ] && [ -n "$(alerts "$R_CUSUM")" ]; }
wait_for 120 "both rules raised an alert" raised
[ "$(alerts "$R_MAE") $(alerts "$R_CUSUM")" = "critical warning" ] || fail "mae alert: $(alerts "$R_MAE"); cusum_mae alert: $(alerts "$R_CUSUM")"
sent() { [ "$(q "SELECT count(*) FILTER (WHERE published_at IS NOT NULL) || '/' || count(*) FROM alert_event_outbox WHERE tenant_id = '$T'")" = 2/2 ]; }
wait_for 60 "both alert events sent" sent
read -r code body <<< "$(api GET "$VP/drift?resolution=1d&window=7d&feature_name=price&metric_type=mae&metric_type=bias&metric_type=cusum_mae")"
[ "$code" = 200 ] && "$PY" -I - "$body" <<'EOF' || fail "the series through the gateway: $code $body"
import json, sys
assert sorted(s["metric_type"] for s in json.loads(sys.argv[1])) == ["bias", "cusum_mae", "mae"]
EOF
ok "a critical mae alert, a cusum_mae warning, both sent; the series are readable through the gateway"

# ---- 7. logs ----
for l in logs/*.log; do
  if grep -F -q -f "$W/.keyring" "$l" || grep -E -q 'fddp_[a-z_]*_local_only' "$l"; then fail "a secret, token or password in $l"; fi
done
if grep -E -q 'insufficient_privilege|InsufficientPrivilege|SQLSTATE 42501' logs/*.log; then fail "a privilege error in the logs"; fi
ok "no secret, token or password in the logs; no privilege error"
echo "rolling-regression e2e: all checks passed"
