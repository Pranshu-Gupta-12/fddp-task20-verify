#!/usr/bin/env bash
# login-e2e.sh <repo-dir> <work-dir> <venv-python> <go-json-out> [<envoy-log-out>] [<dashboard-dist>]
# Task 24 (browser login, ADR-0014): the sign-in suite on the real dev stack.
#   1. builds the auth service, the static server, the model registry, the query service, (Task 32)
#      the baseline service and (Task 33) the alert-rule service; uses the
#      dashboard build of the web-dashboard step (<dashboard-dist>), or builds it;
#   2. starts Keycloak (pinned by digest) with a throw-away admin and sets up a realm through its admin API:
#      a confidential client with PKCE S256 required, refresh-token rotation (a reused refresh token is
#      refused), an API audience, tenant and role claims from admin-only user attributes, four test users;
#   3. starts the four services (issuer Keycloak, audience fddp-api), the auth service with browser login on,
#      the static server with the dashboard build and the pinned Envoy (addresses rewritten only);
#   4. runs `go test -run TestLoginE2E` in apps/api-gateway, APPENDING its JSON to <go-json-out> (as
#      gateway-e2e.sh does);
#   5. stops everything and proves that no log (auth service, services, static server, Envoy, Keycloak)
#      holds a secret value the run created or saw (session IDs, codes, states, ID-token hints, passwords,
#      the client secret, the session key) or any JWT.
# Every check prints "OK ..." or exits non-zero with the reason. Secrets are never printed.
set -euo pipefail
R="$(cd "${1:?repo}" && pwd)"; W="${2:?work dir}"; PY="${3:?venv python}"; OUTJSON="${4:?go json out}"
ENVOY_LOG_OUT="${5:-}"; DIST="${6:-}"
H="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=gateway-lib.sh
. "$H/gateway-lib.sh"
KEYCLOAK_IMAGE="quay.io/keycloak/keycloak:26.8.2@sha256:b12c63c23040beff917078db3d32acfefae21383dc96362cd4b47dd7a9e3ec43"
rm -rf "$W" && mkdir -p "$W/logs" "$W/bin" && cd "$W"
ENVOY_NAME=fddp-harness-envoy-login
KC_NAME=fddp-harness-keycloak
ORIGIN=http://127.0.0.1:18200
KC=http://127.0.0.1:18180
REALM=fddp
SECRETS="$W/secrets.txt"
fail() { echo "FAIL: $*"; for f in logs/*.log; do echo "--- $f (tail)"; tail -n 30 "$f" | grep -v -F -f "$SECRETS" 2>/dev/null || tail -n 30 "$f"; done; exit 1; }
ok() { echo "OK $*"; }
PIDS=()
CONTAINERS_STOPPED=0
stop_envoy_keycloak() {
  # Runs once: the suite calls it before the secrets check and the EXIT trap calls it again; a second
  # run found no containers and overwrote both logs with the daemon's error (run #24, r25).
  [ "$CONTAINERS_STOPPED" = 1 ] && return 0
  CONTAINERS_STOPPED=1
  # Stop Envoy before reading its log: it buffers the access log and flushes on a clean shutdown (r23).
  docker stop -t 10 "$ENVOY_NAME" >/dev/null 2>&1 || true
  docker logs "$ENVOY_NAME" > logs/envoy.log 2>&1 || true
  if [ -n "$ENVOY_LOG_OUT" ]; then cp logs/envoy.log "$ENVOY_LOG_OUT" || true; fi
  docker rm -f "$ENVOY_NAME" >/dev/null 2>&1 || true
  docker logs "$KC_NAME" > logs/keycloak.log 2>&1 || true
  docker rm -f "$KC_NAME" >/dev/null 2>&1 || true
}
stop_all() {
  stop_envoy_keycloak
  for p in "${PIDS[@]:-}"; do [ -n "$p" ] && kill "$p" 2>/dev/null || true; done; wait 2>/dev/null || true
  rm -f "$SECRETS"
}
trap stop_all EXIT
wait_for() {  # wait_for <seconds> <description> <command...>
  local deadline=$((SECONDS + $1)) what="$2"; shift 2
  until "$@" >/dev/null 2>&1; do [ $SECONDS -ge $deadline ] && fail "timed out waiting for: $what"; sleep 1; done
  ok "$what"
}
rand() { openssl rand -hex "$1"; }
umask 077
: > "$SECRETS"

# ---- 1. build ----
gw_build "$R" "$W/bin" || fail "build the auth service and the harness tools"
for m in model-registry-service query-service baseline-service alert-rule-service; do
  (cd "$R/apps/$m" && go build -o "$W/bin/$m" .) || fail "go build $m"
done
if [ -z "$DIST" ] || [ ! -f "$DIST/index.html" ]; then
  rm -rf "$W/dash" && cp -a "$R" "$W/dash" || fail "copy the repository for the dashboard build"
  (cd "$W/dash/apps/web-dashboard" && npm ci --no-audit --no-fund && npm run build) > logs/dashboard-build.log 2>&1 || fail "build the dashboard"
  DIST="$W/dash/apps/web-dashboard/dist"
fi
if grep -rl -e "dev-token-input" -e "DEVELOPMENT ONLY" "$DIST" >/dev/null; then fail "the dashboard build contains the development token UI"; fi
ok "built the auth service, the static server and the four services; dashboard build present"

# ---- 2. tenant, Keycloak, realm ----
TENANT=$(psql "$TEST_POSTGRES_OWNER_DSN" -X -q -v ON_ERROR_STOP=1 -tA \
  -c "INSERT INTO tenants (name, tier, region, status) VALUES ('t24-login', 'free', 'eu', 'active') RETURNING id::text")
[ -n "$TENANT" ] || fail "seed the tenant"
KC_ADMIN_PW=$(rand 16); CLIENT_SECRET=$(rand 24)
PW_VIEWER=$(rand 12); PW_ML=$(rand 12); PW_LOGOUT=$(rand 12); PW_NOROLE=$(rand 12)
SESSION_KEY=$(head -c 32 /dev/urandom | base64 | tr -d '\n')
printf '%s\n' "$KC_ADMIN_PW" "$CLIENT_SECRET" "$PW_VIEWER" "$PW_ML" "$PW_LOGOUT" "$PW_NOROLE" "$SESSION_KEY" >> "$SECRETS"
# Task 25: the run's assertion key is a secret of this suite too.
[ -n "${TEST_ASSERTION_KEY:-}" ] && printf '%s\n' "${TEST_ASSERTION_KEY#*:}" >> "$SECRETS"
docker rm -f "$KC_NAME" >/dev/null 2>&1 || true
docker run -d --name "$KC_NAME" --network host \
  -e KC_BOOTSTRAP_ADMIN_USERNAME=admin -e KC_BOOTSTRAP_ADMIN_PASSWORD="$KC_ADMIN_PW" \
  "$KEYCLOAK_IMAGE" start-dev --http-port=18180 --http-management-port=19180 >/dev/null || fail "start Keycloak"
wait_for 240 "Keycloak serving discovery ($KEYCLOAK_IMAGE)" curl -sf "$KC/realms/master/.well-known/openid-configuration"
env KC="$KC" REALM="$REALM" ORIGIN="$ORIGIN" TENANT="$TENANT" KC_ADMIN_PW="$KC_ADMIN_PW" CLIENT_SECRET="$CLIENT_SECRET" \
    USERS="alice:$PW_VIEWER:viewer bob:$PW_ML:ml_engineer dave:$PW_LOGOUT:viewer carol:$PW_NOROLE:" \
    "$PY" -I - <<'PYEOF' || fail "set up the Keycloak realm"
import json, os, urllib.error, urllib.parse, urllib.request
kc, realm, origin = os.environ["KC"], os.environ["REALM"], os.environ["ORIGIN"]

def call(method, path, body=None, token=None, form=None):
    data, headers = None, {}
    if form is not None:
        data, headers["Content-Type"] = urllib.parse.urlencode(form).encode(), "application/x-www-form-urlencoded"
    elif body is not None:
        data, headers["Content-Type"] = json.dumps(body).encode(), "application/json"
    if token:
        headers["Authorization"] = "Bearer " + token
    req = urllib.request.Request(kc + path, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            raw = r.read()
            return r.status, (json.loads(raw) if raw else None)
    except urllib.error.HTTPError as e:
        raise SystemExit(f"Keycloak {method} {path.split('?')[0]}: HTTP {e.code}")

_, t = call("POST", "/realms/master/protocol/openid-connect/token",
            form={"grant_type": "password", "client_id": "admin-cli", "username": "admin", "password": os.environ["KC_ADMIN_PW"]})
tok = t["access_token"]

def attr_mapper(name):
    return {"name": name, "protocol": "openid-connect", "protocolMapper": "oidc-usermodel-attribute-mapper", "consentRequired": False,
            "config": {"user.attribute": name, "claim.name": name, "jsonType.label": "String", "id.token.claim": "true",
                       "access.token.claim": "true", "userinfo.token.claim": "true", "introspection.token.claim": "true",
                       "multivalued": "false", "aggregate.attrs": "false"}}

call("POST", "/admin/realms", token=tok, body={
    "realm": realm, "enabled": True, "sslRequired": "none",
    "accessTokenLifespan": 60,                     # the gateway refreshes within 50 s of expiry: 10 s fresh
    "revokeRefreshToken": True, "refreshTokenMaxReuse": 0,  # rotation: a reused refresh token is refused
    "ssoSessionIdleTimeout": 1800, "ssoSessionMaxLifespan": 43200,
    "clients": [{
        "clientId": "fddp-dashboard", "name": "FDDP dashboard (API Gateway)", "enabled": True, "protocol": "openid-connect",
        "publicClient": False, "clientAuthenticatorType": "client-secret", "secret": os.environ["CLIENT_SECRET"],
        "standardFlowEnabled": True, "implicitFlowEnabled": False, "directAccessGrantsEnabled": False, "serviceAccountsEnabled": False,
        "redirectUris": [origin + "/auth/callback"], "webOrigins": [],
        "attributes": {"pkce.code.challenge.method": "S256", "post.logout.redirect.uris": origin + "/"},
        "protocolMappers": [attr_mapper("tenant_id"), attr_mapper("role"),
                            {"name": "api-audience", "protocol": "openid-connect", "protocolMapper": "oidc-audience-mapper",
                             "consentRequired": False, "config": {"included.custom.audience": "fddp-api", "id.token.claim": "false",
                                                                  "access.token.claim": "true", "introspection.token.claim": "true"}}],
    }],
})
print("OK realm created: confidential client with PKCE S256, refresh-token rotation, audience fddp-api")

# tenant_id and role are admin-only attributes: users can neither see nor change them (ADMIN_EDIT).
_, profile = call("GET", f"/admin/realms/{realm}/users/profile", token=tok)
profile["unmanagedAttributePolicy"] = "ADMIN_EDIT"
call("PUT", f"/admin/realms/{realm}/users/profile", token=tok, body=profile)
print("OK user profile: unmanaged attributes admin-only")

tenant = os.environ["TENANT"]
for spec in os.environ["USERS"].split():
    name, pw, role = spec.split(":")
    attrs = {"tenant_id": [tenant], "role": [role]} if role else {}
    call("POST", f"/admin/realms/{realm}/users", token=tok, body={
        "username": name, "enabled": True, "email": f"{name}@example.test", "emailVerified": True,
        "firstName": name.capitalize(), "lastName": "Tester", "attributes": attrs, "requiredActions": [],
        "credentials": [{"type": "password", "value": pw, "temporary": False}]})
    _, found = call("GET", f"/admin/realms/{realm}/users?exact=true&briefRepresentation=false&username={name}", token=tok)
    got = (found or [{}])[0].get("attributes") or {}
    if {k: got.get(k) for k in attrs} != attrs:
        raise SystemExit(f"user {name}: Keycloak did not keep the tenant/role attributes")
print("OK four users: viewer, ml_engineer, a viewer for sign-out, one without tenant or role")
PYEOF

# ---- 3. services, auth service, static server, Envoy ----
ISS="$KC/realms/$REALM"
COMMON=(POSTGRES_HOST=localhost POSTGRES_PORT=5432 POSTGRES_DB=fddp REDIS_ADDR=localhost:6379 REDIS_PASSWORD=fddp_dev_local_only
        OIDC_ISSUER_URL="$ISS" OIDC_CLIENT_ID=fddp-api)
EXPORT_S3=(S3_ENDPOINT=http://localhost:9000 S3_ACCESS_KEY_ID=fddp_dev S3_SECRET_ACCESS_KEY=fddp_dev_local_only S3_FORCE_PATH_STYLE=true
           S3_REGION=us-east-1 DRIFT_EXPORT_BUCKET=fddp-exports)
env "${COMMON[@]}" PORT=18281 POSTGRES_USER=fddp_registry POSTGRES_PASSWORD=fddp_registry_local_only \
  "$W/bin/model-registry-service" > logs/model-registry-service.log 2>&1 & PIDS+=($!)
env "${COMMON[@]}" PORT=18284 POSTGRES_USER=fddp_query POSTGRES_PASSWORD=fddp_query_local_only \
  TIMESCALE_HOST=localhost TIMESCALE_PORT=5433 TIMESCALE_DB=fddp_metrics TIMESCALE_USER=fddp_metrics_reader \
  TIMESCALE_PASSWORD=fddp_metrics_reader_local_only "${EXPORT_S3[@]}" DRIFT_EXPORT_ENABLED=true "$W/bin/query-service" > logs/query-service.log 2>&1 & PIDS+=($!)
# Task 39D: the export worker, as its own two logins, for the dashboard's results download.
env POSTGRES_HOST=localhost POSTGRES_PORT=5432 POSTGRES_DB=fddp TIMESCALE_HOST=localhost TIMESCALE_PORT=5433 TIMESCALE_DB=fddp_metrics \
  "${EXPORT_S3[@]}" QUERY_API_ENABLED=false DRIFT_EXPORT_ENABLED=false DRIFT_EXPORT_WORKER_ENABLED=true \
  POSTGRES_USER=unused POSTGRES_PASSWORD= TIMESCALE_USER=unused TIMESCALE_PASSWORD= \
  DRIFT_EXPORT_POSTGRES_PASSWORD=fddp_drift_exporter_local_only DRIFT_EXPORT_TIMESCALE_PASSWORD=fddp_metrics_exporter_local_only \
  DRIFT_EXPORT_POLL_INTERVAL=500ms "$W/bin/query-service" > logs/export-worker.log 2>&1 & PIDS+=($!)
# Task 32: the baseline service, as its own login, for the Reprocess jobs view's baseline list.
env "${COMMON[@]}" PORT=18283 POSTGRES_USER=fddp_baseline POSTGRES_PASSWORD=fddp_baseline_local_only \
  "$W/bin/baseline-service" > logs/baseline-service.log 2>&1 & PIDS+=($!)
# Task 33: the alert-rule service, as its own login, for the Alerts view.
env "${COMMON[@]}" PORT=18285 POSTGRES_USER=fddp_alert_rules POSTGRES_PASSWORD=fddp_alert_rules_local_only \
  "$W/bin/alert-rule-service" > logs/alert-rule-service.log 2>&1 & PIDS+=($!)
for p in 18281 18284 18283 18285; do
  wait_for 60 "service listening on $p" bash -c "[ \"\$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:$p/v1/none)\" != 000 ]"
done
# shellcheck disable=SC2046
env $(gw_auth_env 18290 "$ISS" fddp-api) LOGIN_CLIENT_ID=fddp-dashboard LOGIN_CLIENT_SECRET="$CLIENT_SECRET" PUBLIC_ORIGIN="$ORIGIN" \
    SESSION_KEYS="t24:$SESSION_KEY" SESSION_IDLE_TIMEOUT=20s SESSION_REFRESH_MARGIN=50s \
    RATE_LIMIT_TENANT_RPS=500 RATE_LIMIT_TENANT_BURST=1000 "$W/bin/api-gateway" > logs/auth-service.log 2>&1 & PIDS+=($!)
wait_for 30 "auth service healthy, browser login on" bash -c "curl -sf http://127.0.0.1:18290/healthz && grep -q 'browser login enabled' logs/auth-service.log"
"$W/bin/staticsrv" 127.0.0.1:18287 "$DIST" > logs/staticsrv.log 2>&1 & PIDS+=($!)
wait_for 20 "static server serving the dashboard" curl -sf http://127.0.0.1:18287/
gw_render_envoy "$R" "$PY" "$W/envoy-login.json" 18200 18290 model-registry-service=18281 query-service=18284 baseline-service=18283 alert-rule-service=18285 web-dashboard=18287 \
  || fail "render envoy config"
# Task 39E: the page may also connect to the upload storage (the dev stack's).
UPLOAD_ORIGIN=http://localhost:9000
gw_start_envoy "$ENVOY_NAME" "$W/envoy-login.json" -e UPLOAD_STORAGE_ORIGIN="$UPLOAD_ORIGIN" || fail "envoy --mode validate / start"
ok "envoy config validated by envoy --mode validate ($ENVOY_IMAGE)"
wait_for 60 "gateway serving the dashboard page" bash -c "[ \"\$(curl -s -o /dev/null -w '%{http_code}' $ORIGIN/)\" = 200 ]"

# ---- 4. the suite ----
set +e
(cd "$R/apps/api-gateway" && env LOGIN_E2E_URL="$ORIGIN" LOGIN_E2E_KEYCLOAK="$KC" LOGIN_E2E_REALM="$REALM" \
   LOGIN_E2E_ADMIN_PASSWORD="$KC_ADMIN_PW" LOGIN_E2E_TENANT="$TENANT" \
   LOGIN_E2E_USERS="viewer=alice:$PW_VIEWER,ml_engineer=bob:$PW_ML,logout=dave:$PW_LOGOUT,norole=carol:$PW_NOROLE" \
   LOGIN_E2E_TSDB_DSN="postgres://fddp_dev:fddp_dev_local_only@localhost:5433/fddp_metrics?sslmode=disable" \
   LOGIN_E2E_UPLOAD_ORIGIN="$UPLOAD_ORIGIN" LOGIN_E2E_FRESH=10s LOGIN_E2E_IDLE=20s LOGIN_E2E_AUTH_LOG="$W/logs/auth-service.log" LOGIN_E2E_SECRETS_OUT="$SECRETS" \
   go test -count=1 -p 1 -json -run 'TestLoginE2E' ./... > "$W/login.json")
rc=$?
set -e
cat "$W/login.json" >> "$OUTJSON"
echo "login suite: PASS=$(grep -c '"Action":"pass","Package"[^}]*"Test"' "$W/login.json") FAIL=$(grep -c '"Action":"fail","Package"[^}]*"Test"' "$W/login.json") SKIP=$(grep -c '"Action":"skip","Package"[^}]*"Test"' "$W/login.json")"
grep -h '"Output":"    login_e2e_test.go' "$W/login.json" | sed 's/.*"Output":"//; s/\\n"}$//' | grep -v -F -f "$SECRETS" | head -30 || true
# Task 39D: its screen test ran (it was not skipped or filtered out).
[ "$(grep -c '"Action":"pass","Package"[^}]*"Test":"TestLoginE2E_AccuracyScreenAPI"' "$W/login.json")" = 1 ] || rc=1
[ $rc = 0 ] || fail "browser-login end-to-end suite"
ok "browser-login end-to-end suite passed"

# ---- 5. no secret in any log ----
for p in "${PIDS[@]}"; do kill "$p" 2>/dev/null || true; done; wait 2>/dev/null || true; PIDS=()
stop_envoy_keycloak
n=$(wc -l < "$SECRETS")
[ "$n" -ge 20 ] || fail "the suite recorded only $n secret values; expected session IDs, codes and states"
logs=(logs/auth-service.log logs/model-registry-service.log logs/query-service.log logs/export-worker.log logs/baseline-service.log logs/alert-rule-service.log logs/staticsrv.log logs/envoy.log logs/keycloak.log)
for f in "${logs[@]}"; do [ -s "$f" ] || fail "missing log $f"; done
hits=$( (grep -c -F -f "$SECRETS" "${logs[@]}" || true) | awk -F: '{s+=$2} END {print s+0}')
[ "$hits" = 0 ] || fail "$hits log line(s) contain a secret value from this run"
jwts=$( (grep -c -E 'eyJ[A-Za-z0-9_-]{10,}\.eyJ' "${logs[@]}" || true) | awk -F: '{s+=$2} END {print s+0}')
[ "$jwts" = 0 ] || fail "$jwts log line(s) contain a JWT"
# Task 25: no tenant assertion (v1.<kid>.<base64url JSON>...) in any log either.
asserts=$( (grep -c -E 'v1\.[A-Za-z0-9_-]{1,32}\.eyJ' "${logs[@]}" || true) | awk -F: '{s+=$2} END {print s+0}')
[ "$asserts" = 0 ] || fail "$asserts log line(s) contain a tenant assertion"
grep -q 'tenant assertions on' logs/auth-service.log || fail "the gateway did not sign tenant assertions"
grep -q 'session refreshed' logs/auth-service.log || fail "no session refresh logged"
ok "no secret value ($n checked), no JWT and no tenant assertion in the logs of the auth service, the services, the static server, Envoy and Keycloak"
echo "login e2e: all checks passed"
