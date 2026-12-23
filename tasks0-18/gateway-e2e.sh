#!/usr/bin/env bash
# gateway-e2e.sh <repo-dir> <work-dir> <venv-python> <go-json-out> [<envoy-log-out>]
# Task 23 (API Gateway, ADR-0013): the gateway end-to-end suite on the real dev stack.
#   1. builds the auth service, the OIDC stub and the six services;
#   2. starts the six services on their own logins (Task 22) and the auth service as
#      fddp_gateway (migration 0025); the query service gets an OIDC client ID the gateway
#      does not use, so the suite can prove the service's own check still runs (G3);
#   3. starts the pinned Envoy with apps/api-gateway/envoy/envoy.yaml (addresses rewritten);
#   4. runs `go test -run TestGatewayE2E` in apps/api-gateway, APPENDING its JSON to <go-json-out>
#      (the module's go-all-modules file, where these tests were skipped: checker.py keeps the
#      later result per test, so they count as passed or failed here, never as skipped);
#   5. stops the auth service and checks that Envoy then refuses every request (503).
# Every check prints "OK ..." or exits non-zero with the reason.
# On exit, Envoy's log (warnings and the access log: method, path, status, flags, duration;
# no credential header) is copied to <envoy-log-out> when given (r22; uploaded after sanitizing).
set -euo pipefail
R="$(cd "${1:?repo}" && pwd)"; W="${2:?work dir}"; PY="${3:?venv python}"; OUTJSON="${4:?go json out}"; ENVOY_LOG_OUT="${5:-}"
H="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=gateway-lib.sh
. "$H/gateway-lib.sh"
rm -rf "$W" && mkdir -p "$W/logs" "$W/bin" && cd "$W"
ENVOY_NAME=fddp-harness-envoy-gw
fail() { echo "FAIL: $*"; for f in logs/*.log; do echo "--- $f (tail)"; tail -n 30 "$f"; done; exit 1; }
ok() { echo "OK $*"; }
PIDS=()
stop_all() {
  # Stop Envoy first: it buffers the access log (64 KiB or 10 s) and flushes the rest on a
  # clean shutdown; reading a running Envoy lost the end of run #22's gateway log (r23).
  docker stop -t 10 "$ENVOY_NAME" >/dev/null 2>&1 || true
  docker logs "$ENVOY_NAME" > logs/envoy.log 2>&1 || true
  if [ -n "$ENVOY_LOG_OUT" ]; then cp logs/envoy.log "$ENVOY_LOG_OUT" || true; fi
  docker rm -f "$ENVOY_NAME" >/dev/null 2>&1 || true
  for p in "${PIDS[@]:-}"; do [ -n "$p" ] && kill "$p" 2>/dev/null || true; done; wait 2>/dev/null || true
}
trap stop_all EXIT
wait_for() {  # wait_for <seconds> <description> <command...>
  local deadline=$((SECONDS + $1)) what="$2"; shift 2
  until "$@" >/dev/null 2>&1; do [ $SECONDS -ge $deadline ] && fail "timed out waiting for: $what"; sleep 1; done
  ok "$what"
}

# ---- 1. build ----
gw_build "$R" "$W/bin" || fail "build auth service / oidc stub"
for m in model-registry-service ingestion-service baseline-service query-service alert-rule-service notification-service rbac-service audit-service billing-service; do
  (cd "$R/apps/$m" && go build -o "$W/bin/$m" .) || fail "go build $m"
done
ok "built the auth service, the OIDC stub and the nine services (Task 34: the RBAC service; Task 36: the audit service's API; Task 37: the billing service's usage API)"

# ---- 2. issuer, services, auth service ----
ISS=http://127.0.0.1:18900
"$W/bin/oidcstub" 127.0.0.1:18900 > logs/oidcstub.log 2>&1 & PIDS+=($!)
wait_for 20 "OIDC stub serving discovery" curl -sf "$ISS/.well-known/openid-configuration"

COMMON=(POSTGRES_HOST=localhost POSTGRES_PORT=5432 POSTGRES_DB=fddp REDIS_ADDR=localhost:6379 REDIS_PASSWORD=fddp_dev_local_only
        OIDC_ISSUER_URL="$ISS" OIDC_CLIENT_ID=fddp-gw-e2e)
declare -A PORT=([model-registry-service]=18081 [ingestion-service]=18082 [baseline-service]=18083
                 [query-service]=18084 [alert-rule-service]=18085 [notification-service]=18086 [rbac-service]=18088 [audit-service]=18089 [billing-service]=18091)
declare -A LOGIN=([model-registry-service]=fddp_registry [ingestion-service]=fddp_ingestion [baseline-service]=fddp_baseline
                  [query-service]=fddp_query [alert-rule-service]=fddp_alert_rules [notification-service]=fddp_notification
                  [rbac-service]=fddp_rbac [audit-service]=fddp_audit_reader [billing-service]=fddp_usage)
KEYRING="h23:$(head -c 32 /dev/urandom | base64 | tr -d '\n')"
for m in "${!PORT[@]}"; do
  extra=()
  case "$m" in
    query-service) extra=(OIDC_CLIENT_ID=fddp-gw-e2e-query TIMESCALE_HOST=localhost TIMESCALE_PORT=5433 TIMESCALE_DB=fddp_metrics
                          TIMESCALE_USER=fddp_metrics_reader TIMESCALE_PASSWORD=fddp_metrics_reader_local_only
                          # Task 39C: the export operations (no export worker here).
                          DRIFT_EXPORT_ENABLED=true S3_ENDPOINT=http://localhost:9000 S3_ACCESS_KEY_ID=fddp_dev
                          S3_SECRET_ACCESS_KEY=fddp_dev_local_only S3_REGION=us-east-1) ;;
    notification-service) extra=(NOTIFICATION_API_ENABLED=true NOTIFICATION_ROUTER_ENABLED=false NOTIFICATION_RELAY_ENABLED=false
                                 NOTIFICATION_SECRET_KEYS="$KEYRING" NOTIFICATION_SECRET_ACTIVE_KEY_ID=h23 FDDP_ENVIRONMENT=test
                                 SMTP_HOST=localhost SMTP_PORT=2525 SMTP_FROM=alerts@example.test SMTP_MESSAGE_ID_DOMAIN=example.test
                                 SMTP_REQUIRE_STARTTLS=false) ;;
    # Task 34: the RBAC service needs its Keycloak client and shared secret to start; this suite never
    # reaches Keycloak (no user here is signed in to a tenant through it) nor the internal sign-in.
    rbac-service) extra=(KEYCLOAK_URL=http://127.0.0.1:9 KEYCLOAK_REALM=fddp KEYCLOAK_CLIENT_ID=fddp-accounts
                         KEYCLOAK_CLIENT_SECRET=unused-in-gateway-e2e INTERNAL_TOKEN="$(openssl rand -hex 24)") ;;
    # Task 36: the audit service's API only (no relay, sink or export worker here).
    audit-service) extra=(AUDIT_RELAY_ENABLED=false AUDIT_SINK_ENABLED=false AUDIT_API_ENABLED=true
                          AUDIT_API_POSTGRES_PASSWORD=fddp_audit_reader_local_only
                          S3_ENDPOINT=http://localhost:9000 S3_ACCESS_KEY_ID=fddp_dev S3_SECRET_ACCESS_KEY=fddp_dev_local_only
                          S3_FORCE_PATH_STYLE=true S3_REGION=us-east-1) ;;
    # Task 37: the billing service's usage API only (no meter or storage measurement here).
    billing-service) extra=(USAGE_METER_ENABLED=false USAGE_STORAGE_ENABLED=false USAGE_API_ENABLED=true
                            USAGE_API_POSTGRES_PASSWORD=fddp_usage_local_only) ;;
  esac
  env "${COMMON[@]}" PORT="${PORT[$m]}" POSTGRES_USER="${LOGIN[$m]}" POSTGRES_PASSWORD="${LOGIN[$m]}_local_only" "${extra[@]}" \
    "$W/bin/$m" > "logs/$m.log" 2>&1 & PIDS+=($!)
done
for m in "${!PORT[@]}"; do
  wait_for 60 "$m listening on ${PORT[$m]}" bash -c "[ \"\$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:${PORT[$m]}/v1/none)\" != 000 ]"
done
# shellcheck disable=SC2046
env $(gw_auth_env 18090 "$ISS" fddp-gw-e2e) RATE_LIMIT_TENANT_RPS=500 RATE_LIMIT_TENANT_BURST=1000 \
    RATE_LIMIT_KEY_RPS=20 RATE_LIMIT_KEY_BURST=40 "$W/bin/api-gateway" > logs/auth-service.log 2>&1 & AUTH=$!; PIDS+=($AUTH)
wait_for 30 "auth service healthy" curl -sf http://127.0.0.1:18090/healthz
# Task 24: every path outside /v1 and /auth is the dashboard route; a placeholder page here.
mkdir -p "$W/www" && printf '<!doctype html><title>placeholder</title><div id="root"></div>\n' > "$W/www/index.html"
"$W/bin/staticsrv" 127.0.0.1:18087 "$W/www" > logs/staticsrv.log 2>&1 & PIDS+=($!)
wait_for 20 "static server (dashboard route) serving" curl -sf http://127.0.0.1:18087/

# ---- 3. Envoy (pinned) ----
args=(web-dashboard=18087); for m in "${!PORT[@]}"; do args+=("$m=${PORT[$m]}"); done
gw_render_envoy "$R" "$PY" "$W/envoy-gw.json" 18000 18090 "${args[@]}" || fail "render envoy config"
gw_start_envoy "$ENVOY_NAME" "$W/envoy-gw.json" || fail "envoy --mode validate / start"
ok "envoy config validated by envoy --mode validate ($ENVOY_IMAGE)"
wait_for 60 "gateway answering (401 without a credential)" bash -c "[ \"\$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:18000/v1/models)\" = 401 ]"

# ---- 4. the suite ----
SERVICES=$(for m in "${!PORT[@]}"; do printf '%s=http://127.0.0.1:%s,' "$m" "${PORT[$m]}"; done)
set +e
(cd "$R/apps/api-gateway" && env GATEWAY_E2E_URL=http://127.0.0.1:18000 GATEWAY_E2E_SERVICES="${SERVICES%,}" \
   GATEWAY_E2E_MINT_URL="$ISS/mint" GATEWAY_E2E_AUD=fddp-gw-e2e,fddp-gw-e2e-query GATEWAY_E2E_GATEWAY_AUD=fddp-gw-e2e \
   go test -count=1 -p 1 -json -run 'TestGatewayE2E' ./... > "$W/e2e.json")
rc=$?
set -e
cat "$W/e2e.json" >> "$OUTJSON"
grep -h '"Output":"    gateway_e2e_test.go' "$W/e2e.json" | sed 's/.*"Output":"//; s/\\n"}$//' | head -20 || true
echo "gateway suite: PASS=$(grep -c '"Action":"pass","Package"[^}]*"Test"' "$W/e2e.json") FAIL=$(grep -c '"Action":"fail","Package"[^}]*"Test"' "$W/e2e.json") SKIP=$(grep -c '"Action":"skip","Package"[^}]*"Test"' "$W/e2e.json")"
[ $rc = 0 ] || fail "gateway end-to-end suite"
ok "gateway end-to-end suite passed"

# ---- 5. auth service down: Envoy fails closed ----
kill "$AUTH"; wait "$AUTH" 2>/dev/null || true
for i in 1 2 3; do
  s=$(gw_status http://127.0.0.1:18000/v1/models -H "Authorization: Bearer x")
  [ "$s" = 503 ] || fail "auth service down: gateway answered $s, want 503"
done
s=$(gw_status http://127.0.0.1:18000/v1/predictions -X POST -H "X-Api-Key: x" -d '{}')
[ "$s" = 503 ] || fail "auth service down: POST answered $s, want 503"
ok "auth service down: every request refused with 503 (fail closed)"
echo "gateway e2e: all checks passed"
