#!/usr/bin/env bash
# accounts-e2e.sh <repo-dir> <work-dir> <venv-python> <go-json-out> [<envoy-log-out>]
# Task 34 (accounts and sign-up, ADR-0024): the account life cycle on the real dev stack.
#   1. builds the auth service and the RBAC service;
#   2. starts Keycloak (pinned by digest, the FDDP login theme mounted) with a throw-away admin and sets
#      up the realm with the repository's own tools/local-dev-stack/keycloak/setup_realm.py (sign-up on,
#      e-mail verification off at Keycloak so the gateway's own check is exercised, 60 s access tokens);
#   3. starts the RBAC service (its own login fddp_rbac, the accounts client, the shared secret), the
#      auth service with browser login and the accounts lookup on, and the pinned Envoy (addresses
#      rewritten only);
#   4. runs `go test -run TestAccountsE2E` in apps/api-gateway, APPENDING its JSON to <go-json-out>:
#      sign-up (verify-email screen, then a new workspace as owner), invite, the invited person joins
#      as viewer, role change reaches the session, last-owner rule, another tenant gets 404, removal
#      ends the session, three audit events without the e-mail;
#   5. stops everything and proves that no log holds a secret value of the run or a JWT.
# Every check prints "OK ..." or exits non-zero with the reason. Secrets are never printed.
set -euo pipefail
R="$(cd "${1:?repo}" && pwd)"; W="${2:?work dir}"; PY="${3:?venv python}"; OUTJSON="${4:?go json out}"
ENVOY_LOG_OUT="${5:-}"
H="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=gateway-lib.sh
. "$H/gateway-lib.sh"
KEYCLOAK_IMAGE="quay.io/keycloak/keycloak:26.8.2@sha256:b12c63c23040beff917078db3d32acfefae21383dc96362cd4b47dd7a9e3ec43"
rm -rf "$W" && mkdir -p "$W/logs" "$W/bin" && cd "$W"
ENVOY_NAME=fddp-harness-envoy-accounts
KC_NAME=fddp-harness-keycloak-accounts
ORIGIN=http://127.0.0.1:18300
KC=http://127.0.0.1:18181
REALM=fddp
SECRETS="$W/secrets.txt"
fail() { echo "FAIL: $*"
  # r55: Keycloak's own warnings and errors while it still runs (its log file is written only at the end)
  echo "--- Keycloak WARN/ERROR (tail)"; docker logs "$KC_NAME" 2>&1 | grep -E ' (WARN|ERROR) ' | grep -v -F -f "$SECRETS" 2>/dev/null | tail -n 25 || true
  for f in logs/*.log; do echo "--- $f (tail)"; tail -n 30 "$f" | grep -v -F -f "$SECRETS" 2>/dev/null || tail -n 30 "$f"; done; exit 1; }
ok() { echo "OK $*"; }
PIDS=()
STOPPED=0
stop_containers() {
  [ "$STOPPED" = 1 ] && return 0
  STOPPED=1
  docker stop -t 10 "$ENVOY_NAME" >/dev/null 2>&1 || true
  docker logs "$ENVOY_NAME" > logs/envoy.log 2>&1 || true
  if [ -n "$ENVOY_LOG_OUT" ]; then cp logs/envoy.log "$ENVOY_LOG_OUT" || true; fi
  docker rm -f "$ENVOY_NAME" >/dev/null 2>&1 || true
  docker logs "$KC_NAME" > logs/keycloak.log 2>&1 || true
  docker rm -f "$KC_NAME" >/dev/null 2>&1 || true
}
stop_all() {
  stop_containers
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
(cd "$R/apps/rbac-service" && go build -o "$W/bin/rbac-service" .) || fail "go build rbac-service"
ok "built the auth service and the RBAC service"

# ---- 2. Keycloak and the realm (the repository's own setup script) ----
KC_ADMIN_PW=$(rand 16); DASH_SECRET=$(rand 24); ACC_SECRET=$(rand 24); INTERNAL=$(rand 24)
SESSION_KEY=$(head -c 32 /dev/urandom | base64 | tr -d '\n')
printf '%s\n' "$KC_ADMIN_PW" "$DASH_SECRET" "$ACC_SECRET" "$INTERNAL" "$SESSION_KEY" >> "$SECRETS"
[ -n "${TEST_ASSERTION_KEY:-}" ] && printf '%s\n' "${TEST_ASSERTION_KEY#*:}" >> "$SECRETS"
THEME="$R/tools/local-dev-stack/keycloak/themes/fddp"
[ -f "$THEME/login/theme.properties" ] || fail "the fddp login theme is missing"
chmod -R a+rX "$THEME"
docker rm -f "$KC_NAME" >/dev/null 2>&1 || true
docker run -d --name "$KC_NAME" --network host -v "$THEME:/opt/keycloak/themes/fddp:ro" \
  -e KC_BOOTSTRAP_ADMIN_USERNAME=admin -e KC_BOOTSTRAP_ADMIN_PASSWORD="$KC_ADMIN_PW" \
  "$KEYCLOAK_IMAGE" start-dev --http-port=18181 --http-management-port=19181 >/dev/null || fail "start Keycloak"
wait_for 240 "Keycloak serving discovery ($KEYCLOAK_IMAGE)" curl -sf "$KC/realms/master/.well-known/openid-configuration"
env KC="$KC" KC_ADMIN_PW="$KC_ADMIN_PW" REALM="$REALM" ORIGIN="$ORIGIN" DASHBOARD_SECRET="$DASH_SECRET" ACCOUNTS_SECRET="$ACC_SECRET" \
    VERIFY_EMAIL=false ACCESS_TOKEN_LIFESPAN=60 LOGIN_THEME=fddp \
    "$PY" -I "$R/tools/local-dev-stack/keycloak/setup_realm.py" > logs/setup-realm.log 2>&1 || { cat logs/setup-realm.log; fail "set up the realm"; }
cat logs/setup-realm.log
# a second run changes nothing: it applies the same settings again
env KC="$KC" KC_ADMIN_PW="$KC_ADMIN_PW" REALM="$REALM" ORIGIN="$ORIGIN" DASHBOARD_SECRET="$DASH_SECRET" ACCOUNTS_SECRET="$ACC_SECRET" \
    "$PY" -I "$R/tools/local-dev-stack/keycloak/setup_realm.py" | grep -q "exists; its settings are applied again" || fail "setup_realm.py is not idempotent"
# r54: the client requires PKCE S256, so the page is asked for as the gateway does (state, nonce, challenge);
# run #54 asked without them, got 400 and read an empty page.
CHALLENGE=$(head -c 32 /dev/urandom | openssl dgst -sha256 -binary | base64 | tr '+/' '-_' | tr -d '=')
AUTH_PAGE="$KC/realms/$REALM/protocol/openid-connect/auth?client_id=fddp-dashboard&response_type=code&scope=openid&redirect_uri=$ORIGIN/auth/callback&state=s$(rand 8)&nonce=n$(rand 8)&code_challenge=$CHALLENGE&code_challenge_method=S256"
curl -s -o "$W/signin-page.html" -w '%{http_code}' "$AUTH_PAGE" > "$W/signin-page.status" || true
if ! grep -q "css/fddp.css" "$W/signin-page.html"; then
  echo "sign-in page: HTTP $(cat "$W/signin-page.status"); title: $(grep -o '<title>[^<]*' "$W/signin-page.html" | head -1); stylesheets:"
  grep -o 'href="[^"]*\.css[^"]*"' "$W/signin-page.html" | head -10 || true
  docker logs "$KC_NAME" 2>&1 | grep -iE 'theme|fddp|error' | grep -v -F -f "$SECRETS" | tail -20 || true
  fail "Keycloak's sign-in page does not use the fddp theme"
fi
ok "realm set up by setup_realm.py (idempotent); the sign-in page uses the fddp theme"

# r55 (run #55: the RBAC service's Keycloak call failed, which one was not visible): the accounts client's
# own login does what the RBAC service does at sign-in, on a throw-away user made by the admin: client-
# credentials token, read the user, save it with tenant_id and role, read back, sign out. Prints each step's
# HTTP status and Keycloak's error code; never a token, secret or the user's address.
env KC="$KC" REALM="$REALM" KC_ADMIN_PW="$KC_ADMIN_PW" ACC_SECRET="$ACC_SECRET" PROBE_EMAIL="probe-$(rand 5)@example.test" \
    "$PY" -I - > logs/accounts-probe.log 2>&1 <<'PYEOF' || { cat logs/accounts-probe.log; fail "the accounts client cannot do what the RBAC service needs (see the probe above)"; }
import base64, json, os, re, urllib.error, urllib.parse, urllib.request
kc, realm = os.environ["KC"], os.environ["REALM"]
steps, bad = [], False

def req(name, method, path, token=None, body=None, form=None, basic=None):
    global bad
    data, h = None, {}
    if form is not None:
        data, h["Content-Type"] = urllib.parse.urlencode(form).encode(), "application/x-www-form-urlencoded"
    elif body is not None:
        data, h["Content-Type"] = json.dumps(body).encode(), "application/json"
    if token:
        h["Authorization"] = "Bearer " + token
    if basic:
        h["Authorization"] = "Basic " + base64.b64encode(basic.encode()).decode()
    r = urllib.request.Request(kc + path, data=data, headers=h, method=method)
    try:
        with urllib.request.urlopen(r, timeout=30) as resp:
            raw = resp.read()
            steps.append(f"{name} {resp.status}")
            return resp.status, (json.loads(raw) if raw else None), resp.headers
    except urllib.error.HTTPError as e:
        code = ""
        try:
            j = json.loads(e.read() or b"{}")
            code = re.sub(r"[^A-Za-z0-9._: -]", "", str(j.get("error") or j.get("errorMessage") or ""))[:80]
        except ValueError:
            pass
        steps.append(f"{name} {e.code}" + (f" ({code})" if code else ""))
        bad = True
        return e.code, None, e.headers

_, t, _ = req("admin token", "POST", "/realms/master/protocol/openid-connect/token",
              form={"grant_type": "password", "client_id": "admin-cli", "username": "admin", "password": os.environ["KC_ADMIN_PW"]})
admin = t["access_token"]
email = os.environ["PROBE_EMAIL"]
st, _, hd = req("admin creates probe user", "POST", f"/admin/realms/{realm}/users", token=admin, body={
    "username": email, "email": email, "emailVerified": True, "enabled": True, "firstName": "Probe", "lastName": "Tester"})
uid = (hd.get("Location") or "").rstrip("/").rsplit("/", 1)[-1] if st == 201 else ""
try:
    st, t, _ = req("accounts token (client credentials)", "POST", f"/realms/{realm}/protocol/openid-connect/token",
                   form={"grant_type": "client_credentials"}, basic="fddp-accounts:" + os.environ["ACC_SECRET"])
    svc = (t or {}).get("access_token", "")
    if svc and uid:
        payload = json.loads(base64.urlsafe_b64decode(svc.split(".")[1] + "=="))
        has_scope = "kc-admin-api" in str(payload.get("scope", "")).split()
        bad = bad or not has_scope  # r56: Keycloak 26.8.2 refuses Admin API tokens without it (run #56)
        steps.append("token claims: scope kc-admin-api " + ("present" if has_scope else "ABSENT") +
                     ", sub " + ("present" if payload.get("sub") else "ABSENT") +
                     ", realm-management roles " + ",".join(sorted(payload.get("resource_access", {}).get("realm-management", {}).get("roles", []))))
        st, rep, _ = req("accounts reads the user", "GET", f"/admin/realms/{realm}/users/{uid}", token=svc)
        if rep is not None:
            rep.setdefault("attributes", {})
            rep["attributes"].update({"tenant_id": ["00000000-0000-4000-8000-000000000034"], "role": ["viewer"]})
            req("accounts saves the user with tenant_id and role", "PUT", f"/admin/realms/{realm}/users/{uid}", token=svc, body=rep)
            _, back, _ = req("admin reads it back", "GET", f"/admin/realms/{realm}/users/{uid}", token=admin)
            got = (back or {}).get("attributes") or {}
            kept = got.get("tenant_id") == ["00000000-0000-4000-8000-000000000034"] and got.get("role") == ["viewer"]
            steps.append("attributes kept: " + ("yes" if kept else "NO"))
            bad = bad or not kept
        req("accounts signs the user out", "POST", f"/admin/realms/{realm}/users/{uid}/logout", token=svc)
finally:
    if uid:
        req("admin deletes probe user", "DELETE", f"/admin/realms/{realm}/users/{uid}", token=admin)
print("accounts probe: " + "; ".join(steps))
raise SystemExit(1 if bad else 0)
PYEOF
cat logs/accounts-probe.log
ok "the accounts client reads and saves a user's tenant_id and role and signs them out"

# ---- 3. RBAC service, auth service, Envoy ----
ISS="$KC/realms/$REALM"
# shellcheck disable=SC2046
env PORT=18386 POSTGRES_HOST=localhost POSTGRES_PORT=5432 POSTGRES_DB=fddp POSTGRES_USER=fddp_rbac POSTGRES_PASSWORD=fddp_rbac_local_only \
    OIDC_ISSUER_URL="$ISS" OIDC_CLIENT_ID=fddp-api KEYCLOAK_URL="$KC" KEYCLOAK_REALM="$REALM" KEYCLOAK_CLIENT_ID=fddp-accounts \
    KEYCLOAK_CLIENT_SECRET="$ACC_SECRET" INTERNAL_TOKEN="$INTERNAL" "$W/bin/rbac-service" > logs/rbac-service.log 2>&1 & PIDS+=($!)
wait_for 60 "RBAC service listening on 18386" bash -c "[ \"\$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:18386/v1/none)\" != 000 ]"
[ "$(gw_status http://127.0.0.1:18386/internal/v1/sign-in -X POST -d '{}')" = 401 ] || fail "the internal sign-in accepts a call without the shared secret"
ok "the RBAC service refuses the internal sign-in without the shared secret"
# shellcheck disable=SC2046
env $(gw_auth_env 18390 "$ISS" fddp-api) LOGIN_CLIENT_ID=fddp-dashboard LOGIN_CLIENT_SECRET="$DASH_SECRET" PUBLIC_ORIGIN="$ORIGIN" \
    SESSION_KEYS="t34:$SESSION_KEY" SESSION_REFRESH_MARGIN=50s ACCOUNTS_URL=http://127.0.0.1:18386 ACCOUNTS_TOKEN="$INTERNAL" \
    RATE_LIMIT_TENANT_RPS=500 RATE_LIMIT_TENANT_BURST=1000 "$W/bin/api-gateway" > logs/auth-service.log 2>&1 & PIDS+=($!)
wait_for 30 "auth service healthy, accounts lookup on" bash -c "curl -sf http://127.0.0.1:18390/healthz && grep -q 'accounts sign-in lookup on' logs/auth-service.log"
gw_render_envoy "$R" "$PY" "$W/envoy-accounts.json" 18300 18390 rbac-service=18386 || fail "render envoy config"
gw_start_envoy "$ENVOY_NAME" "$W/envoy-accounts.json" || fail "envoy --mode validate / start"
ok "envoy config validated by envoy --mode validate ($ENVOY_IMAGE)"
wait_for 60 "gateway answering /auth/login" bash -c "[ \"\$(curl -s -o /dev/null -w '%{http_code}' $ORIGIN/auth/login)\" = 302 ]"
# /internal is never public: through Envoy it is not the RBAC service's endpoint
[ "$(gw_status "$ORIGIN/internal/v1/sign-in" -X POST -H "Authorization: Bearer $INTERNAL" -d '{}')" != 200 ] || fail "/internal is reachable through Envoy"
ok "/internal is not reachable through Envoy"

# ---- 4. the suite ----
set +e
(cd "$R/apps/api-gateway" && env ACCOUNTS_E2E_URL="$ORIGIN" ACCOUNTS_E2E_KEYCLOAK="$KC" ACCOUNTS_E2E_REALM="$REALM" \
   ACCOUNTS_E2E_ADMIN_PASSWORD="$KC_ADMIN_PW" ACCOUNTS_E2E_ROLE_WAIT=45s ACCOUNTS_E2E_SECRETS_OUT="$SECRETS" \
   go test -count=1 -p 1 -json -run 'TestAccountsE2E' ./... > "$W/accounts.json")
rc=$?
set -e
cat "$W/accounts.json" >> "$OUTJSON"
echo "accounts suite: PASS=$(grep -c '"Action":"pass","Package"[^}]*"Test"' "$W/accounts.json") FAIL=$(grep -c '"Action":"fail","Package"[^}]*"Test"' "$W/accounts.json") SKIP=$(grep -c '"Action":"skip","Package"[^}]*"Test"' "$W/accounts.json")"
grep -h '"Output":"    accounts_e2e_test.go' "$W/accounts.json" | sed 's/.*"Output":"//; s/\\n"}$//' | grep -v -F -f "$SECRETS" | head -30 || true
[ "$(grep -c '"Action":"pass","Package"[^}]*"Test":"TestAccountsE2E_SignUpInviteRoleRemove"' "$W/accounts.json")" = 1 ] || rc=1
[ $rc = 0 ] || fail "accounts end-to-end suite"
ok "accounts end-to-end suite passed"
grep -q 'sign-in: new workspace' logs/auth-service.log || fail "no new workspace logged by the gateway"
grep -q 'token refreshed for the membership' logs/auth-service.log || fail "no membership refresh logged"
grep -q 'e-mail not verified' logs/auth-service.log || fail "the unverified sign-up was not refused"

# ---- 5. no secret in any log ----
for p in "${PIDS[@]}"; do kill "$p" 2>/dev/null || true; done; wait 2>/dev/null || true; PIDS=()
stop_containers
n=$(wc -l < "$SECRETS")
[ "$n" -ge 15 ] || fail "the suite recorded only $n secret values; expected passwords, session IDs, codes and states"
logs=(logs/auth-service.log logs/rbac-service.log logs/envoy.log logs/keycloak.log logs/setup-realm.log)
for f in logs/auth-service.log logs/rbac-service.log logs/envoy.log logs/keycloak.log; do [ -s "$f" ] || fail "missing log $f"; done
hits=$( (grep -c -F -f "$SECRETS" "${logs[@]}" || true) | awk -F: '{s+=$2} END {print s+0}')
[ "$hits" = 0 ] || fail "$hits log line(s) contain a secret value from this run"
jwts=$( (grep -c -E 'eyJ[A-Za-z0-9_-]{10,}\.eyJ' "${logs[@]}" || true) | awk -F: '{s+=$2} END {print s+0}')
[ "$jwts" = 0 ] || fail "$jwts log line(s) contain a JWT"
emails=$( (grep -c -E '[a-z]+-[0-9a-f]{10}@example\.test' logs/auth-service.log logs/rbac-service.log || true) | awk -F: '{s+=$2} END {print s+0}')
[ "$emails" = 0 ] || fail "$emails line(s) of the gateway or RBAC service log contain an e-mail address"
ok "no secret value ($n checked), no JWT and no e-mail address in the logs"
echo "accounts e2e: all checks passed"
