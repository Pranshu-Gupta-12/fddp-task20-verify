#!/usr/bin/env bash
# auditlog-e2e.sh <repo-dir> <work-dir> <venv-python> <go-json-out> [<envoy-log-out>]
# Task 36 (audit log API and export, ADR-0026): the audit log end to end on the real dev stack.
#   1. builds the auth service, the OIDC stub, the RBAC service and the audit service;
#   2. starts the RBAC service (to make changes), the audit service with all four loops (relay → Kafka
#      → sink as fddp_audit_relay / fddp_audit_writer; the API as fddp_audit_reader; the export worker
#      as fddp_audit_exporter, writing to MinIO), the auth service as fddp_gateway and the pinned Envoy;
#   3. runs `go test -run TestAuditLogE2E` in apps/api-gateway, APPENDING its JSON to <go-json-out>:
#      changes made through the gateway reach the list; filters and paging; the owner only; another
#      tenant sees none; an export is requested, finished by the worker and downloaded as JSON Lines
#      matching its row count; another tenant gets 404; the export request is itself audited;
#   4. stops everything and proves that no log holds a key or secret of the run.
# Every check prints "OK ..." or exits non-zero with the reason. Keys are never printed.
set -euo pipefail
R="$(cd "${1:?repo}" && pwd)"; W="${2:?work dir}"; PY="${3:?venv python}"; OUTJSON="${4:?go json out}"; ENVOY_LOG_OUT="${5:-}"
H="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=gateway-lib.sh
. "$H/gateway-lib.sh"
rm -rf "$W" && mkdir -p "$W/logs" "$W/bin" && cd "$W"
ENVOY_NAME=fddp-harness-envoy-audit
SECRETS="$W/secrets.txt"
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
for m in rbac-service audit-service; do
  (cd "$R/apps/$m" && go build -o "$W/bin/$m" .) || fail "go build $m"
done
ok "built the auth service, the OIDC stub, the RBAC service and the audit service"

# ---- 2. issuer, services, auth service, Envoy ----
ISS=http://127.0.0.1:18902
"$W/bin/oidcstub" 127.0.0.1:18902 > logs/oidcstub.log 2>&1 & PIDS+=($!)
wait_for 20 "OIDC stub serving discovery" curl -sf "$ISS/.well-known/openid-configuration"
COMMON=(POSTGRES_HOST=localhost POSTGRES_PORT=5432 POSTGRES_DB=fddp REDIS_ADDR=localhost:6379 REDIS_PASSWORD=fddp_dev_local_only
        OIDC_ISSUER_URL="$ISS" OIDC_CLIENT_ID=fddp-audit-e2e)
env "${COMMON[@]}" PORT=18586 POSTGRES_USER=fddp_rbac POSTGRES_PASSWORD=fddp_rbac_local_only \
    KEYCLOAK_URL=http://127.0.0.1:9 KEYCLOAK_REALM=fddp KEYCLOAK_CLIENT_ID=fddp-accounts KEYCLOAK_CLIENT_SECRET=unused-in-auditlog-e2e \
    INTERNAL_TOKEN="$(openssl rand -hex 24)" "$W/bin/rbac-service" > logs/rbac-service.log 2>&1 & PIDS+=($!)
env POSTGRES_HOST=localhost POSTGRES_PORT=5432 POSTGRES_DB=fddp PORT=18589 \
    AUDIT_RELAY_ENABLED=true AUDIT_SINK_ENABLED=true AUDIT_API_ENABLED=true AUDIT_EXPORT_ENABLED=true \
    AUDIT_RELAY_POSTGRES_USER=fddp_audit_relay AUDIT_RELAY_POSTGRES_PASSWORD=fddp_audit_relay_local_only \
    AUDIT_SINK_POSTGRES_USER=fddp_audit_writer AUDIT_SINK_POSTGRES_PASSWORD=fddp_audit_writer_local_only \
    AUDIT_API_POSTGRES_PASSWORD=fddp_audit_reader_local_only AUDIT_EXPORT_POSTGRES_PASSWORD=fddp_audit_exporter_local_only \
    OIDC_ISSUER_URL="$ISS" OIDC_CLIENT_ID=fddp-audit-e2e AUDIT_RELAY_POLL_INTERVAL=500ms AUDIT_EXPORT_POLL_INTERVAL=1s \
    KAFKA_BOOTSTRAP_SERVERS=localhost:9092 \
    S3_ENDPOINT=http://localhost:9000 S3_ACCESS_KEY_ID=fddp_dev S3_SECRET_ACCESS_KEY=fddp_dev_local_only S3_FORCE_PATH_STYLE=true S3_REGION=us-east-1 \
    "$W/bin/audit-service" > logs/audit-service.log 2>&1 & PIDS+=($!)
