#!/usr/bin/env bash
# alerts-e2e.sh <repo-dir> <work-dir> <venv-python> [<envoy-log-out>]
# Task 39A (ADR-0029, migration 0039) end-to-end proof on the real dev stack (Kafka, PostgreSQL,
# Redis): an alert that is a warning becomes critical, once, with one notification.
#   1. tenant T with one verified webhook channel; the real alert engine, notification router and relay,
#      dispatch worker (each as its own login), a local TLS webhook receiver, and the real alert-rule
#      service behind the real gateway;
#   2. through the gateway: a rule with critical_threshold, a rule with critical_after 2 and a rule with
#      neither; settings that do not fit are refused (400);
#   3. day 1 breaches all three: three warnings, three notifications; day 1 evaluated again (late labels)
#      changes no severity and notifies nobody; one alert is acknowledged;
#   4. day 2: the first alert passes its critical value, the acknowledged one has its second day in a row:
#      both become critical and escalated inside their suppression; the engine is killed (SIGKILL) right
#      after, and its crash windows are replayed (the day not marked done, the events not marked sent):
#      still exactly one notification each;
#   5. day 3 is worse still: evidence only; the rule without settings is still a warning;
#   6. through the gateway: two critical escalated alerts; audit: one alert.escalated each;
#   7. no secret or password in any log; no privilege error.
set -euo pipefail
R="$(cd "${1:?repo}" && pwd)"; W="${2:?work dir}"; PY="${3:?venv python}"; ENVOY_LOG_OUT="${4:-}"
H="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=gateway-lib.sh
. "$H/gateway-lib.sh"
ENVOY_NAME=fddp-harness-envoy-escalation
RECEIVER_PORT=18781; RULES_PORT=18385; AUTH_PORT=18390; GW_PORT=18300; ISS_ADDR=127.0.0.1:18392
CLIENT=fddp-escalation-e2e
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

# ---- 1. tenant, channel ----
T=$(q "SELECT gen_random_uuid()")
MT=$(q "SELECT gen_random_uuid()"); VT=$(q "SELECT gen_random_uuid()"); CT=$(q "SELECT gen_random_uuid()")
SPEC='{"targets":[{"label":"is_fraud","task":"binary","score":"fraud_score","positive":true,"threshold":0.5}]}'
q "INSERT INTO tenants (id,name,tier,region) VALUES ('$T','a39-t','free','eu');
   INSERT INTO models (id,tenant_id,name) VALUES ('$MT','$T','a39');
   INSERT INTO model_versions (id,model_id,tenant_id,version_label,feature_schema,prediction_schema,status,performance_spec)
     VALUES ('$VT','$MT','$T','v1','{\"x\":\"number\"}','{\"is_fraud\":\"boolean\",\"fraud_score\":\"number\"}','active','$SPEC')" >/dev/null
SECRET="whsec-$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')"
printf '%s\n' "$SECRET" >> "$W/.keyring"
CIPHER=$(go run seal.go "$KEY_B64" "$T" "$CT" "$SECRET") || fail "seal the channel secret"
q "INSERT INTO notification_channels (id, tenant_id, type, config, verified, verified_at, secret_ciphertext, secret_key_id)
     VALUES ('$CT', '$T', 'webhook', '{\"url\":\"https://127.0.0.1:$RECEIVER_PORT/t\"}', true, now(), '\\x$CIPHER'::bytea, 'k1')" >/dev/null
D1=$(date -u -d '4 days ago' +%F); D2=$(date -u -d '3 days ago' +%F); D3=$(date -u -d '2 days ago' +%F)
ok "tenant T=$T with one webhook channel"

# ---- 2. the real binaries, each as its own login; the gateway ----
# In an array: bash's "Killed" notice prints the command as written, so no password may stand in it (R-77).
ENGINE_ENV=(POSTGRES_USER=fddp_alert_engine POSTGRES_PASSWORD=fddp_alert_engine_local_only POSTGRES_HOST=localhost POSTGRES_DB=fddp
    ALERT_RELAY_POSTGRES_USER=fddp_alert_relay ALERT_RELAY_POSTGRES_PASSWORD=fddp_alert_relay_local_only
    KAFKA_BOOTSTRAP_SERVERS=localhost:9092 ALERT_ENGINE_CONCEPT_POLL_INTERVAL=2s ALERT_RELAY_POLL_INTERVAL=500ms)
