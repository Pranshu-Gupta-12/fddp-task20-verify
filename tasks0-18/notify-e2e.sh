#!/usr/bin/env bash
# notify-e2e.sh <repo-dir> <work-dir> <venv-python>
# Task 30 (ADR-0020, migration 0031) end-to-end proof on the real dev stack (Kafka, MinIO,
# PostgreSQL): the narrowed worker logins run the real binaries.
#   1. tenants T and U, each with one verified webhook channel (its signing secret sealed as the
#      notification service seals it) and an accuracy rule; a concept day for each is queued as the
#      batch worker queues it (concept_enqueue, 0030);
#   2. the real alert engine (fddp_alert_engine / fddp_alert_relay) raises one alert per tenant and
#      publishes it to alerts.triggered;
#   3. the real notification service, router only (fddp_notification_router) and relay
#      (fddp_notification_relay), routes each alert to its own tenant's channel only;
#   4. the real dispatch worker (fddp_dispatch) delivers each notification to a local TLS webhook
#      receiver: exactly one request per channel, signed, carrying its own tenant's alert;
#   5. the real audit service, relay (fddp_audit_relay) and sink (fddp_audit_writer), stores the
#      alert.created pointers of both tenants;
#   6. no secret and no password in any log.
set -euo pipefail
R="$(cd "${1:?repo}" && pwd)"; W="${2:?work dir}"; PY="${3:?venv python}"
RECEIVER_PORT=18780
rm -rf "$W" && mkdir -p "$W/logs" && cd "$W"
q() { PGPASSWORD=fddp_dev_local_only psql -X -q -v ON_ERROR_STOP=1 -tA -h localhost -p 5432 -U fddp_dev -d fddp -c "$1"; }
fail() { echo "FAIL: $*"; for f in logs/*.log; do echo "--- $f (tail)"; tail -n 30 "$f"; done; exit 1; }
ok() { echo "OK $*"; }
PIDS=()
stop_all() { for p in "${PIDS[@]:-}"; do [ -n "$p" ] && kill "$p" 2>/dev/null || true; done; wait 2>/dev/null || true; }
trap stop_all EXIT
wait_for() {  # wait_for <seconds> <description> <command...>
  local deadline=$((SECONDS + $1)) what="$2"; shift 2
  until "$@" >/dev/null 2>&1; do [ $SECONDS -ge $deadline ] && fail "timed out waiting for: $what"; sleep 2; done
  ok "$what"
}

# ---- 0. binaries, keyring, TLS receiver ----
for m in workers/alert-engine apps/notification-service workers/notification-dispatch-worker apps/audit-service; do
  (cd "$R/$m" && go build -o "$W/$(basename "$m")" .) || fail "go build $m"
done
ok "built alert-engine, notification-service, notification-dispatch-worker, audit-service"
KEY_B64=$(head -c 32 /dev/urandom | base64 | tr -d '\n')
( umask 077; printf '%s\n' "$KEY_B64" > "$W/.keyring" )  # the key, then the signing secrets: sanitizer values
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 1 -subj /CN=127.0.0.1 \
  -addext subjectAltName=IP:127.0.0.1 -keyout receiver.key -out receiver.pem >/dev/null 2>&1 || fail "receiver certificate"
cat > receiver.py <<'EOF'
import http.server, json, ssl, sys
port, cert, key, out = int(sys.argv[1]), sys.argv[2], sys.argv[3], sys.argv[4]
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", "0")))
        rec = {"path": self.path, "notification_id": self.headers.get("X-FDDP-Notification-Id", ""),
               "signed": bool(self.headers.get("X-FDDP-Signature")), "body": json.loads(body or b"{}")}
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
# seal.go: AES-256-GCM as packages/notification-delivery seals a channel secret (version byte,
# 12-byte nonce, AAD "fddp/notification-channel-secret/v1|<tenant>|<channel>"); prints hex.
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

# ---- 1. tenants, channels, rules, queued concept days ----
T=$(q "SELECT gen_random_uuid()"); U=$(q "SELECT gen_random_uuid()")
MT=$(q "SELECT gen_random_uuid()"); VT=$(q "SELECT gen_random_uuid()")
MU=$(q "SELECT gen_random_uuid()"); VU=$(q "SELECT gen_random_uuid()")
CT=$(q "SELECT gen_random_uuid()"); CU=$(q "SELECT gen_random_uuid()")
SPEC='{"targets":[{"label":"is_fraud","task":"binary","score":"fraud_score","positive":true,"threshold":0.5}]}'
q "INSERT INTO tenants (id,name,tier,region) VALUES ('$T','n30-t','free','eu'),('$U','n30-u','free','eu');
   INSERT INTO models (id,tenant_id,name) VALUES ('$MT','$T','n30'),('$MU','$U','n30');
   INSERT INTO model_versions (id,model_id,tenant_id,version_label,feature_schema,prediction_schema,status,performance_spec)
     VALUES ('$VT','$MT','$T','v1','{\"x\":\"number\"}','{\"is_fraud\":\"boolean\",\"fraud_score\":\"number\"}','active','$SPEC'),
            ('$VU','$MU','$U','v1','{\"x\":\"number\"}','{\"is_fraud\":\"boolean\",\"fraud_score\":\"number\"}','active','$SPEC')" >/dev/null
for pair in "$T $CT t" "$U $CU u"; do
  set -- $pair
  SECRET="whsec-$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')"
  printf '%s\n' "$SECRET" >> "$W/.keyring"  # for the log check below; the work dir is never uploaded
  CIPHER=$(go run seal.go "$KEY_B64" "$1" "$2" "$SECRET") || fail "seal the $3 channel secret"
  q "INSERT INTO notification_channels (id, tenant_id, type, config, verified, verified_at, secret_ciphertext, secret_key_id)
       VALUES ('$2', '$1', 'webhook', '{\"url\":\"https://127.0.0.1:$RECEIVER_PORT/$3\"}', true, now(), '\\x$CIPHER'::bytea, 'k1')" >/dev/null
done
RT=$(q "INSERT INTO alert_rules (model_version_id, tenant_id, feature_name, metric_type, threshold, comparison, suppression_window, enabled)
        VALUES ('$VT', '$T', 'is_fraud', 'accuracy', 0.8, 'lt', '7d', true) RETURNING id")
RU=$(q "INSERT INTO alert_rules (model_version_id, tenant_id, feature_name, metric_type, threshold, comparison, suppression_window, enabled)
        VALUES ('$VU', '$U', 'is_fraud', 'accuracy', 0.8, 'lt', '7d', true) RETURNING id")
D=$(date -u -d yesterday +%F)
q "SELECT concept_enqueue('$T', '$VT', 'is_fraud', '$D', '{\"accuracy\": 0.5, \"label_count\": 40}');
   SELECT concept_enqueue('$U', '$VU', 'is_fraud', '$D', '{\"accuracy\": 0.4, \"label_count\": 40}')" >/dev/null
ok "tenants T=$T U=$U, one webhook channel and one accuracy rule each, day $D queued for both"

# ---- 2.-5. the real binaries, each as its own login ----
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
env POSTGRES_HOST=localhost POSTGRES_DB=fddp POSTGRES_SSLMODE=disable \
    AUDIT_RELAY_POSTGRES_USER=fddp_audit_relay AUDIT_RELAY_POSTGRES_PASSWORD=fddp_audit_relay_local_only \
    AUDIT_SINK_POSTGRES_USER=fddp_audit_writer AUDIT_SINK_POSTGRES_PASSWORD=fddp_audit_writer_local_only \
    KAFKA_BOOTSTRAP_SERVERS=localhost:9092 AUDIT_RELAY_POLL_INTERVAL=500ms \
    S3_ENDPOINT=http://localhost:9000 S3_ACCESS_KEY_ID=fddp_dev S3_SECRET_ACCESS_KEY=fddp_dev_local_only S3_FORCE_PATH_STYLE=true S3_REGION=us-east-1 \
  "$W/audit-service" > logs/audit-service.log 2>&1 & PIDS+=($!)

drained() { [ "$(q "SELECT count(*) FROM concept_evaluation_queue WHERE tenant_id IN ('$T','$U') AND processed_at IS NULL")" = 0 ]; }
wait_for 120 "the alert engine evaluated both queued days" drained
AT=$(q "SELECT id FROM alerts WHERE alert_rule_id = '$RT'"); AU=$(q "SELECT id FROM alerts WHERE alert_rule_id = '$RU'")
[ -n "$AT" ] && [ -n "$AU" ] || fail "an alert is missing (T: '$AT', U: '$AU')"
ok "one alert per tenant (T $AT, U $AU)"
delivered() { [ "$(q "SELECT count(*) FROM notification_dispatches WHERE alert_id IN ('$AT','$AU') AND status = 'delivered'")" = 2 ]; }
wait_for 180 "both notifications delivered (router as fddp_notification_router, worker as fddp_dispatch)" delivered
# r43: one variable per count (run #42 joined them in one quoted string across continued lines).
NT=$(q "SELECT count(*) FROM notification_dispatches WHERE alert_id = '$AT' AND tenant_id = '$T' AND notification_channel_id = '$CT'")
NU=$(q "SELECT count(*) FROM notification_dispatches WHERE alert_id = '$AU' AND tenant_id = '$U' AND notification_channel_id = '$CU'")
NA=$(q "SELECT count(*) FROM notification_dispatches WHERE alert_id IN ('$AT','$AU')")
[ "$NT" = 1 ] && [ "$NU" = 1 ] && [ "$NA" = 2 ] \
  || fail "dispatches: each alert must go to its own tenant's channel only (T $NT, U $NU, both alerts $NA; want 1, 1, 2)"
ok "each alert routed to its own tenant's channel only"
"$PY" -I - "$W/requests.jsonl" "$AT" "$AU" <<'EOF' || fail "webhook requests"
import json, sys
reqs = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
by = {}
for r in reqs:
    by.setdefault(r["path"], []).append(r)
assert sorted(by) == ["/t", "/u"], f"paths {sorted(by)}"
for path, alert in (("/t", sys.argv[2]), ("/u", sys.argv[3])):
    assert len(by[path]) == 1, f"{path}: {len(by[path])} requests"
    r = by[path][0]
    assert r["signed"] and r["notification_id"], f"{path}: unsigned or without notification id"
    assert r["body"]["alert_id"] == alert, f"{path}: carries another alert"
print("receiver: /t and /u one signed request each, each with its own tenant's alert")
EOF
ok "the webhook receiver got exactly one signed request per channel, each with its own tenant's alert"
pointers() { [ "$(q "SELECT count(*) FROM audit_log_pointers p JOIN audit_outbox o ON o.event_id = p.event_id
                       WHERE o.tenant_id IN ('$T','$U') AND o.action = 'alert.created' AND p.tenant_id = o.tenant_id")" = 2 ]; }
wait_for 120 "the audit sink (fddp_audit_writer) stored both alert.created pointers" pointers

# ---- 6. logs ----
for l in logs/*.log; do
  if grep -F -q -f "$W/.keyring" "$l" || grep -E -q 'fddp_[a-z_]*_local_only' "$l"; then fail "a secret or password in $l"; fi
done
grep -q '"notification_routed"' logs/notification-service.log || fail "the router logged no routing"
grep -q '"notification_delivered"' logs/dispatch-worker.log || fail "the dispatch worker logged no delivery"
# r43: the logged forms only (a bare 42501 can occur inside a UUID or a timestamp).
if grep -E -q 'insufficient_privilege|SQLSTATE 42501' logs/*.log; then fail "a privilege error in the worker logs"; fi
ok "no secret or password in the logs; no privilege error"
echo "notify e2e: all checks passed"
