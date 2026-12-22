#!/usr/bin/env bash
# apikeys-e2e.sh <repo-dir> <work-dir> <venv-python> <go-json-out> [<envoy-log-out>]
# Task 35 (workspace settings and API keys, ADR-0025): the API-key life cycle on the real dev stack.
#   1. builds the auth service, the OIDC stub, the RBAC service and the ingestion service;
#   2. starts the RBAC service (its own login fddp_rbac; rotation window shortened to 1 minute for
#      CI, the real default is 24 hours) and the ingestion service (fddp_ingestion), the auth service
#      as fddp_gateway with a short API-key cache (5 s), and the pinned Envoy (addresses rewritten only);
#   3. runs `go test -run TestAPIKeysE2E` in apps/api-gateway, APPENDING its JSON to <go-json-out>:
#      settings read and changed by the owner only; a key created through the gateway and used to send
#      predictions; rotated (both keys work until the window ends, then only the new one); revoked
#      (refused within the cache lifetime); another tenant gets 404; a key cannot manage keys; five
#      audit events without a key;
#   4. stops everything and proves that no log holds a key the run created.
# Every check prints "OK ..." or exits non-zero with the reason. Keys are never printed.
set -euo pipefail
R="$(cd "${1:?repo}" && pwd)"; W="${2:?work dir}"; PY="${3:?venv python}"; OUTJSON="${4:?go json out}"; ENVOY_LOG_OUT="${5:-}"
H="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=gateway-lib.sh
. "$H/gateway-lib.sh"
rm -rf "$W" && mkdir -p "$W/logs" "$W/bin" && cd "$W"
ENVOY_NAME=fddp-harness-envoy-keys
SECRETS="$W/secrets.txt"
WINDOW=1m
CACHE_TTL=5s
fail() { echo "FAIL: $*"; for f in logs/*.log; do echo "--- $f (tail)"; tail -n 30 "$f" | grep -v -F -f "$SECRETS" 2>/dev/null || tail -n 30 "$f"; done; exit 1; }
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
for m in rbac-service ingestion-service; do
  (cd "$R/apps/$m" && go build -o "$W/bin/$m" .) || fail "go build $m"
done
ok "built the auth service, the OIDC stub, the RBAC service and the ingestion service"

# ---- 2. issuer, services, auth service, Envoy ----
ISS=http://127.0.0.1:18901
"$W/bin/oidcstub" 127.0.0.1:18901 > logs/oidcstub.log 2>&1 & PIDS+=($!)
wait_for 20 "OIDC stub serving discovery" curl -sf "$ISS/.well-known/openid-configuration"
COMMON=(POSTGRES_HOST=localhost POSTGRES_PORT=5432 POSTGRES_DB=fddp REDIS_ADDR=localhost:6379 REDIS_PASSWORD=fddp_dev_local_only
        OIDC_ISSUER_URL="$ISS" OIDC_CLIENT_ID=fddp-keys-e2e)
env "${COMMON[@]}" PORT=18486 POSTGRES_USER=fddp_rbac POSTGRES_PASSWORD=fddp_rbac_local_only API_KEY_ROTATION_WINDOW="$WINDOW" \
    KEYCLOAK_URL=http://127.0.0.1:9 KEYCLOAK_REALM=fddp KEYCLOAK_CLIENT_ID=fddp-accounts KEYCLOAK_CLIENT_SECRET=unused-in-apikeys-e2e \
    INTERNAL_TOKEN="$(openssl rand -hex 24)" "$W/bin/rbac-service" > logs/rbac-service.log 2>&1 & PIDS+=($!)
env "${COMMON[@]}" PORT=18482 POSTGRES_USER=fddp_ingestion POSTGRES_PASSWORD=fddp_ingestion_local_only \
    "$W/bin/ingestion-service" > logs/ingestion-service.log 2>&1 & PIDS+=($!)
for p in 18486 18482; do
  wait_for 60 "service listening on $p" bash -c "[ \"\$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:$p/v1/none)\" != 000 ]"
done
grep -q "API-key rotation window $WINDOW" logs/rbac-service.log || fail "the RBAC service did not take the rotation window"
# shellcheck disable=SC2046
env $(gw_auth_env 18490 "$ISS" fddp-keys-e2e) API_KEY_CACHE_TTL="$CACHE_TTL" RATE_LIMIT_TENANT_RPS=500 RATE_LIMIT_TENANT_BURST=1000 \
    RATE_LIMIT_KEY_RPS=200 RATE_LIMIT_KEY_BURST=400 "$W/bin/api-gateway" > logs/auth-service.log 2>&1 & PIDS+=($!)
wait_for 30 "auth service healthy" curl -sf http://127.0.0.1:18490/healthz
gw_render_envoy "$R" "$PY" "$W/envoy-keys.json" 18400 18490 rbac-service=18486 ingestion-service=18482 || fail "render envoy config"
gw_start_envoy "$ENVOY_NAME" "$W/envoy-keys.json" || fail "envoy --mode validate / start"
ok "envoy config validated by envoy --mode validate ($ENVOY_IMAGE)"
wait_for 60 "gateway answering (401 without a credential)" bash -c "[ \"\$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:18400/v1/tenant)\" = 401 ]"

# ---- 3. the suite ----
set +e
(cd "$R/apps/api-gateway" && env APIKEYS_E2E_URL=http://127.0.0.1:18400 APIKEYS_E2E_MINT_URL="$ISS/mint" APIKEYS_E2E_AUD=fddp-keys-e2e \
   APIKEYS_E2E_WINDOW="$WINDOW" APIKEYS_E2E_CACHE_TTL="$CACHE_TTL" APIKEYS_E2E_SECRETS_OUT="$SECRETS" \
   go test -count=1 -p 1 -json -run 'TestAPIKeysE2E' ./... > "$W/keys.json")
rc=$?
set -e
cat "$W/keys.json" >> "$OUTJSON"
echo "API-key suite: PASS=$(grep -c '"Action":"pass","Package"[^}]*"Test"' "$W/keys.json") FAIL=$(grep -c '"Action":"fail","Package"[^}]*"Test"' "$W/keys.json") SKIP=$(grep -c '"Action":"skip","Package"[^}]*"Test"' "$W/keys.json")"
grep -h '"Output":"    apikeys_e2e_test.go' "$W/keys.json" | sed 's/.*"Output":"//; s/\\n"}$//' | grep -v -F -f "$SECRETS" | head -30 || true
[ "$(grep -c '"Action":"pass","Package"[^}]*"Test":"TestAPIKeysE2E_SettingsCreateRotateRevoke"' "$W/keys.json")" = 1 ] || rc=1
[ $rc = 0 ] || fail "API-key end-to-end suite"
ok "API-key end-to-end suite passed"

# ---- 4. no key in any log ----
for p in "${PIDS[@]}"; do kill "$p" 2>/dev/null || true; done; wait 2>/dev/null || true; PIDS=()
stop_envoy
n=$(wc -l < "$SECRETS")
[ "$n" -ge 2 ] || fail "the suite recorded only $n key(s); expected the two keys it created"
logs=(logs/auth-service.log logs/rbac-service.log logs/ingestion-service.log logs/envoy.log logs/oidcstub.log)
for f in logs/auth-service.log logs/rbac-service.log logs/envoy.log; do [ -s "$f" ] || fail "missing log $f"; done
hits=$( (grep -c -F -f "$SECRETS" "${logs[@]}" || true) | awk -F: '{s+=$2} END {print s+0}')
[ "$hits" = 0 ] || fail "$hits log line(s) contain a key or secret from this run"
ok "no key or secret ($n checked) in the logs of the auth service, the services, Envoy and the OIDC stub"
echo "API-key e2e: all checks passed"