start_engine() {
  env "${ENGINE_ENV[@]}" "$W/alert-engine" >> logs/alert-engine.log 2>&1 &
  ENGINE_PID=$!; PIDS+=("$ENGINE_PID")
}
start_engine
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
TOK_ML=$(mint "$T" ml_engineer a39-engineer) || fail "mint a token"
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

# ---- 3. three rules through the gateway ----
RULES="/v1/models/$MT/versions/$VT/alert-rules"
rule() {  # rule <json fields>: creates a rule and prints its id
  local code body
  read -r code body <<< "$(api POST "$RULES" "$TOK_ML" "{\"feature_name\":\"is_fraud\",$1}")"
  [ "$code" = 201 ] || { echo "create rule: $code $body" >&2; return 1; }
  "$PY" -I -c 'import json,sys; print(json.loads(sys.argv[1])["id"])' "$body"
}
R_VALUE=$(rule '"metric_type":"accuracy","threshold":0.8,"comparison":"lt","suppression_window":"30d","critical_threshold":0.6') || fail "rule with critical_threshold"
R_COUNT=$(rule '"metric_type":"cusum_accuracy","threshold":5,"comparison":"gte","suppression_window":"30d","critical_after":2') || fail "rule with critical_after"
R_PLAIN=$(rule '"metric_type":"label_count","threshold":50,"comparison":"lt","suppression_window":"30d"') || fail "rule without settings"
read -r code body <<< "$(api POST "$RULES" "$TOK_ML" '{"feature_name":"is_fraud","metric_type":"accuracy","threshold":0.8,"comparison":"lt","critical_threshold":0.9}')"
[ "$code" = 400 ] && grep -q critical_threshold <<< "$body" || fail "a critical threshold on the wrong side: $code $body"
read -r code body <<< "$(api PATCH "$RULES/$R_VALUE" "$TOK_ML" '{"threshold":0.5}')"
[ "$code" = 400 ] && grep -q critical_threshold <<< "$body" || fail "a threshold beyond the critical one: $code $body"
ok "three rules created through the gateway; settings that do not fit are refused"

# ---- 4. day 1: three warnings; evaluated again: nothing new; one acknowledged ----
day() { q "SELECT concept_enqueue('$T', '$VT', 'is_fraud', '$1', '{\"accuracy\": $2, \"cusum_accuracy\": $3, \"label_count\": 40}')" >/dev/null; }
drained() { [ "$(q "SELECT count(*) FROM concept_evaluation_queue WHERE tenant_id = '$T' AND processed_at IS NULL")" = 0 ]; }
delivered() { [ "$(q "SELECT count(*) FROM notification_dispatches WHERE tenant_id = '$T' AND status = 'delivered'")" = "$1" ]; }
alert_of() { q "SELECT severity||'|'||status FROM alerts WHERE alert_rule_id = '$1'"; }
day "$D1" 0.7 6
wait_for 120 "the alert engine evaluated day $D1" drained
wait_for 180 "three notifications delivered" delivered 3
day "$D1" 0.69 6.1
wait_for 120 "the alert engine evaluated day $D1 again" drained
for r in "$R_VALUE" "$R_COUNT" "$R_PLAIN"; do
  [ "$(alert_of "$r")" = "warning|new" ] || fail "after day 1 the alert of rule $r is $(alert_of "$r")"
done
[ "$(q "SELECT consecutive_breaches FROM alert_rule_evaluations WHERE alert_rule_id = '$R_COUNT'")" = 1 ] || fail "one day was counted twice"
A_VALUE=$(q "SELECT id FROM alerts WHERE alert_rule_id = '$R_VALUE'"); A_COUNT=$(q "SELECT id FROM alerts WHERE alert_rule_id = '$R_COUNT'")
read -r code body <<< "$(api PATCH "/v1/alerts/$A_COUNT" "$TOK_ML" '{"status":"acknowledged"}')"
[ "$code" = 200 ] || fail "acknowledge: $code $body"
ok "day 1: three warnings, three notifications; the revised day counts once; one alert acknowledged"

