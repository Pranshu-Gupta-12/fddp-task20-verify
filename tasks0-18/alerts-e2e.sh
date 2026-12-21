#!/usr/bin/env bash
# alerts-e2e.sh <repo-dir> <work-dir> <venv-python> [<envoy-log-out>]
# Task 33 (ADR-0023, migration 0033) end-to-end proof on the real dev stack (Kafka, PostgreSQL,
# Redis): the whole loop drift → alert → notification → a person acts on it, through the gateway.
#   1. tenant T with one verified webhook channel and an accuracy rule (suppression 1 day); tenant U;
#   2. the real alert engine (fddp_alert_engine), notification router and relay, and dispatch worker
#      (each as its own login), a local TLS webhook receiver, and the real alert-rule service
#      (fddp_alert_rules) behind the real gateway (auth service + pinned Envoy, a throw-away OIDC issuer);
#   3. day 1 breaches: one alert, one notification delivered;
#   4. through the gateway: T lists it with its context; U neither sees nor changes it (404); a T viewer
#      may not acknowledge (403); a T ML engineer acknowledges it;
#   5. day 3 breaches (after the alert's suppression ends): evidence only on the acknowledged alert,
#      no reminder, no new notification;
#   6. the ML engineer resolves it; both changes are audited with the user as actor;
#   7. day 5 breaches: a new alert and a second notification;
#   8. no secret or password in any log; no privilege error.
set -euo pipefail
R="$(cd "${1:?repo}" && pwd)"; W="${2:?work dir}"; PY="${3:?venv python}"; ENVOY_LOG_OUT="${4:-}"
H="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=gateway-lib.sh
. "$H/gateway-lib.sh"
ENVOY_NAME=fddp-harness-envoy-alerts
RECEIVER_PORT=18781; RULES_PORT=18385; AUTH_PORT=18390; GW_PORT=18300; ISS_ADDR=127.0.0.1:18392
CLIENT=fddp-alerts-e2e
rm -rf "$W" && mkdir -p "$W/logs" && cd "$W"
q() { PGPASSWORD=fddp_dev_local_only psql -X -q -v ON_ERROR_STOP=1 -tA -h localhost -p 5432 -U fddp_dev -d fddp -c "$1"; }
fail() { echo "FAIL: $*"; for f in logs/*.log; do echo "--- $f (tail)"; tail -n 30 "$f"; done; exit 1; }
ok() { echo "OK $*"; }
PIDS=()
stop_all() {
  docker stop -t 10 "$ENVOY_NAME" >/dev/null 2>&1 || true
  docker logs "$ENVOY_NAME" > logs/envoy.log 2>&1 || true
  if [ -n "$ENVOY_LOG_OUT" ]; then cp logs/envoy.log "$ENVOY_LOG_OUT" || true; fi
  docker rm -f "$ENVOY_NAME" >/dev/null 2>&1 || true
  for p in "${PIDS[@]:-}"; do [ -n "$p" ] && kill "$p" 2>/dev/null || true; done; wait 2>/dev/null || true
}
trap stop_all EXIT
wait_for() {  # wait_for <seconds> <description> <command...>
  local deadline=$((SECONDS + $1)) what="$2"; shift 2
  until "$@" >/dev/null 2>&1; do [ $SECONDS -ge $deadline ] && fail "timed out waiting for: $what"; sleep 2; done
  ok "$what"
}

# ---- 0. binaries, keyring, TLS receiver ----
for m in workers/alert-engine apps/notification-service workers/notification-dispatch-worker apps/alert-rule-service; do
  (cd "$R/$m" && go build -o "$W/$(basename "$m")" .) || fail "go build $m"
done
gw_build "$R" "$W/gw" || fail "build auth service / oidc stub"
ok "built alert-engine, notification-service, notification-dispatch-worker, alert-rule-service, the auth service"
KEY_B64=$(head -c 32 /dev/urandom | base64 | tr -d '\n')
( umask 077; printf '%s\n' "$KEY_B64" > "$W/.keyring" )  # the key, the signing secret and tokens: sanitizer values
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 1 -subj /CN=127.0.0.1 \
  -addext subjectAltName=IP:127.0.0.1 -keyout receiver.key -out receiver.pem >/dev/null 2>&1 || fail "receiver certificate"
cat > receiver.py <<'EOF'
import http.server, json, ssl, sys
port, cert, key, out = int(sys.argv[1]), sys.argv[2], sys.argv[3], sys.argv[4]
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", "0")))
        rec = {"path": self.path, "signed": bool(self.headers.get("X-FDDP-Signature")), "body": json.loads(body or b"{}")}
        with open(out, "a") as f:
            f.write(json.dumps(rec) + "\n")
        self.send_response(200); self.end_headers()
    def log_message(self, *a):
        pass
srv = http.server.ThreadingHTTPServer(("127.0.0.1", port), H)
ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER); ctx.load_cert_chain(cert, key)
srv.socket = ctx.wrap_socket(srv.socket, server_side=True)
srv.serve_forever()
EOF
: > requests.jsonl
"$PY" -I receiver.py $RECEIVER_PORT receiver.pem receiver.key "$W/requests.jsonl" > logs/receiver.log 2>&1 & PIDS+=($!)
cat > seal.go <<'EOF'
package main

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"encoding/base64"
	"encoding/hex"
	"fmt"
	"os"
	"strings"
)

func main() {
	key, _ := base64.StdEncoding.DecodeString(os.Args[1])
	block, err := aes.NewCipher(key)
	if err != nil {
		panic(err)
	}
	gcm, _ := cipher.NewGCM(block)
	nonce := make([]byte, gcm.NonceSize())
	_, _ = rand.Read(nonce)
	aad := "fddp/notification-channel-secret/v1|" + strings.ToLower(os.Args[2]) + "|" + strings.ToLower(os.Args[3])
	out := append([]byte{0x01}, nonce...)
	fmt.Print(hex.EncodeToString(gcm.Seal(out, nonce, []byte(os.Args[4]), []byte(aad))))
}
EOF
ok "keyring, TLS receiver on 127.0.0.1:$RECEIVER_PORT"

# ---- 1. tenants, channel, rule ----
T=$(q "SELECT gen_random_uuid()"); U=$(q "SELECT gen_random_uuid()")
MT=$(q "SELECT gen_random_uuid()"); VT=$(q "SELECT gen_random_uuid()"); CT=$(q "SELECT gen_random_uuid()")
SPEC='{"targets":[{"label":"is_fraud","task":"binary","score":"fraud_score","positive":true,"threshold":0.5}]}'
q "INSERT INTO tenants (id,name,tier,region) VALUES ('$T','a33-t','free','eu'),('$U','a33-u','free','eu');
   INSERT INTO models (id,tenant_id,name) VALUES ('$MT','$T','a33');
   INSERT INTO model_versions (id,model_id,tenant_id,version_label,feature_schema,prediction_schema,status,performance_spec)
     VALUES ('$VT','$MT','$T','v1','{\"x\":\"number\"}','{\"is_fraud\":\"boolean\",\"fraud_score\":\"number\"}','active','$SPEC')" >/dev/null
SECRET="whsec-$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')"
printf '%s\n' "$SECRET" >> "$W/.keyring"
CIPHER=$(go run seal.go "$KEY_B64" "$T" "$CT" "$SECRET") || fail "seal the channel secret"
q "INSERT INTO notification_channels (id, tenant_id, type, config, verified, verified_at, secret_ciphertext, secret_key_id)
     VALUES ('$CT', '$T', 'webhook', '{\"url\":\"https://127.0.0.1:$RECEIVER_PORT/t\"}', true, now(), '\\x$CIPHER'::bytea, 'k1')" >/dev/null
RT=$(q "INSERT INTO alert_rules (model_version_id, tenant_id, feature_name, metric_type, threshold, comparison, suppression_window, enabled)
        VALUES ('$VT', '$T', 'is_fraud', 'accuracy', 0.8, 'lt', '1d', true) RETURNING id")
D1=$(date -u -d '5 days ago' +%F); D2=$(date -u -d '3 days ago' +%F); D3=$(date -u -d yesterday +%F)
ok "tenants T=$T U=$U; T has one webhook channel and an accuracy rule (suppression 1 day)"

# ---- 2. the real binaries, each as its own login; the gateway ----
env POSTGRES_USER=fddp_alert_engine POSTGRES_PASSWORD=fddp_alert_engine_local_only POSTGRES_HOST=localhost POSTGRES_DB=fddp \
    ALERT_RELAY_POSTGRES_USER=fddp_alert_relay ALERT_RELAY_POSTGRES_PASSWORD=fddp_alert_relay_local_only \
    KAFKA_BOOTSTRAP_SERVERS=localhost:9092 ALERT_ENGINE_CONCEPT_POLL_INTERVAL=2s ALERT_RELAY_POLL_INTERVAL=500ms \
  "$W/alert-engine" > logs/alert-engine.log 2>&1 & PIDS+=($!)
env POSTGRES_HOST=localhost POSTGRES_DB=fddp POSTGRES_USER=fddp_notification POSTGRES_PASSWORD=fddp_notification_local_only \
    NOTIFICATION_ROUTER_POSTGRES_USER=fddp_notification_router NOTIFICATION_ROUTER_POSTGRES_PASSWORD=fddp_notification_router_local_only \
    NOTIFICATION_RELAY_POSTGRES_PASSWORD=fddp_notification_relay_local_only \
    NOTIFICATION_API_ENABLED=false NOTIFICATION_ROUTER_ENABLED=true NOTIFICATION_RELAY_ENABLED=true \
    KAFKA_BOOTSTRAP_SERVERS=localhost:9092 \
  "$W/notification-service" > logs/notification-service.log 2>&1 & PIDS+=($!)
env FDDP_ENVIRONMENT=test NOTIFICATION_EGRESS_TEST_OVERRIDE=true SSL_CERT_FILE="$W/receiver.pem" \
    POSTGRES_HOST=localhost POSTGRES_DB=fddp POSTGRES_USER=fddp_dispatch POSTGRES_PASSWORD=fddp_dispatch_local_only \
    KAFKA_BOOTSTRAP_SERVERS=localhost:9092 NOTIFICATION_SECRET_KEYS="k1:$KEY_B64" NOTIFICATION_SECRET_ACTIVE_KEY_ID=k1 \
    SMTP_HOST=127.0.0.1 SMTP_PORT=2525 SMTP_FROM=alerts@fddp.example SMTP_MESSAGE_ID_DOMAIN=fddp.example SMTP_REQUIRE_STARTTLS=false \
  "$W/notification-dispatch-worker" > logs/dispatch-worker.log 2>&1 & PIDS+=($!)
"$W/gw/oidcstub" "$ISS_ADDR" > logs/oidcstub.log 2>&1 & PIDS+=($!)
ISS="http://$ISS_ADDR"
wait_for 20 "OIDC stub serving discovery" curl -sf "$ISS/.well-known/openid-configuration"
env PORT=$RULES_PORT POSTGRES_HOST=localhost POSTGRES_PORT=5432 POSTGRES_DB=fddp \
    POSTGRES_USER=fddp_alert_rules POSTGRES_PASSWORD=fddp_alert_rules_local_only \
    OIDC_ISSUER_URL="$ISS" OIDC_CLIENT_ID=$CLIENT \
  "$W/alert-rule-service" > logs/alert-rule-service.log 2>&1 & PIDS+=($!)
wait_for 60 "alert-rule service listening" bash -c "[ \"\$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:$RULES_PORT/v1/none)\" != 000 ]"
# shellcheck disable=SC2046
env $(gw_auth_env $AUTH_PORT "$ISS" $CLIENT) RATE_LIMIT_TENANT_RPS=500 RATE_LIMIT_TENANT_BURST=1000 \
  "$W/gw/api-gateway" > logs/auth-service.log 2>&1 & PIDS+=($!)
wait_for 30 "gateway auth service healthy" curl -sf http://127.0.0.1:$AUTH_PORT/healthz
gw_render_envoy "$R" "$PY" "$W/envoy-alerts.json" $GW_PORT $AUTH_PORT alert-rule-service=$RULES_PORT || fail "render envoy config"
gw_start_envoy "$ENVOY_NAME" "$W/envoy-alerts.json" || fail "envoy --mode validate / start"
GW="http://127.0.0.1:$GW_PORT"
wait_for 60 "gateway answering (401 without a credential)" bash -c "[ \"\$(curl -s -o /dev/null -w '%{http_code}' $GW/v1/alerts)\" = 401 ]"
mint() {  # mint <tenant> <role> <subject>: a bearer token from the throw-away issuer
  local tok
  tok=$(curl -sf -X POST "$ISS/mint" -d "{\"sub\":\"$3\",\"aud\":\"$CLIENT\",\"tenant_id\":\"$1\",\"role\":\"$2\"}") || return 1
  printf '%s\n' "$tok" >> "$W/.keyring"
  printf '%s' "$tok"
}
TOK_ML=$(mint "$T" ml_engineer a33-engineer) && TOK_VIEW=$(mint "$T" viewer a33-viewer) && TOK_U=$(mint "$U" owner a33-other) \
  || fail "mint tokens"
api() {  # api <method> <path> <token> [<json body>]: prints "<status> <body>"
  local out
  if [ -n "${4:-}" ]; then
    out=$(curl -s --max-time 15 -o "$W/resp.json" -w '%{http_code}' -X "$1" -H "Authorization: Bearer $3" -H 'Content-Type: application/json' -d "$4" "$GW$2")
  else
    out=$(curl -s --max-time 15 -o "$W/resp.json" -w '%{http_code}' -X "$1" -H "Authorization: Bearer $3" "$GW$2")
  fi
  printf '%s %s' "$out" "$(cat "$W/resp.json")"
}
ok "alert engine, router, relay, dispatch worker, alert-rule service and the gateway running"

# ---- 3. day 1 breaches: one alert, one notification ----
q "SELECT concept_enqueue('$T', '$VT', 'is_fraud', '$D1', '{\"accuracy\": 0.5, \"label_count\": 40}')" >/dev/null
drained() { [ "$(q "SELECT count(*) FROM concept_evaluation_queue WHERE tenant_id = '$T' AND processed_at IS NULL")" = 0 ]; }
wait_for 120 "the alert engine evaluated day $D1" drained
A1=$(q "SELECT id FROM alerts WHERE alert_rule_id = '$RT'")
[ -n "$A1" ] && [ "$(q "SELECT status FROM alerts WHERE id = '$A1'")" = new ] || fail "no new alert after day 1 ('$A1')"
delivered() { [ "$(q "SELECT count(*) FROM notification_dispatches WHERE tenant_id = '$T' AND status = 'delivered'")" = "$1" ]; }
wait_for 180 "the day-1 alert's notification delivered" delivered 1
ok "day 1: alert $A1 raised and notified"

# ---- 4. list and acknowledge through the gateway ----
read -r code body <<< "$(api GET "/v1/alerts?status=new&limit=100" "$TOK_ML")"
[ "$code" = 200 ] || fail "list as T: $code $body"
"$PY" -I - "$body" "$A1" "$RT" "$MT" "$VT" <<'EOF' || fail "alert context"
import json, sys
body, a1, rule, model, version = sys.argv[1:]
alerts = json.loads(body)["alerts"]
mine = [a for a in alerts if a["id"] == a1]
assert len(mine) == 1, f"alert {a1} not listed"
a = mine[0]
assert (a["alert_rule_id"], a["model_id"], a["model_version_id"]) == (rule, model, version), a
assert (a["feature_name"], a["metric_type"], a["status"], a["breach_count"]) == ("is_fraud", "accuracy", "new", 1), a
assert a["last_observed_value"] == 0.5 and a["threshold_at_trigger"] == 0.8 and a["comparison_at_trigger"] == "lt", a
print("listed with its rule's context and evidence")
EOF
read -r code body <<< "$(api GET "/v1/alerts?limit=100" "$TOK_U")"
[ "$code" = 200 ] && ! grep -q "$A1" <<< "$body" || fail "tenant U's list: $code, contains T's alert"
read -r code body <<< "$(api PATCH "/v1/alerts/$A1" "$TOK_U" '{"status":"resolved"}')"
[ "$code" = 404 ] || fail "tenant U changing T's alert: $code $body"
read -r code body <<< "$(api PATCH "/v1/alerts/$A1" "$TOK_VIEW" '{"status":"acknowledged"}')"
[ "$code" = 403 ] || fail "a viewer acknowledging: $code $body"
read -r code body <<< "$(api PATCH "/v1/alerts/$A1" "$TOK_ML" '{"status":"acknowledged"}')"
[ "$code" = 200 ] && grep -q '"status":"acknowledged"' <<< "$body" || fail "acknowledge: $code $body"
ok "through the gateway: T lists it with its context; U neither sees nor changes it (404); a viewer may not (403); acknowledged"

# ---- 5. day 3 breaches after the suppression: evidence only, no reminder, no notification ----
q "SELECT concept_enqueue('$T', '$VT', 'is_fraud', '$D2', '{\"accuracy\": 0.45, \"label_count\": 40}')" >/dev/null
wait_for 120 "the alert engine evaluated day $D2" drained
[ "$(q "SELECT status||'|'||breach_count FROM alerts WHERE id = '$A1'")" = "acknowledged|2" ] \
  || fail "the acknowledged alert after day 3: $(q "SELECT status||'|'||breach_count FROM alerts WHERE id = '$A1'")"
[ "$(q "SELECT count(*) FROM alerts WHERE alert_rule_id = '$RT'")" = 1 ] || fail "a second alert was opened while acknowledged"
[ "$(q "SELECT count(*) FROM alert_event_outbox WHERE alert_id = '$A1'")" = 1 ] || fail "a reminder was queued for the acknowledged alert"
[ "$(q "SELECT count(*) FROM audit_outbox WHERE resource_id = '$A1' AND action = 'alert.reminder_issued'")" = 0 ] || fail "a reminder was audited"
sleep 10
delivered 1 || fail "a second notification was delivered for the acknowledged alert"
ok "day 3 (after the suppression): evidence only on the acknowledged alert (2 breaches); no reminder, no notification"

# ---- 6. resolve; both changes audited with the user as actor ----
read -r code body <<< "$(api PATCH "/v1/alerts/$A1" "$TOK_ML" '{"status":"resolved"}')"
[ "$code" = 200 ] && grep -q '"status":"resolved"' <<< "$body" || fail "resolve: $code $body"
read -r code body <<< "$(api PATCH "/v1/alerts/$A1" "$TOK_ML" '{"status":"acknowledged"}')"
[ "$code" = 409 ] || fail "acknowledge after resolve: $code $body"
[ "$(q "SELECT string_agg(action||':'||actor_type, ',' ORDER BY seq) FROM audit_outbox WHERE resource_id = '$A1' AND action IN ('alert.acknowledged','alert.resolved')")" \
  = "alert.acknowledged:oidc,alert.resolved:oidc" ] \
  || fail "audit: $(q "SELECT string_agg(action||':'||actor_type||':'||actor_subject, ',' ORDER BY seq) FROM audit_outbox WHERE resource_id = '$A1'")"
ok "resolved (then 409); alert.acknowledged and alert.resolved audited with the user as actor"

# ---- 7. day 5 breaches: a new alert and a second notification ----
q "SELECT concept_enqueue('$T', '$VT', 'is_fraud', '$D3', '{\"accuracy\": 0.4, \"label_count\": 40}')" >/dev/null
wait_for 120 "the alert engine evaluated day $D3" drained
A2=$(q "SELECT id FROM alerts WHERE alert_rule_id = '$RT' AND status = 'new'")
[ -n "$A2" ] && [ "$A2" != "$A1" ] || fail "no new alert after the resolve ('$A2')"
wait_for 180 "the new alert's notification delivered" delivered 2
"$PY" -I - "$W/requests.jsonl" "$A1" "$A2" <<'EOF' || fail "webhook requests"
import json, sys
reqs = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
ids = [r["body"].get("alert_id") for r in reqs]
assert ids == [sys.argv[2], sys.argv[3]], f"webhook requests for alerts {ids}"
assert all(r["signed"] and r["path"] == "/t" for r in reqs), "unsigned or to another path"
print("receiver: exactly two signed requests, the first alert and then the new one")
EOF
ok "day 5: new alert $A2 raised and notified; the webhook got exactly two requests in all"

# ---- 8. logs ----
for l in logs/*.log; do
  if grep -F -q -f "$W/.keyring" "$l" || grep -E -q 'fddp_[a-z_]*_local_only' "$l"; then fail "a secret, token or password in $l"; fi
done
if grep -E -q 'insufficient_privilege|SQLSTATE 42501' logs/*.log; then fail "a privilege error in the logs"; fi
ok "no secret, token or password in the logs; no privilege error"
echo "alerts e2e: all checks passed"