for p in 18586 18589; do
  wait_for 90 "service listening on $p" bash -c "[ \"\$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:$p/v1/none)\" != 000 ]"
done
grep -q "API listening" logs/audit-service.log || fail "the audit service's API did not start"
# shellcheck disable=SC2046
env $(gw_auth_env 18590 "$ISS" fddp-audit-e2e) RATE_LIMIT_TENANT_RPS=500 RATE_LIMIT_TENANT_BURST=1000 \
    "$W/bin/api-gateway" > logs/auth-service.log 2>&1 & PIDS+=($!)
wait_for 30 "auth service healthy" curl -sf http://127.0.0.1:18590/healthz
gw_render_envoy "$R" "$PY" "$W/envoy-audit.json" 18500 18590 rbac-service=18586 audit-service=18589 || fail "render envoy config"
gw_start_envoy "$ENVOY_NAME" "$W/envoy-audit.json" || fail "envoy --mode validate / start"
ok "envoy config validated by envoy --mode validate ($ENVOY_IMAGE)"
wait_for 60 "gateway answering (401 without a credential)" bash -c "[ \"\$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:18500/v1/audit-log)\" = 401 ]"

# ---- 3. the suite ----
set +e
(cd "$R/apps/api-gateway" && env AUDITLOG_E2E_URL=http://127.0.0.1:18500 AUDITLOG_E2E_MINT_URL="$ISS/mint" AUDITLOG_E2E_AUD=fddp-audit-e2e \
   AUDITLOG_E2E_SECRETS_OUT="$SECRETS" go test -count=1 -p 1 -json -run 'TestAuditLogE2E' ./... > "$W/keys.json")
rc=$?
set -e
cat "$W/keys.json" >> "$OUTJSON"
echo "audit-log suite: PASS=$(grep -c '"Action":"pass","Package"[^}]*"Test"' "$W/keys.json") FAIL=$(grep -c '"Action":"fail","Package"[^}]*"Test"' "$W/keys.json") SKIP=$(grep -c '"Action":"skip","Package"[^}]*"Test"' "$W/keys.json")"
grep -h '"Output":"    auditlog_e2e_test.go' "$W/keys.json" | sed 's/.*"Output":"//; s/\\n"}$//' | grep -v -F -f "$SECRETS" | head -30 || true
[ "$(grep -c '"Action":"pass","Package"[^}]*"Test":"TestAuditLogE2E_ListFilterExportDownload"' "$W/keys.json")" = 1 ] || rc=1
[ $rc = 0 ] || fail "audit-log end-to-end suite"
ok "audit-log end-to-end suite passed"
grep -q "export .* completed" logs/audit-service.log || fail "the export worker did not log a completed export"

# ---- 4. no key in any log ----
for p in "${PIDS[@]}"; do kill "$p" 2>/dev/null || true; done; wait 2>/dev/null || true; PIDS=()
stop_envoy
n=$(wc -l < "$SECRETS")
[ "$n" -ge 1 ] || fail "the suite recorded no key"
logs=(logs/auth-service.log logs/rbac-service.log logs/audit-service.log logs/envoy.log logs/oidcstub.log)
for f in logs/auth-service.log logs/rbac-service.log logs/audit-service.log logs/envoy.log; do [ -s "$f" ] || fail "missing log $f"; done
hits=$( (grep -c -F -f "$SECRETS" "${logs[@]}" || true) | awk -F: '{s+=$2} END {print s+0}')
[ "$hits" = 0 ] || fail "$hits log line(s) contain a key or secret from this run"
ok "no key or secret ($n checked) in the logs of the auth service, the services, Envoy and the OIDC stub"
echo "audit-log e2e: all checks passed"