# ---- 5. day 2: two escalations; the engine killed, its crash windows replayed ----
day "$D2" 0.5 7
both_critical() { [ "$(q "SELECT count(*) FROM alerts WHERE tenant_id = '$T' AND severity = 'critical' AND status = 'escalated'")" = 2 ]; }
for _ in $(seq 1 300); do both_critical && break; sleep 0.1; done
both_critical || fail "after day 2: $(alert_of "$R_VALUE") and $(alert_of "$R_COUNT")"
kill -9 "$ENGINE_PID"; wait "$ENGINE_PID" 2>/dev/null || true
# What a crash can leave behind: the committed day not marked done, and events sent but not marked sent.
q "UPDATE concept_evaluation_queue SET processed_at = NULL, claimed_at = NULL WHERE tenant_id = '$T' AND day = '$D2'" >/dev/null
q "UPDATE alert_event_outbox SET published_at = NULL WHERE tenant_id = '$T' AND kind = 'escalated'" >/dev/null
start_engine
wait_for 120 "the restarted engine evaluated day $D2 again" drained
sent() { [ "$(q "SELECT count(*) FROM alert_event_outbox WHERE tenant_id = '$T' AND published_at IS NULL")" = 0 ]; }
wait_for 120 "the restarted relay sent the events" sent
wait_for 180 "the two escalations delivered" delivered 5
[ "$(q "SELECT count(*) FROM alert_event_outbox WHERE tenant_id = '$T' AND kind = 'escalated'")" = 2 ] || fail "not one escalation event per alert"
ok "day 2: critical by value and by two days in a row (the acknowledged one too); killed and replayed, one notification each"

# ---- 6. day 3 is worse: evidence only ----
day "$D3" 0.3 9
wait_for 120 "the alert engine evaluated day $D3" drained
sleep 10
delivered 5 || fail "another notification after the escalations"
[ "$(alert_of "$R_VALUE")" = "critical|escalated" ] && [ "$(alert_of "$R_COUNT")" = "critical|escalated" ] \
  || fail "after day 3: $(alert_of "$R_VALUE"), $(alert_of "$R_COUNT")"
[ "$(alert_of "$R_PLAIN")" = "warning|new" ] || fail "the rule without settings: $(alert_of "$R_PLAIN")"
"$PY" -I - "$W/requests.jsonl" "$A_VALUE" "$A_COUNT" <<'EOF' || fail "webhook requests"
import json, sys
reqs = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
assert len(reqs) == 5 and all(r["signed"] for r in reqs), f"{len(reqs)} requests"
got = sorted((r["body"]["alert_id"], r["body"]["severity"], r["body"]["status"]) for r in reqs if r["body"]["severity"] == "critical")
assert got == sorted((a, "critical", "escalated") for a in sys.argv[2:]), got
assert [r["body"]["status"] for r in reqs if r["body"]["severity"] == "warning"] == ["new"] * 3, reqs
print("receiver: three warnings, then exactly one critical request per escalated alert")
EOF
ok "day 3: no further notification; the rule without settings is still a warning"

# ---- 7. the API and the audit log ----
read -r code body <<< "$(api GET "/v1/alerts?severity=critical&status=escalated&limit=100" "$TOK_ML")"
[ "$code" = 200 ] && grep -q "$A_VALUE" <<< "$body" && grep -q "$A_COUNT" <<< "$body" || fail "list critical alerts: $code $body"
for a in "$A_VALUE" "$A_COUNT"; do
  [ "$(q "SELECT string_agg(actor_subject||':'||actor_type, ',') FROM audit_outbox WHERE resource_id = '$a' AND action = 'alert.escalated'")" = "alert-engine:system" ] \
    || fail "audit of the escalation of $a"
done
read -r code body <<< "$(api PATCH "/v1/alerts/$A_COUNT" "$TOK_ML" '{"status":"acknowledged"}')"
[ "$code" = 200 ] && grep -q '"severity":"critical"' <<< "$body" || fail "acknowledge the critical alert: $code $body"
ok "both listed as critical; one alert.escalated each; the critical alert can be acknowledged"

# ---- 8. logs ----
for l in logs/*.log; do
  if grep -F -q -f "$W/.keyring" "$l" || grep -E -q 'fddp_[a-z_]*_local_only' "$l"; then fail "a secret, token or password in $l"; fi
done
if grep -E -q 'insufficient_privilege|SQLSTATE 42501' logs/*.log; then fail "a privilege error in the logs"; fi
ok "no secret, token or password in the logs; no privilege error"
echo "escalation e2e: all checks passed"
