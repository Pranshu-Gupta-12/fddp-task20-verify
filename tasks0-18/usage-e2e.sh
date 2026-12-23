#!/usr/bin/env bash
# usage-e2e.sh <repo-dir> <work-dir> <venv-python> <go-json-out> [<envoy-log-out>]
# Task 37 (usage metering, ADR-0027): usage end to end on the real dev stack.
#   1. builds the auth service, the OIDC stub, ingestion, the archival worker and the billing service;
#   2. starts ingestion, the archival worker (MinIO), the billing service twice (the API and the storage
#      measurement; the meter on its own, so it can be killed), the auth service and the pinned Envoy;
#   3. runs `go test -run TestUsageE2E` in apps/api-gateway, APPENDING its JSON to <go-json-out>: exact
#      counts for two tenants; when the suite asks, the meter is killed with SIGKILL, its Kafka group is
#      reset to the start of the topic (every event delivered again) and it is restarted: still exact;
#      who may read usage;
#   4. compares the measured storage with the real object sizes, with a label file added and removed;
#   5. stops everything and proves that no log holds a key or secret of the run.
# Every check prints "OK ..." or exits non-zero with the reason. Keys are never printed.
set -euo pipefail
R="$(cd "${1:?repo}" && pwd)"; W="${2:?work dir}"; PY="${3:?venv python}"; OUTJSON="${4:?go json out}"; ENVOY_LOG_OUT="${5:-}"
H="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=gateway-lib.sh
. "$H/gateway-lib.sh"
rm -rf "$W" && mkdir -p "$W/logs" "$W/bin" "$W/signals" && cd "$W"
ENVOY_NAME=fddp-harness-envoy-usage
SECRETS="$W/secrets.txt"
fail() { echo "FAIL: $*"; for f in logs/*.log; do echo "--- $f (tail)"; tail -n 30 "$f" | grep -v -F -f "$SECRETS" 2>/dev/null || true; done; exit 1; }
ok() { echo "OK $*"; }
q() { PGPASSWORD=fddp_dev_local_only psql -X -q -tA -v ON_ERROR_STOP=1 -h localhost -U fddp_dev -d fddp -c "$1"; }
PIDS=()
STOPPED=0
stop_envoy() {
  [ "$STOPPED" = 1 ] && return 0
  STOPPED=1
  docker stop -t 10 "$ENVOY_NAME" >/dev/null 2>&1 || true
  docker logs "$ENVOY_NAME" > logs/envoy.log 2>&1 || true
  if [ -n "$ENVOY_LOG_OUT" ]; then cp logs/envoy.log "$ENVOY_LOG_OUT" || true; fi
  docker rm -f "$ENVOY_NAME" >/dev/null 2>&1 || true
}
stop_services() {
  for p in "${PIDS[@]:-}"; do [ -n "$p" ] && kill "$p" 2>/dev/null || true; done
  [ -f meter.pid ] && kill "$(cat meter.pid)" 2>/dev/null || true
  wait 2>/dev/null || true
  PIDS=()
}
stop_all() { stop_envoy; stop_services; rm -f "$SECRETS"; }
trap stop_all EXIT
wait_for() {  # wait_for <seconds> <description> <command...>
  local deadline=$((SECONDS + $1)) what="$2"; shift 2
  until "$@" >/dev/null 2>&1; do [ $SECONDS -ge $deadline ] && fail "timed out waiting for: $what"; sleep 1; done
  ok "$what"
}
umask 077
: > "$SECRETS"
[ -n "${TEST_ASSERTION_KEY:-}" ] && printf '%s\n' "${TEST_ASSERTION_KEY#*:}" >> "$SECRETS"
S3LIB='from pyarrow import fs
import sys
S3 = fs.S3FileSystem(access_key="fddp_dev", secret_key="fddp_dev_local_only", region="us-east-1", scheme="http", endpoint_override="localhost:9000")
B = "fddp-raw-predictions"
'
# size.py <tenant>: the bytes stored for the tenant, predictions and labels
printf '%s' "$S3LIB" > size.py
cat >> size.py <<'EOF'
print(sum(i.size for root in ("", "ground_truth/")
          for i in S3.get_file_info(fs.FileSelector(f"{B}/{root}tenant_id={sys.argv[1]}", recursive=True, allow_not_found=True))
          if i.type == fs.FileType.File))
EOF
# label.py <tenant> put|delete: a 12345-byte object where the archival worker keeps labels
printf '%s' "$S3LIB" > label.py
cat >> label.py <<'EOF'
path = f"{B}/ground_truth/tenant_id={sys.argv[1]}/date=2026-01-01/usage-e2e.bin"
if sys.argv[2] == "put":
    with S3.open_output_stream(path) as f:
        f.write(b"x" * 12345)
else:
    S3.delete_file(path)
EOF

# ---- 1. build ----
gw_build "$R" "$W/bin" || fail "build the auth service and the harness tools"
for m in apps/ingestion-service apps/billing-service workers/archival-worker; do
  (cd "$R/$m" && go build -o "$W/bin/$(basename "$m")" .) || fail "go build $m"
done
ok "built the auth service, the OIDC stub, ingestion, the archival worker and the billing service"

# ---- 2. issuer, services, auth service, Envoy ----
ISS=http://127.0.0.1:18903
"$W/bin/oidcstub" 127.0.0.1:18903 > logs/oidcstub.log 2>&1 & PIDS+=($!)
wait_for 20 "OIDC stub serving discovery" curl -sf "$ISS/.well-known/openid-configuration"
env POSTGRES_HOST=localhost POSTGRES_PORT=5432 POSTGRES_DB=fddp REDIS_ADDR=localhost:6379 REDIS_PASSWORD=fddp_dev_local_only \
    OIDC_ISSUER_URL="$ISS" OIDC_CLIENT_ID=fddp-usage-e2e PORT=18682 POSTGRES_USER=fddp_ingestion POSTGRES_PASSWORD=fddp_ingestion_local_only \
    "$W/bin/ingestion-service" > logs/ingestion-service.log 2>&1 & PIDS+=($!)
# the ingestion service creates the topic, so it starts first
wait_for 60 "ingestion service listening" bash -c "[ \"\$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:18682/v1/none)\" != 000 ]"
env ARCHIVE_S3_ENDPOINT=http://localhost:9000 ARCHIVE_S3_ACCESS_KEY_ID=fddp_dev ARCHIVE_S3_SECRET_ACCESS_KEY=fddp_dev_local_only \
    ARCHIVE_BUCKET=fddp-raw-predictions ARCHIVE_FLUSH_INTERVAL=2s ARCHIVE_RETENTION_ENABLED=false \
    "$W/bin/archival-worker" > logs/archival-worker.log 2>&1 & PIDS+=($!)
BILLING=(POSTGRES_HOST=localhost POSTGRES_PORT=5432 POSTGRES_DB=fddp USAGE_METER_POSTGRES_PASSWORD=fddp_usage_meter_local_only)
env "${BILLING[@]}" USAGE_METER_ENABLED=false USAGE_STORAGE_ENABLED=true USAGE_API_ENABLED=true USAGE_STORAGE_INTERVAL=2s \
    S3_ENDPOINT=http://localhost:9000 S3_ACCESS_KEY_ID=fddp_dev S3_SECRET_ACCESS_KEY=fddp_dev_local_only ARCHIVE_BUCKET=fddp-raw-predictions \
    USAGE_API_POSTGRES_PASSWORD=fddp_usage_local_only PORT=18683 OIDC_ISSUER_URL="$ISS" OIDC_CLIENT_ID=fddp-usage-e2e \
    "$W/bin/billing-service" > logs/billing-api.log 2>&1 & PIDS+=($!)
start_meter() {  # start_meter <log>
  env "${BILLING[@]}" USAGE_METER_ENABLED=true USAGE_STORAGE_ENABLED=false USAGE_API_ENABLED=false KAFKA_BOOTSTRAP_SERVERS=localhost:9092 \
      "$W/bin/billing-service" > "$1" 2>&1 &
  echo $! > meter.pid
}
start_meter logs/meter-1.log
wait_for 60 "billing service API listening" bash -c "[ \"\$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:18683/v1/none)\" != 000 ]"
# shellcheck disable=SC2046
env $(gw_auth_env 18690 "$ISS" fddp-usage-e2e) RATE_LIMIT_TENANT_RPS=500 RATE_LIMIT_TENANT_BURST=1000 RATE_LIMIT_KEY_RPS=200 RATE_LIMIT_KEY_BURST=400 \
    "$W/bin/api-gateway" > logs/auth-service.log 2>&1 & PIDS+=($!)
wait_for 30 "auth service healthy" curl -sf http://127.0.0.1:18690/healthz
gw_render_envoy "$R" "$PY" "$W/envoy-usage.json" 18600 18690 ingestion-service=18682 billing-service=18683 || fail "render envoy config"
gw_start_envoy "$ENVOY_NAME" "$W/envoy-usage.json" || fail "envoy --mode validate / start"
ok "envoy config validated by envoy --mode validate ($ENVOY_IMAGE)"
wait_for 60 "gateway answering (401 without a credential)" bash -c "[ \"\$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:18600/v1/usage)\" = 401 ]"

# ---- 3. the suite; the meter's crash, redelivery and restart when it asks ----
crash_meter() {
  local deadline=$((SECONDS + 240))
  until [ -f signals/crash ]; do [ $SECONDS -lt $deadline ] || return 1; sleep 0.5; done
  kill -9 "$(cat meter.pid)"
  touch signals/down
  # Kafka refuses the reset until the killed member's session has timed out (45 s).
  deadline=$((SECONDS + 120))
  until docker exec fddp-kafka /opt/kafka/bin/kafka-consumer-groups.sh --bootstrap-server localhost:9092 --group billing-usage \
          --topic predictions.raw --reset-offsets --to-earliest --execute > logs/group-reset.log 2>&1 \
        && grep -Eq '^billing-usage +predictions\.raw +[0-9]+ +[0-9]+' logs/group-reset.log; do
    [ $SECONDS -lt $deadline ] || return 1
    sleep 3
  done
  start_meter logs/meter-2.log
  touch signals/restarted
}
crash_meter & PIDS+=($!)
set +e
(cd "$R/apps/api-gateway" && env USAGE_E2E_URL=http://127.0.0.1:18600 USAGE_E2E_MINT_URL="$ISS/mint" USAGE_E2E_AUD=fddp-usage-e2e \
   USAGE_E2E_SECRETS_OUT="$SECRETS" USAGE_E2E_DIR="$W/signals" go test -count=1 -p 1 -json -run 'TestUsageE2E' ./... > "$W/usage.json")
rc=$?
set -e
cat "$W/usage.json" >> "$OUTJSON"
echo "usage suite: PASS=$(grep -c '"Action":"pass","Package"[^}]*"Test"' "$W/usage.json") FAIL=$(grep -c '"Action":"fail","Package"[^}]*"Test"' "$W/usage.json") SKIP=$(grep -c '"Action":"skip","Package"[^}]*"Test"' "$W/usage.json")"
grep -h '"Output":"    usage_e2e_test.go' "$W/usage.json" | sed 's/.*"Output":"//; s/\\n"}$//' | grep -v -F -f "$SECRETS" | head -30 || true
[ "$(grep -c '"Action":"pass","Package"[^}]*"Test":"TestUsageE2E_CountsOnceStorageAndRoles"' "$W/usage.json")" = 1 ] || rc=1
[ $rc = 0 ] || fail "usage end-to-end suite"
ok "usage end-to-end suite passed (the meter was killed, every event was delivered again)"

# ---- 4. the measured storage is the real object sizes ----
read -r A B < signals/tenants
stored() { q "SELECT storage_bytes FROM usage_counters WHERE tenant_id = '$1' ORDER BY storage_measured_at DESC NULLS LAST LIMIT 1"; }
exact() { local n; n=$("$PY" -I "$W/size.py" "$1") && [ "$n" -gt 0 ] && [ "$(stored "$1")" = "$n" ]; }
wait_for 60 "tenant A's storage equals its objects' sizes" exact "$A"
wait_for 60 "tenant B's storage equals its objects' sizes" exact "$B"
before=$(stored "$A"); before_b=$(stored "$B")
"$PY" -I label.py "$A" put || fail "store a label file"
wait_for 60 "a 12345-byte label file is added to A" bash -c "[ \"\$(PGPASSWORD=fddp_dev_local_only psql -X -q -tA -h localhost -U fddp_dev -d fddp -c \"SELECT max(storage_bytes) FROM usage_counters WHERE tenant_id = '$A'\")\" = $((before + 12345)) ]"
exact "$A" || fail "A's storage differs from its objects"
"$PY" -I label.py "$A" delete || fail "delete the label file"
wait_for 60 "A's storage goes down again when the file is deleted" bash -c "[ \"\$(PGPASSWORD=fddp_dev_local_only psql -X -q -tA -h localhost -U fddp_dev -d fddp -c \"SELECT max(storage_bytes) FROM usage_counters WHERE tenant_id = '$A'\")\" = $before ]"
[ "$(stored "$B")" = "$before_b" ] || fail "B's storage changed with A's file"
ok "storage: A $before bytes, B $before_b bytes, both exact"

# ---- 5. no key in any log ----
stop_services
stop_envoy
n=$(wc -l < "$SECRETS")
[ "$n" -ge 2 ] || fail "the suite recorded no key"
logs=(logs/auth-service.log logs/ingestion-service.log logs/archival-worker.log logs/billing-api.log logs/meter-1.log logs/meter-2.log logs/envoy.log logs/oidcstub.log)
for f in logs/auth-service.log logs/ingestion-service.log logs/billing-api.log logs/meter-1.log logs/meter-2.log logs/envoy.log; do [ -s "$f" ] || fail "missing log $f"; done
hits=$( (grep -c -F -f "$SECRETS" "${logs[@]}" || true) | awk -F: '{s+=$2} END {print s+0}')
[ "$hits" = 0 ] || fail "$hits log line(s) contain a key or secret from this run"
ok "no key or secret ($n checked) in the logs of the auth service, the services, Envoy and the OIDC stub"
echo "usage e2e: all checks passed"
