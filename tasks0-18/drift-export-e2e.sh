#!/usr/bin/env bash
# drift-export-e2e.sh <repo-dir> <work-dir> <venv-python> <go-json-out> [<envoy-log-out>]
# Task 39C (drift results export, ADR-0031, migrations 0041 and timeseries/0010) end to end on the real stack:
#   1. builds the auth service, the OIDC stub and the query service;
#   2. starts the query service's API (as fddp_query and fddp_metrics_reader), the auth service and the
#      pinned Envoy; the export worker is the same binary with the API off, as fddp_drift_exporter and
#      fddp_metrics_exporter only, started, killed and restarted by the suite;
#   3. runs `go test -run TestDriftExportE2E` in apps/api-gateway, APPENDING its JSON to <go-json-out>:
#      who may export; three may wait; the daily and hourly files equal the database line by line (accuracy
#      and regression rows included, another workspace's rows not); a formula-like name is made harmless; too
#      many rows fail; the worker killed while reading leaves no file and the next one writes it whole;
#      expiry; another workspace gets 404; every request is audited;
#   4. the store: the expired file is gone, the kept one is there and private, nothing else is left;
#   5. no password or key in any log.
# Every check prints "OK ..." or exits non-zero with the reason.
set -euo pipefail
R="$(cd "${1:?repo}" && pwd)"; W="${2:?work dir}"; PY="${3:?venv python}"; OUTJSON="${4:?go json out}"; ENVOY_LOG_OUT="${5:-}"
H="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=gateway-lib.sh
. "$H/gateway-lib.sh"
rm -rf "$W" && mkdir -p "$W/logs" "$W/bin" && cd "$W"
ENVOY_NAME=fddp-harness-envoy-driftexport
SECRETS="$W/secrets.txt"
fail() { echo "FAIL: $*"; for f in logs/*.log; do echo "--- $f (tail)"; tail -n 30 "$f" | grep -v -F -f "$SECRETS" 2>/dev/null || true; done; exit 1; }
ok() { echo "OK $*"; }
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
stop_all() {
  stop_envoy
  for p in "${PIDS[@]:-}"; do [ -n "$p" ] && kill "$p" 2>/dev/null || true; done; wait 2>/dev/null || true
  rm -f "$SECRETS"
}
trap stop_all EXIT
wait_for() {  # wait_for <seconds> <description> <command...>
  local deadline=$((SECONDS + $1)) what="$2"; shift 2
  until "$@" >/dev/null 2>&1; do [ $SECONDS -ge $deadline ] && fail "timed out waiting for: $what"; sleep 1; done
  ok "$what"
}
umask 077
: > "$SECRETS"
[ -n "${TEST_ASSERTION_KEY:-}" ] && printf '%s\n' "${TEST_ASSERTION_KEY#*:}" >> "$SECRETS"

# ---- 1. build ----
gw_build "$R" "$W/bin" || fail "build the auth service and the harness tools"
(cd "$R/apps/query-service" && go build -o "$W/bin/query-service" .) || fail "go build query-service"
ok "built the auth service, the OIDC stub and the query service"

# ---- 2. issuer, query service, auth service, Envoy ----
ISS=http://127.0.0.1:18902
"$W/bin/oidcstub" 127.0.0.1:18902 > logs/oidcstub.log 2>&1 & PIDS+=($!)
wait_for 20 "OIDC stub serving discovery" curl -sf "$ISS/.well-known/openid-configuration"
DBS=(POSTGRES_HOST=localhost POSTGRES_PORT=5432 POSTGRES_DB=fddp TIMESCALE_HOST=localhost TIMESCALE_PORT=5433 TIMESCALE_DB=fddp_metrics)
S3=(S3_ENDPOINT=http://localhost:9000 S3_ACCESS_KEY_ID=fddp_dev S3_SECRET_ACCESS_KEY=fddp_dev_local_only S3_FORCE_PATH_STYLE=true
    S3_REGION=us-east-1 DRIFT_EXPORT_BUCKET=fddp-exports)
env "${DBS[@]}" "${S3[@]}" PORT=18584 POSTGRES_USER=fddp_query POSTGRES_PASSWORD=fddp_query_local_only \
    TIMESCALE_USER=fddp_metrics_reader TIMESCALE_PASSWORD=fddp_metrics_reader_local_only REDIS_ADDR=localhost:6379 \
    REDIS_PASSWORD=fddp_dev_local_only OIDC_ISSUER_URL="$ISS" OIDC_CLIENT_ID=fddp-driftexport-e2e DRIFT_EXPORT_ENABLED=true \
    "$W/bin/query-service" > logs/query-service.log 2>&1 & PIDS+=($!)
wait_for 60 "query service listening" bash -c "[ \"\$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:18584/v1/none)\" != 000 ]"
# The worker has its own two logins and nothing else: no API login, no OIDC, no Redis.
WORKER_ENV="$(printf '%s\n' "${DBS[@]}" "${S3[@]}" QUERY_API_ENABLED=false DRIFT_EXPORT_ENABLED=false DRIFT_EXPORT_WORKER_ENABLED=true \
    POSTGRES_USER=unused POSTGRES_PASSWORD= TIMESCALE_USER=unused TIMESCALE_PASSWORD= \
    DRIFT_EXPORT_POSTGRES_PASSWORD=fddp_drift_exporter_local_only DRIFT_EXPORT_TIMESCALE_PASSWORD=fddp_metrics_exporter_local_only \
    DRIFT_EXPORT_MAX_ROWS=2000 DRIFT_EXPORT_LEASE=10s DRIFT_EXPORT_POLL_INTERVAL=500ms)"
# shellcheck disable=SC2046
env $(gw_auth_env 18590 "$ISS" fddp-driftexport-e2e) RATE_LIMIT_TENANT_RPS=500 RATE_LIMIT_TENANT_BURST=1000 \
    "$W/bin/api-gateway" > logs/auth-service.log 2>&1 & PIDS+=($!)
wait_for 30 "auth service healthy" curl -sf http://127.0.0.1:18590/healthz
gw_render_envoy "$R" "$PY" "$W/envoy-driftexport.json" 18500 18590 query-service=18584 || fail "render envoy config"
gw_start_envoy "$ENVOY_NAME" "$W/envoy-driftexport.json" || fail "envoy --mode validate / start"
ok "envoy config validated by envoy --mode validate ($ENVOY_IMAGE)"
wait_for 60 "gateway answering (401 without a credential)" bash -c "[ \"\$(curl -s -o /dev/null -w '%{http_code}' -X POST http://127.0.0.1:18500/v1/export/drift)\" = 401 ]"

# ---- 3. the suite ----
set +e
(cd "$R/apps/api-gateway" && env DRIFTEXPORT_E2E_URL=http://127.0.0.1:18500 DRIFTEXPORT_E2E_MINT_URL="$ISS/mint" DRIFTEXPORT_E2E_AUD=fddp-driftexport-e2e \
   DRIFTEXPORT_E2E_WORKER_BIN="$W/bin/query-service" DRIFTEXPORT_E2E_WORKER_ENV="$WORKER_ENV" DRIFTEXPORT_E2E_WORKER_LOG="$W/logs/export-worker.log" \
   DRIFTEXPORT_E2E_TSDB_DSN="postgres://fddp_dev:fddp_dev_local_only@localhost:5433/fddp_metrics?sslmode=disable" \
   DRIFTEXPORT_E2E_KEYS_OUT="$W/keys.txt" go test -count=1 -p 1 -json -run 'TestDriftExportE2E' ./... > "$W/suite.json")
rc=$?
set -e
cat "$W/suite.json" >> "$OUTJSON"
echo "drift export suite: PASS=$(grep -c '"Action":"pass","Package"[^}]*"Test"' "$W/suite.json") FAIL=$(grep -c '"Action":"fail","Package"[^}]*"Test"' "$W/suite.json") SKIP=$(grep -c '"Action":"skip","Package"[^}]*"Test"' "$W/suite.json")"
grep -h '"Output":"    driftexport_e2e_test.go' "$W/suite.json" | sed 's/.*"Output":"//; s/\\n"}$//' | head -30 || true
[ "$(grep -c '"Action":"pass","Package"[^}]*"Test":"TestDriftExportE2E_RequestDownloadKillExpire"' "$W/suite.json")" = 1 ] || rc=1
[ $rc = 0 ] || fail "drift export end-to-end suite"
ok "drift export end-to-end suite passed"

# ---- 4. the store ----
KEPT="$(awk '$1 == "kept" {print $2}' keys.txt)"; GONE="$(awk '$1 == "gone" {print $2}' keys.txt)"
[ -n "$KEPT" ] && [ -n "$GONE" ] || fail "the suite named no files"
"$PY" -I - "$KEPT" "$GONE" <<'EOF' || fail "the store does not hold exactly the finished files"
import sys
from pyarrow import fs
kept, gone = sys.argv[1], sys.argv[2]
s3 = fs.S3FileSystem(access_key="fddp_dev", secret_key="fddp_dev_local_only", region="us-east-1", scheme="http", endpoint_override="localhost:9000")
tenant = "fddp-exports/" + kept.rsplit("/", 1)[0]
files = {i.path.removeprefix("fddp-exports/") for i in s3.get_file_info(fs.FileSelector(tenant, recursive=True)) if i.type == fs.FileType.File}
assert kept in files and gone not in files, "kept or expired file"
assert len(files) == 3, f"{len(files)} files, want 3 (hourly, filtered, the one after the kill)"
print("files of the workspace:", len(files))
EOF
s=$(gw_status "http://localhost:9000/fddp-exports/$KEPT")
[ "$s" = 403 ] || fail "the store answers $s to a request without credentials, want 403"
ok "the expired file is deleted, the lost attempt left nothing, the files are private"

# ---- 5. no secret in any log ----
for p in "${PIDS[@]}"; do kill "$p" 2>/dev/null || true; done; wait 2>/dev/null || true; PIDS=()
stop_envoy
for f in logs/auth-service.log logs/query-service.log logs/export-worker.log logs/envoy.log; do [ -s "$f" ] || fail "missing log $f"; done
grep -q "export .* completed" logs/export-worker.log || fail "the worker did not log a completed export"
if grep -l "_local_only" logs/*.log; then fail "a log contains a password"; fi
if [ -s "$SECRETS" ] && grep -l -F -f "$SECRETS" logs/*.log; then fail "a log contains the assertion key"; fi
ok "no password or key in any log"
echo "drift-export e2e: all checks passed"
