#!/usr/bin/env bash
#
# verify-notification-real-infra.sh — Task 20 real-infrastructure criteria
# NS-81 to NS-85 (and the supplementary, never-gating checks S-1 to S-6),
# exactly as specified in Task_20_External_Verification_Kit_Proposal.md §3.2
# and §3.3 (approved with Q1-Q6). Run B of the Task 20 run package.
#
# It is not part of the repository. It runs the REAL Task 20 binaries built
# from REPO (notification-service as three processes — API, router, relay —
# the notification-dispatch-worker, and the Task 19 alert-engine evaluator
# and relay as two processes) against a REAL Kafka broker, a REAL PostgreSQL
# 16, a REAL SMTP sink (Mailpit with STARTTLS) and a standalone HTTPS
# receiver process on the runner's loopback (Q1, Q2).
#
# Results: $WORK/results.txt — one line per criterion and per sub-check:
#   "NS-8x PASS|FAIL|NOT RUN — <notes>"   "  84.2 PASS|FAIL|NOT RUN — <notes>"
#   "S-x PASS|FAIL|NOT RUN — <notes>"     (supplementary: never part of a PASS)
# A check that cannot run makes its criterion NOT RUN, never PASS.
#
# Required:  REPO, WORK, PRIV (a private tmpfs directory), BUILD_DIR,
#            MAILPIT_TLS_DIR (the directory Mailpit reads its certificate
#            from), AEKIT_DIR (the unchanged Task 19 alert-engine kit),
#            POSTGRES_ADMIN_PASSWORD, APP_PASSWORD (fddp_app),
#            ALERT_RELAY_PASSWORD (fddp_alert_relay),
#            NOTIFICATION_RELAY_PASSWORD (fddp_notification_relay),
#            KAFKA_STOP_CMD, KAFKA_START_CMD.
# Optional:  POSTGRES_HOST (postgres), POSTGRES_PORT (5432),
#            POSTGRES_ADMIN_USER (fddp_dev), KAFKA_BOOTSTRAP_SERVERS
#            (kafka:9092), MAILPIT_HOST (mailpit), MAILPIT_SMTP_PORT (1025),
#            MAILPIT_API (http://mailpit:8025), WAIT_SECONDS (180),
#            MODE_LABEL, KEEP_DB (0).
#
# Never printed or written to $WORK: passwords, the keyring key, webhook
# signing secrets, OIDC tokens, verification codes, private keys, request
# or response bodies. They live under $PRIV only.
set -uo pipefail
umask 077

for v in REPO WORK PRIV BUILD_DIR MAILPIT_TLS_DIR AEKIT_DIR POSTGRES_ADMIN_PASSWORD APP_PASSWORD ALERT_RELAY_PASSWORD \
         NOTIFICATION_RELAY_PASSWORD KAFKA_STOP_CMD KAFKA_START_CMD; do
  [ -n "${!v:-}" ] || { echo "verify-notification-real-infra.sh: $v is required" >&2; exit 2; }
done
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODE_LABEL="${MODE_LABEL:-UNLABELLED (NOT EVIDENCE)}"
PGH="${POSTGRES_HOST:-postgres}" PGP="${POSTGRES_PORT:-5432}" ADM="${POSTGRES_ADMIN_USER:-fddp_dev}"
KAFKA="${KAFKA_BOOTSTRAP_SERVERS:-kafka:9092}"
MP_HOST="${MAILPIT_HOST:-mailpit}" MP_PORT="${MAILPIT_SMTP_PORT:-1025}" MP_API="${MAILPIT_API:-http://mailpit:8025}"
WAIT="${WAIT_SECONDS:-180}"
# Loopback ports inside the runner (Q1: the receiver and the issuer never
# leave the runner's loopback interface).
OPORT=18443 RPORT=18444 UPORT=18445 APORT=18080 A2PORT=18081
CLIENT_ID=fddp-ns20-kit
SMTP_FROM=fddp-notifications@kit.test MID_DOMAIN=notify.kit.test
CLAIM_TTL=35s PARTITIONS=4

DB="nt_realinfra_$(date +%s)"
mkdir -p "$WORK" "$WORK/logs" "$PRIV" "$PRIV/api" "$PRIV/tokens" "$PRIV/secret-values" "$BUILD_DIR"
chmod 0700 "$PRIV"
LOGS="$WORK/logs"
RES="$WORK/results.txt"; : > "$RES"
CON="$WORK/kit-console.log"
log() { echo "[$(date -u +%H:%M:%S)] $*" | tee -a "$CON" >&2; }
note() { echo "$*" >> "$WORK/kit-notes.txt"; }

# ---- check bookkeeping ------------------------------------------------------
declare -A CK_STATUS CK_NOTE
CK_ORDER=()
check() { # <id> <PASS|FAIL|NOT RUN> <note>
  [ -n "${CK_STATUS[$1]+x}" ] || CK_ORDER+=("$1")
  CK_STATUS[$1]="$2"; CK_NOTE[$1]="$3"
  log "check $1: $2 — $3"
}
crit() { # <criterion> <sub-check ids...>  -> PASS only if every sub-check PASSes
  local c=$1 s=PASS notes=() id; shift
  for id in "$@"; do
    case "${CK_STATUS[$id]:-NOT RUN}" in
      PASS) ;;
      FAIL) s=FAIL; notes+=("$id FAIL") ;;
      *) [ "$s" = FAIL ] || s="NOT RUN"; notes+=("$id ${CK_STATUS[$id]:-NOT RUN}") ;;
    esac
  done
  if [ "$s" = PASS ]; then notes=("all of $* PASS"); fi
  echo "$c $s — $(printf '%s; ' "${notes[@]}" | sed 's/; $//')" >> "$RES"
  for id in "$@"; do echo "  $id ${CK_STATUS[$id]:-NOT RUN} — ${CK_NOTE[$id]:-not reached}" >> "$RES"; done
}
write_results() {
  echo "Mode: $MODE_LABEL" > "$RES"
  echo "Database: $DB (disposable, on $PGH)   Broker: $KAFKA   SMTP sink: $MP_HOST:$MP_PORT   Receiver: 127.0.0.1:$RPORT" >> "$RES"
  crit NS-84 84.1 84.2 84.3 84.4
  crit NS-85 85.1 85.2 85.3 85.4
  crit NS-81 81.1 81.2 81.3 81.4 81.5 81.6 81.7
  crit NS-82 82.1 82.2 82.3 82.4
  crit NS-83 83.1 83.2 83.3 83.4
  echo "# Supplementary checks (reported only; never part of any PASS):" >> "$RES"
  local s
  for s in S-1 S-2 S-3 S-4 S-5 S-6; do echo "$s ${CK_STATUS[$s]:-NOT RUN} — ${CK_NOTE[$s]:-not reached}" >> "$RES"; done
  echo "Finished: $(date -u +%FT%TZ)" >> "$RES"
}

# ---- processes ----------------------------------------------------------------
declare -A PID
cleanup() {
  local n
  for n in "${!PID[@]}"; do kill -TERM "${PID[$n]}" 2>/dev/null; done
  sleep 1
  for n in "${!PID[@]}"; do kill -KILL "${PID[$n]}" 2>/dev/null; done
  wait 2>/dev/null
  if [ "${KEEP_DB:-0}" != 1 ]; then adm_db postgres -c "DROP DATABASE IF EXISTS $DB WITH (FORCE)" >/dev/null 2>&1; fi
}
trap 'write_results; cleanup' EXIT

adm_db() { PGPASSWORD="$POSTGRES_ADMIN_PASSWORD" psql -h "$PGH" -p "$PGP" -U "$ADM" -d "$1" -v ON_ERROR_STOP=1 -qAtX "${@:2}"; }
q() { adm_db "$DB" -c "$1"; }
waitfor() { # <seconds> <description> <command...>
  local secs=$1 what=$2 i; shift 2
  for ((i = 0; i < secs * 2; i++)); do if "$@" >/dev/null 2>&1; then return 0; fi; sleep 0.5; done
  log "timed out after ${secs}s waiting for: $what"; return 1
}
qeq() { [ "$(q "$1")" = "$2" ]; }

# start <name> <binary> [VAR=value ...]: a clean environment (env -i) holding
# only the listed variables, so no trust store, proxy or credential is
# inherited. The variable NAMES (never values) are recorded in env-names.txt.
start() {
  local name=$1 bin=$2; shift 2
  printf '%s:' "$name" >> "$WORK/env-names.txt"
  local kv; for kv in "$@"; do printf ' %s' "${kv%%=*}" >> "$WORK/env-names.txt"; done; echo >> "$WORK/env-names.txt"
  env -i PATH=/usr/bin:/bin HOME="$PRIV" "$@" "$bin" > "$LOGS/$name.log" 2>&1 &
  PID[$name]=$!
}
stop_term() { # <name>: SIGTERM and wait; returns the exit code
  local p=${PID[$1]}; kill -TERM "$p" 2>/dev/null; wait "$p"; local rc=$?; unset "PID[$1]"; return $rc
}
stop_kill() { local p=${PID[$1]}; kill -KILL "$p" 2>/dev/null; wait "$p" 2>/dev/null; unset "PID[$1]"; }
alive() { kill -0 "${PID[$1]}" 2>/dev/null; }

echo "Mode: $MODE_LABEL" | tee -a "$CON"
log "started $(date -u +%FT%TZ); work dir $WORK"
: > "$WORK/env-names.txt"

# ============================== B0 setup ======================================
b0_fail() { log "B0 setup failed: $*"; note "B0 setup failed: $*"; for id in 84.1 84.2 84.3 84.4 85.1 85.2 85.3 85.4 81.1 81.2 81.3 81.4 81.5 81.6 81.7 82.1 82.2 82.3 82.4 83.1 83.2 83.3 83.4; do check "$id" "NOT RUN" "setup B0 failed: $*"; done; exit 2; }

# ---- build (checkpoint modules with -mod=readonly, offline) ----------------------
log "B0: building from $REPO (GOPROXY=off)"
export GOPROXY=off GOTOOLCHAIN=local GOFLAGS=
B="$BUILD_DIR"
(cd "$REPO/apps/notification-service" && go build -mod=readonly -o "$B/notification-service" .) > "$WORK/build.log" 2>&1 || b0_fail "build notification-service (see build.log)"
(cd "$REPO/workers/notification-dispatch-worker" && go build -mod=readonly -o "$B/dispatch-worker" .) >> "$WORK/build.log" 2>&1 || b0_fail "build dispatch worker"
(cd "$REPO/workers/alert-engine" && go build -mod=readonly -o "$B/alert-engine" .) >> "$WORK/build.log" 2>&1 || b0_fail "build alert-engine"
rm -rf "$B/aekit-src" "$B/nskit-src"; cp -r "$AEKIT_DIR/tools" "$B/aekit-src"; cp -r "$HERE/tools" "$B/nskit-src"
# aekit exactly as the Task 19 kit builds it (its go.mod.in needs -mod=mod).
(cd "$B/aekit-src" && sed "s#@REPO@#$REPO#g" go.mod.in > go.mod && cat "$REPO"/workers/*/go.sum "$REPO"/apps/audit-service/go.sum "$REPO"/packages/audit/go.sum | sort -u > go.sum \
  && go build -mod=mod -o "$B/aekit" .) >> "$WORK/build.log" 2>&1 || b0_fail "build aekit"
(cd "$B/nskit-src" && sed "s#@REPO@#$REPO#g" go.mod.in > go.mod && cat "$REPO"/workers/*/go.sum "$REPO"/packages/*/go.sum | sort -u > go.sum \
  && go build -mod=readonly -o "$B/nskit" .) >> "$WORK/build.log" 2>&1 || b0_fail "build nskit"
K="$B/aekit" NS="$B/nskit"
NSVC="$B/notification-service" WRK="$B/dispatch-worker" AE="$B/alert-engine"
for x in "$NSVC" "$WRK" "$AE" "$K" "$NS"; do sha256sum "$x" | sed "s#$B/##"; done > "$WORK/binaries.sha256"

# ---- topics must be absent (fresh broker) ------------------------------------------
"$K" kafka-check "$KAFKA" > "$WORK/kafka-check.txt" 2>&1; KC=$?
PRE_DISPATCH=$("$NS" topic-describe "$KAFKA" notifications.dispatch 2>&1)
PRE_ALERTS=$("$NS" topic-describe "$KAFKA" alerts.triggered 2>&1)
echo "before: notifications.dispatch $PRE_DISPATCH; alerts.triggered $PRE_ALERTS" > "$WORK/topics-before.txt"
[ "$KC" = 0 ] || b0_fail "advertised Kafka listener unreachable (kafka-check.txt)"
[ "$PRE_ALERTS" = "exists=false" ] || b0_fail "alerts.triggered already exists ($PRE_ALERTS): not a fresh broker"
[ "$PRE_DISPATCH" = "exists=false" ] || b0_fail "notifications.dispatch already exists ($PRE_DISPATCH): not a fresh broker"

# ---- scratch database: all migrations 0001-0020 ----------------------------------
log "B0: scratch database $DB (migrations 0001-0020 via migrate.sh)"
adm_db postgres -c "CREATE DATABASE $DB" || b0_fail "create $DB"
POSTGRES_HOST=$PGH POSTGRES_PORT=$PGP POSTGRES_USER=$ADM POSTGRES_PASSWORD=$POSTGRES_ADMIN_PASSWORD POSTGRES_DB=$DB \
  bash "$REPO/packages/db-schema/migrate.sh" > "$WORK/migrate.log" 2>&1 || b0_fail "migrate.sh failed (migrate.log)"
napply=$(grep -c '\[APPLY\]' "$WORK/migrate.log")
[ "$napply" = "$(ls "$REPO"/packages/db-schema/migrations/*.sql | wc -l)" ] || b0_fail "migrate.sh applied $napply migrations"
qeq "SELECT count(*) FROM pg_tables WHERE tablename IN ('notification_channels','notification_dispatches','notification_outbox','notification_quarantine','alert_event_outbox')" 5 \
  || b0_fail "notification tables missing after migrate"

# ---- kit cryptographic material (tmpfs) and Mailpit -------------------------------
"$NS" gen-pki "$PRIV/pki" "$MAILPIT_TLS_DIR" > "$WORK/pki.txt" 2>&1 || b0_fail "gen-pki"
TRUST="$PRIV/pki/trust"
cp "$PRIV/pki/keyring" "$PRIV/secret-values/NS20_KEYRING"
cut -d: -f2- "$PRIV/pki/keyring" | tr -d '\n' > "$PRIV/secret-values/NS20_KEYRING_KEY"
KEYRING="$(cat "$PRIV/pki/keyring")"
waitfor 120 "Mailpit answering with STARTTLS" bash -c "'$NS' mailpit-probe '$MP_HOST:$MP_PORT' '$MP_HOST' '$TRUST/ca.crt' '$MP_API' > '$WORK/mailpit-probe.txt' 2>&1 && grep -q 'smtp_starttls_verified=true' '$WORK/mailpit-probe.txt'" \
  || b0_fail "Mailpit did not offer a verified STARTTLS (mailpit-probe.txt)"
"$NS" starttls-refusal-check > "$WORK/starttls-refusal.txt" 2>&1

# ---- OIDC issuer, receivers, API ------------------------------------------------
id() { "$K" uuid "$1-$DB"; }
TA=$(id tenant-a) TB=$(id tenant-b) TC=$(id tenant-c)
for t in "$TA:a" "$TB:b" "$TC:c"; do
  q "INSERT INTO tenants (id, name, tier, region) VALUES ('${t%%:*}', 'nskit-${t##*:}', 'standard', 'us-east-1')" || b0_fail "seed tenants"
done
env -i PATH=/usr/bin:/bin "$NS" oidc "127.0.0.1:$OPORT" "http://127.0.0.1:$OPORT" "$CLIENT_ID" "$PRIV/tokens" \
  "ownerA:$TA:owner" "ownerB:$TB:owner" "ownerC:$TC:owner" > "$LOGS/oidc.log" 2>&1 &
PID[oidc]=$!
waitfor 20 "OIDC tokens" test -s "$PRIV/tokens/ownerC" || b0_fail "OIDC issuer did not start"
for n in ownerA ownerB ownerC; do printf 'Authorization: Bearer %s\n' "$(cat "$PRIV/tokens/$n")" > "$PRIV/tokens/$n.hdr"; cp "$PRIV/tokens/$n" "$PRIV/secret-values/NS20_TOKEN_$n"; done
echo '{"delay_ms":0,"plans":{}}' > "$PRIV/receiver-control.json"
env -i PATH=/usr/bin:/bin "$NS" https-receiver "127.0.0.1:$RPORT" "$PRIV/pki/receiver.crt" "$PRIV/pki/receiver.key" \
  "$PRIV/requests.jsonl" "$PRIV/receiver-control.json" "$PRIV/receiver-marker" > "$LOGS/receiver.log" 2>&1 &
PID[receiver]=$!
env -i PATH=/usr/bin:/bin "$NS" https-receiver "127.0.0.1:$UPORT" "$PRIV/pki/untrusted.crt" "$PRIV/pki/untrusted.key" \
  "$PRIV/untrusted-requests.jsonl" "$PRIV/receiver-control.json" "$PRIV/untrusted-marker" > "$LOGS/untrusted-receiver.log" 2>&1 &
PID[untrusted]=$!
waitfor 20 "receivers" bash -c "grep -q listening '$LOGS/receiver.log' && grep -q listening '$LOGS/untrusted-receiver.log'" || b0_fail "receivers did not start"
cp "$PRIV/receiver-marker" "$PRIV/secret-values/NS20_RECEIVER_MARKER"

DBENV=(POSTGRES_HOST="$PGH" POSTGRES_PORT="$PGP" POSTGRES_DB="$DB" POSTGRES_USER=fddp_app POSTGRES_PASSWORD="$APP_PASSWORD")
SMTPENV=(SMTP_HOST="$MP_HOST" SMTP_PORT="$MP_PORT" SMTP_FROM="$SMTP_FROM" SMTP_MESSAGE_ID_DOMAIN="$MID_DOMAIN" SMTP_REQUIRE_STARTTLS=true)
TRUSTENV=(SSL_CERT_FILE="$TRUST/ca.crt" SSL_CERT_DIR="$TRUST")
KEYENV=(NOTIFICATION_SECRET_KEYS="$KEYRING" NOTIFICATION_SECRET_ACTIVE_KEY_ID=kit1)
TESTEGRESS=(FDDP_ENVIRONMENT=test NOTIFICATION_EGRESS_TEST_OVERRIDE=true NOTIFICATION_WEBHOOK_ALLOWED_PORTS="$RPORT,$UPORT")
OIDCENV=(OIDC_ISSUER_URL="http://127.0.0.1:$OPORT" OIDC_CLIENT_ID="$CLIENT_ID")
start api "$NSVC" "${DBENV[@]}" KAFKA_BOOTSTRAP_SERVERS="$KAFKA" NOTIFICATION_API_ENABLED=true NOTIFICATION_ROUTER_ENABLED=false NOTIFICATION_RELAY_ENABLED=false \
  "${KEYENV[@]}" "${SMTPENV[@]}" "${TESTEGRESS[@]}" "${OIDCENV[@]}" "${TRUSTENV[@]}" PORT="$APORT"
waitfor 30 "channel API" bash -c "curl -s --noproxy '*' -o /dev/null -w '%{http_code}' http://127.0.0.1:$APORT/v1/notification-channels -X POST | grep -q 401" \
  || b0_fail "notification-service API did not start (logs/api.log)"
log "B0 complete: services resolved, fresh broker, $DB migrated ($napply), PKI generated, Mailpit STARTTLS verified, issuer/receivers/API up"
note "B0 OK: $napply migrations applied to $DB; Mailpit probe: $(tr '\n' ' ' < "$WORK/mailpit-probe.txt")"

# ---- API helper -----------------------------------------------------------------
# api <label> <port> <METHOD> <path> <token> [json-body]  -> prints the status;
# the response body and headers stay in $PRIV/api; $WORK gets status lines only.
api() {
  local label=$1 port=$2 method=$3 path=$4 tok=$5 body=${6:-} st
  local args=(-sS --noproxy '*' --max-time 60 -o "$PRIV/api/$label.body" -D "$PRIV/api/$label.hdr" -w '%{http_code}' -X "$method" -H @"$PRIV/tokens/$tok.hdr")
  if [ -n "$body" ]; then printf '%s' "$body" > "$PRIV/api/$label.req"; args+=(-H 'Content-Type: application/json' --data-binary @"$PRIV/api/$label.req"); fi
  st=$(curl "${args[@]}" "http://127.0.0.1:$port$path" 2>>"$WORK/curl-errors.txt") || st=000
  echo "$label $method $path -> $st" | sed -E 's#[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}#<id>#g' >> "$WORK/api-calls.txt"
  echo "$st"
}
jget() { "$NS" json-get "$PRIV/api/$1.body" "$2" 2>/dev/null; }
reqs() { "$NS" webhook-report "$PRIV/requests.jsonl" "$1" "${2:--}" 300; }

isuuid() { [[ "$1" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]]; }

# ============================== NS-84 ===========================================
log "NS-84: webhook channel against the real HTTPS receiver"
st=$(api createWA "$APORT" POST /v1/notification-channels ownerA "{\"type\":\"webhook\",\"config\":{\"url\":\"https://127.0.0.1:$RPORT/hook-a\"}}")
CH_WA=$(jget createWA id); SECRET_A=$(jget createWA signing_secret)
printf '%s' "$SECRET_A" > "$PRIV/secret-a"; cp "$PRIV/secret-a" "$PRIV/secret-values/NS20_WEBHOOK_SECRET_A"
n=(); r=PASS
[ "$st" = 201 ] && n+=("201") || { r=FAIL; n+=("status $st"); }
[[ "$SECRET_A" =~ ^whsec_[A-Za-z0-9_-]{43}$ ]] && n+=("signing_secret format whsec_<43> (value not shown)") || { r=FAIL; n+=("signing_secret format wrong or absent"); }
grep -qi '^cache-control: *no-store' "$PRIV/api/createWA.hdr" && n+=("Cache-Control: no-store") || { r=FAIL; n+=("Cache-Control no-store missing"); }
ck=$("$NS" json-keys "$PRIV/api/createWA.body" config 2>/dev/null)
[ "$ck" = url_host ] && n+=("config keys = {url_host}") || { r=FAIL; n+=("config keys = {$ck}"); }
isuuid "$CH_WA" || { r=FAIL; n+=("no channel id"); }
check 84.1 "$r" "$(printf '%s; ' "${n[@]}" | sed 's/; $//')"

st=$(api verifyWA "$APORT" POST "/v1/notification-channels/$CH_WA/verify" ownerA)
reqs /hook-a "$PRIV/secret-a" > "$WORK/receiver-verify-a.txt"
n=(); r=PASS
[ "$st" = 200 ] && [ "$(jget verifyWA verified)" = true ] && n+=("200 verified:true") || { r=FAIL; n+=("status $st verified=$(jget verifyWA verified)"); }
cnt=$(grep -c '^req ' "$WORK/receiver-verify-a.txt")
[ "$cnt" = 1 ] && n+=("receiver logged exactly one POST") || { r=FAIL; n+=("receiver logged $cnt requests"); }
L=$(grep '^req ' "$WORK/receiver-verify-a.txt" | head -1)
for want in method=POST test=true ua_ok=true keys=16 keys_ok=true attempt=1 sig_ok=true ctype=application/json; do
  [[ " $L " == *" $want "* ]] || { r=FAIL; n+=("request lacks $want"); }
done
[[ "$L" =~ tls=TLS1\.[23] ]] && n+=("${BASH_REMATCH[0]}") || { r=FAIL; n+=("TLS version below 1.2 or unknown"); }
hn=$(sed -n 's/.* hdr_nid=\([^ ]*\).*/\1/p' <<<"$L"); he=$(sed -n 's/.* hdr_eid=\([^ ]*\).*/\1/p' <<<"$L")
isuuid "$hn" && isuuid "$he" && n+=("X-FDDP-Notification-Id and X-FDDP-Event-Id present") || { r=FAIL; n+=("id headers missing"); }
[ "$r" = PASS ] && n+=("all 16 §5.4 keys; User-Agent FDDP-Notifications/1; attempt 1; signature verifies over the raw body (5 min)")
qeq "SELECT verified_at IS NOT NULL FROM notification_channels WHERE id = '$CH_WA'" t && n+=("verified_at set") || { r=FAIL; n+=("verified_at not set"); }
check 84.2 "$r" "$(printf '%s; ' "${n[@]}" | sed 's/; $//')"

# S-1 setup: tenant B's verified webhook channel (/hook-b).
api createWB "$APORT" POST /v1/notification-channels ownerB "{\"type\":\"webhook\",\"config\":{\"url\":\"https://127.0.0.1:$RPORT/hook-b\"}}" > /dev/null
CH_WB=$(jget createWB id); SECRET_B=$(jget createWB signing_secret)
printf '%s' "$SECRET_B" > "$PRIV/secret-b"; cp "$PRIV/secret-b" "$PRIV/secret-values/NS20_WEBHOOK_SECRET_B"
S1_VERIFY=$(api verifyWB "$APORT" POST "/v1/notification-channels/$CH_WB/verify" ownerB)

# ============================== NS-85 ===========================================
log "NS-85: email channel against the real SMTP sink (Mailpit, STARTTLS required)"
RCPT=ops@tenant-a.test
printf '%s' "$RCPT" > "$PRIV/secret-values/NS20_RECIPIENT_A"; printf '%s' "o***@tenant-a.test" > "$PRIV/secret-values/NS20_RECIPIENT_A_MASKED"
n=(); r=PASS
P=$(cat "$WORK/mailpit-probe.txt")
grep -q '^smtp_starttls_advertised=true' <<<"$P" && n+=("Mailpit advertises STARTTLS") || { r=FAIL; n+=("STARTTLS not advertised"); }
grep -q '^smtp_mail_before_starttls=530' <<<"$P" && n+=("MAIL before STARTTLS refused 530") || { r=FAIL; n+=("plaintext MAIL not refused"); }
grep -q '^smtp_starttls_verified=true' <<<"$P" && n+=("certificate verifies against the kit CA (SAN mailpit)") || { r=FAIL; n+=("STARTTLS certificate not verified"); }
grep -q 'client_outcome=transient code=smtp_starttls_unavailable mail_commands_received=0' "$WORK/starttls-refusal.txt" \
  && n+=("shipped client with RequireSTARTTLS refuses a server without STARTTLS (no MAIL sent)") || { r=FAIL; n+=("client refusal check: $(cat "$WORK/starttls-refusal.txt")"); }
grep -q '^api:.* SMTP_REQUIRE_STARTTLS' "$WORK/env-names.txt" && n+=("API runs with SMTP_REQUIRE_STARTTLS=true") || { r=FAIL; n+=("API SMTP_REQUIRE_STARTTLS not set"); }
check 85.1 "$r" "$(printf '%s; ' "${n[@]}" | sed 's/; $//')"

before=$("$NS" mailpit-count "$MP_API" | sed 's/total=//')
st=$(api createEA "$APORT" POST /v1/notification-channels ownerA "{\"type\":\"email\",\"config\":{\"recipient\":\"$RCPT\"}}")
CH_EA=$(jget createEA id)
st2=$(api codeEA "$APORT" POST "/v1/notification-channels/$CH_EA/verify" ownerA)
waitfor 60 "verification email in Mailpit" bash -c "[ \$('$NS' mailpit-count '$MP_API' | sed 's/total=//') -ge $((before + 1)) ]"
sleep 2
"$NS" mailpit-export "$MP_API" "$PRIV/mail-1.jsonl" > /dev/null
"$NS" mail-report "$PRIV/mail-1.jsonl" > "$WORK/mail-after-code.txt"
nv=$("$NS" extract-code "$PRIV/mail-1.jsonl" "$RCPT" "$PRIV/code-a" | sed 's/verification_messages=//')
after=$(grep -c '^msg ' "$WORK/mail-after-code.txt")
RSHA=$(printf '%s' "$RCPT" | tr 'A-Z' 'a-z' | sha256sum | cut -d' ' -f1)
n=(); r=PASS
[ "$st" = 201 ] && isuuid "$CH_EA" && n+=("channel created (201)") || { r=FAIL; n+=("create status $st"); }
[ "$st2" = 202 ] && [ "$(jget codeEA status)" = code_sent ] && n+=("202 {status:code_sent}") || { r=FAIL; n+=("verify status $st2 body status=$(jget codeEA status)"); }
[ "$after" = $((before + 1)) ] && n+=("exactly one new message") || { r=FAIL; n+=("$((after - before)) new messages"); }
[ "$nv" = 1 ] && n+=("exactly one verification message to that recipient") || { r=FAIL; n+=("$nv verification messages to the recipient"); }
grep "to_sha256=$RSHA " "$WORK/mail-after-code.txt" | grep -q 'to_count=1 cc_count=0 ' && n+=("single recipient") || { r=FAIL; n+=("recipient count not 1"); }
[ -s "$PRIV/code-a" ] && [[ "$(cat "$PRIV/code-a")" =~ ^[A-Z2-7]{8}$ ]] && n+=("body contains an 8-character base32 code (value not shown)") || { r=FAIL; n+=("no 8-character base32 code"); }
check 85.2 "$r" "$(printf '%s; ' "${n[@]}" | sed 's/; $//')"
cp "$PRIV/code-a" "$PRIV/secret-values/NS20_VERIFICATION_CODE_A" 2>/dev/null

CODE=$(cat "$PRIV/code-a" 2>/dev/null)
st=$(api verifyEA "$APORT" POST "/v1/notification-channels/$CH_EA/verify" ownerA "{\"code\":\"$CODE\"}")
n=(); r=PASS
[ "$st" = 200 ] && [ "$(jget verifyEA verified)" = true ] && n+=("200 verified:true") || { r=FAIL; n+=("status $st verified=$(jget verifyEA verified)"); }
qeq "SELECT (verification_code_hash IS NULL AND verification_expires_at IS NULL AND verified_at IS NOT NULL)::text FROM notification_channels WHERE id = '$CH_EA'" true \
  && n+=("code fields cleared in the database; verified_at set") || { r=FAIL; n+=("code fields not cleared"); }
if [ -n "$CODE" ] && grep -rlF -- "$CODE" "$LOGS" > "$PRIV/code-in-logs.txt" 2>/dev/null; then r=FAIL; n+=("the code appears in $(wc -l < "$PRIV/code-in-logs.txt") captured service log(s)"); else n+=("the code appears in no captured service log"); fi
check 85.3 "$r" "$(printf '%s; ' "${n[@]}" | sed 's/; $//')"

# ============================== NS-81 ===========================================
log "NS-81: real alerts.triggered -> router; real notifications.dispatch creation"
"$K" kafka-check "$KAFKA" > "$WORK/kafka-check-81.txt" 2>&1 \
  && check 81.1 PASS "advertised listener reachable from the runner: $(head -1 "$WORK/kafka-check-81.txt")" \
  || check 81.1 FAIL "advertised listener unreachable: $(tail -1 "$WORK/kafka-check-81.txt")"
PRE=$("$NS" topic-describe "$KAFKA" notifications.dispatch)
if [ "$PRE" = "exists=false" ]; then check 81.2 PASS "notifications.dispatch absent before the relay starts (exists=false)"
else check 81.2 "NOT RUN" "notifications.dispatch pre-existed ($PRE): creation not exercised"; fi

start relay "$NSVC" "${DBENV[@]}" KAFKA_BOOTSTRAP_SERVERS="$KAFKA" NOTIFICATION_API_ENABLED=false NOTIFICATION_ROUTER_ENABLED=false NOTIFICATION_RELAY_ENABLED=true \
  NOTIFICATION_RELAY_POSTGRES_PASSWORD="$NOTIFICATION_RELAY_PASSWORD" NOTIFICATIONS_TOPIC_PARTITIONS=$PARTITIONS NOTIFICATIONS_TOPIC_REPLICATION_FACTOR=1
waitfor 60 "notifications.dispatch created" bash -c "[ \"\$('$NS' topic-describe '$KAFKA' notifications.dispatch)\" = 'exists=true partitions=$PARTITIONS rf=1' ]"
POST=$("$NS" topic-describe "$KAFKA" notifications.dispatch)
if [ "$POST" = "exists=true partitions=$PARTITIONS rf=1" ] && grep -q '"event":"topic_created"' "$LOGS/relay.log"; then
  check 81.3 PASS "after relay start: $POST; topic_created logged"
else check 81.3 FAIL "after relay start: $POST; topic_created logged: $(grep -c '"event":"topic_created"' "$LOGS/relay.log")"; fi

"$K" create-topic "$KAFKA" drift.metrics.computed 3 1 > "$WORK/create-measurements-topic.txt" 2>&1
AEENV=("${DBENV[@]}" KAFKA_BOOTSTRAP_SERVERS="$KAFKA" ALERT_RELAY_POSTGRES_PASSWORD="$ALERT_RELAY_PASSWORD" ALERT_RELAY_POLL_INTERVAL=200ms)
start ae-relay "$AE" "${AEENV[@]}" ALERT_ENGINE_EVALUATOR_ENABLED=false ALERT_ENGINE_RELAY_ENABLED=true
waitfor 60 "alerts.triggered created by the Task 19 relay" bash -c "'$NS' topic-describe '$KAFKA' alerts.triggered | grep -q exists=true"
start ae-evaluator "$AE" "${AEENV[@]}" ALERT_ENGINE_EVALUATOR_ENABLED=true ALERT_ENGINE_RELAY_ENABLED=false
start router "$NSVC" "${DBENV[@]}" KAFKA_BOOTSTRAP_SERVERS="$KAFKA" NOTIFICATION_API_ENABLED=false NOTIFICATION_ROUTER_ENABLED=true NOTIFICATION_RELAY_ENABLED=false
WENV=("${DBENV[@]}" KAFKA_BOOTSTRAP_SERVERS="$KAFKA" "${KEYENV[@]}" "${SMTPENV[@]}" "${TESTEGRESS[@]}" "${TRUSTENV[@]}" NOTIFICATION_CLAIM_TTL="$CLAIM_TTL")
start worker "$WRK" "${WENV[@]}"
sleep 5
for p in relay ae-relay ae-evaluator router worker api; do alive "$p" || log "WARNING: process $p is not running (logs/$p.log)"; done

BASELINE='{"format_version":1,"features":{"age":{"feature_type":"numeric","bin_edges":[0,18,40,65],"counts":[2,30,40,25,3]},"country":{"feature_type":"categorical","counts":{"SE":40,"US":35,"IN":25}}}}'
seed_rule() { # <tenant> <tag> -> prints "<version>|<rule>"; rule "age psi gte 0" always breaches
  local t=$1 m v r; m=$(id "m-$2") v=$(id "v-$2") r=$(id "r-$2")
  q "INSERT INTO models (id, tenant_id, name) VALUES ('$m', '$t', 'nskit-$2');
     INSERT INTO model_versions (id, model_id, tenant_id, version_label, feature_schema, status) VALUES ('$v', '$m', '$t', 'v1', '{\"age\":\"number\",\"country\":\"string\"}', 'active');
     INSERT INTO baselines (model_version_id, tenant_id, type, reference_pointer, computed_stats) VALUES ('$v', '$t', 'static', 's3://nskit', '$BASELINE');
     INSERT INTO alert_rules (id, model_version_id, tenant_id, feature_name, metric_type, threshold, comparison, enabled) VALUES ('$r', '$v', '$t', 'age', 'psi', 0, 'gte', true);" >/dev/null || return 1
  echo "$v|$r"
}
W0=$(date -u -d "@$(( ($(date +%s) - 7200) / 300 * 300 ))" +%FT%TZ)
alerts_for() { # <tenant> <tag...>: seed one rule per tag and produce one breaching window each
  local t=$1 tag x; shift
  for tag in "$@"; do
    x=$(seed_rule "$t" "$tag") || { log "seed $tag failed"; return 1; }
    "$K" produce-measurements "$KAFKA" "$t" "${x%%|*}" "$W0" 1 age psi 0.5 > /dev/null || { log "produce $tag failed"; return 1; }
  done
}
# disp <where>: dispatches of the scratch database ("id|type|status|code|alert_event_id|alert_id")
disp() { q "SELECT id||'|'||channel_type||'|'||status||'|'||coalesce(last_result_code,'-')||'|'||alert_event_id||'|'||alert_id FROM notification_dispatches WHERE $1 ORDER BY id"; }

alerts_for "$TA" a1 a2 a3 || log "NS-81 alert production failed"
n=(); r=PASS
waitfor "$WAIT" "3 alerts for tenant A" qeq "SELECT count(*) FROM alerts WHERE tenant_id = '$TA'" 3 || { r=FAIL; n+=("alerts: $(q "SELECT count(*) FROM alerts WHERE tenant_id = '$TA'")"); }
waitfor "$WAIT" "3 alert events published" qeq "SELECT count(*) FROM alert_event_outbox WHERE tenant_id = '$TA' AND published_at IS NOT NULL" 3 \
  || { r=FAIL; n+=("published alert events: $(q "SELECT count(*) FROM alert_event_outbox WHERE tenant_id = '$TA' AND published_at IS NOT NULL")"); }
EV81=$(q "SELECT event_id FROM alert_event_outbox WHERE tenant_id = '$TA' ORDER BY event_id")
"$K" consume-alerts "$KAFKA" "$TA" 3 60 > "$WORK/alerts-81.txt"
grep -q '^#events 3$' "$WORK/alerts-81.txt" || { r=FAIL; n+=("alerts.triggered: $(grep '^#events' "$WORK/alerts-81.txt")"); }
grep -q 'key_ok=false' "$WORK/alerts-81.txt" && { r=FAIL; n+=("alert record key mismatch"); }
for e in $EV81; do grep -q "^event $e " "$WORK/alerts-81.txt" || { r=FAIL; n+=("event $e not read back"); }; done
[ "$r" = PASS ] && n=("3 rules breached on drift.metrics.computed; the real evaluator created 3 alerts; the real Task 19 relay published 3 events to alerts.triggered (published_at set; read back, keys OK)")
check 81.4 "$r" "$(printf '%s; ' "${n[@]}" | sed 's/; $//')"

n=(); r=PASS
waitfor "$WAIT" "6 dispatches routed" qeq "SELECT count(*) FROM notification_dispatches WHERE tenant_id = '$TA'" 6 || r=FAIL
for e in $EV81; do
  got=$(q "SELECT count(*)||'/'||count(DISTINCT notification_channel_id)||'/'||coalesce(string_agg(DISTINCT channel_type, ',' ORDER BY channel_type),'') FROM notification_dispatches WHERE alert_event_id = '$e'")
  ob=$(q "SELECT count(*) FROM notification_outbox o JOIN notification_dispatches d ON d.id = o.notification_id WHERE d.alert_event_id = '$e' AND o.attempt_number = 1")
  [ "$got" = "2/2/email,webhook" ] && [ "$ob" = 2 ] || { r=FAIL; n+=("event $e: dispatches/channels/types=$got attempt-1 outbox rows=$ob"); }
done
qeq "SELECT count(*) FROM notification_dispatches WHERE tenant_id = '$TA' AND notification_channel_id NOT IN ('$CH_WA', '$CH_EA')" 0 || { r=FAIL; n+=("a dispatch for a channel other than tenant A's two"); }
waitfor 60 "router lag 0" bash -c "[ \"\$('$NS' group-lag '$KAFKA' notification-router alerts.triggered)\" = lag=0 ]"
lag=$("$NS" group-lag "$KAFKA" notification-router alerts.triggered); [ "$lag" = lag=0 ] || { r=FAIL; n+=("notification-router $lag"); }
[ "$r" = PASS ] && n=("per published event: exactly 2 dispatches (webhook + email, tenant A's two channels) and one attempt-1 outbox row each; notification-router $lag")
check 81.5 "$r" "$(printf '%s; ' "${n[@]}" | sed 's/; $//')"

n=(); r=PASS
waitfor "$WAIT" "all outbox rows published" qeq "SELECT count(*) FROM notification_outbox WHERE published_at IS NULL" 0 || { r=FAIL; n+=("$(q "SELECT count(*) FROM notification_outbox WHERE published_at IS NULL") unpublished"); }
"$NS" consume-dispatch "$KAFKA" 60 > "$WORK/dispatch-81.txt"
for e in $(q "SELECT event_id FROM notification_outbox ORDER BY seq"); do
  L=$(grep " event_id=$e " "$WORK/dispatch-81.txt" | head -1)
  [ -n "$L" ] || { r=FAIL; n+=("outbox event $e not on notifications.dispatch"); continue; }
  for want in decode_ok=true key_ok=true eid_ok=true ids_only=true; do [[ "$L" == *" $want "* ]] || { r=FAIL; n+=("event $e: not $want"); }; done
done
[ "$r" = PASS ] && n=("every outbox row has published_at; each record on notifications.dispatch: key = hex SHA-256(lower(tenant):lower(channel)), event id = UUIDv5(notification id, attempt), payload ids only ($(grep -c '^rec ' "$WORK/dispatch-81.txt") records)")
check 81.6 "$r" "$(printf '%s; ' "${n[@]}" | sed 's/; $//')"

log "NS-81/84.3/85.4: waiting for the 6 deliveries"
waitfor "$WAIT" "6 dispatches delivered" qeq "SELECT count(*) FROM notification_dispatches WHERE tenant_id = '$TA' AND status = 'delivered'" 6
n=(); r=PASS
nq=$(q "SELECT count(*) FROM notification_quarantine"); nqa=$(q "SELECT count(*) FROM notification_outbox WHERE quarantined_at IS NOT NULL")
[ "$nq" = 0 ] && [ "$nqa" = 0 ] || { r=FAIL; n+=("notification_quarantine=$nq outbox quarantined_at=$nqa"); }
qeq "SELECT count(*) FROM alert_engine_quarantine" 0 || { r=FAIL; n+=("alert_engine_quarantine=$(q "SELECT count(*) FROM alert_engine_quarantine")"); }
errs=$(grep -l '"level":"ERROR"' "$LOGS"/{api,relay,router,worker,ae-relay,ae-evaluator}.log 2>/dev/null | xargs -r -n1 basename | tr '\n' ' ')
[ -z "$errs" ] || { r=FAIL; n+=("ERROR-level log lines in: $errs"); }
[ "$r" = PASS ] && n=("0 notification_quarantine rows; 0 quarantined_at; 0 alert_engine_quarantine rows; no ERROR-level service log")
check 81.7 "$r" "$(printf '%s; ' "${n[@]}" | sed 's/; $//')"

# ---- 84.3 / 85.4: chain delivery of the NS-81 dispatches ----------------------------
reqs /hook-a "$PRIV/secret-a" > "$WORK/receiver-hook-a-81.txt"
n=(); r=PASS; k=0
while IFS='|' read -r did typ dst dcode deid dalert; do
  [ "$typ" = webhook ] || continue; k=$((k + 1))
  m=$(grep " test=false " "$WORK/receiver-hook-a-81.txt" | grep -c " hdr_nid=$did ")
  L=$(grep " test=false " "$WORK/receiver-hook-a-81.txt" | grep " hdr_nid=$did " | head -1)
  [ "$m" = 1 ] || { r=FAIL; n+=("$did: $m POSTs"); continue; }
  for want in "hdr_eid=$deid" attempt=1 sig_ok=true "body_nid=$did" "body_alert=$dalert" keys_ok=true ua_ok=true; do
    [[ " $L " == *" $want "* ]] || { r=FAIL; n+=("$did: not $want"); }
  done
  [ "$dst|$dcode" = "delivered|http_2xx" ] || { r=FAIL; n+=("$did: $dst/$dcode"); }
done < <(disp "tenant_id = '$TA'")
[ "$k" = 3 ] || { r=FAIL; n+=("$k webhook dispatches, want 3"); }
[ "$r" = PASS ] && n=("3 webhook dispatches: exactly one POST each; X-FDDP-Notification-Id = dispatch id; X-FDDP-Event-Id = alert event id; attempt 1; signature verifies over the raw body; body test:false with matching notification_id and alert_id; delivered/http_2xx")
check 84.3 "$r" "$(printf '%s; ' "${n[@]}" | sed 's/; $//')"

"$NS" mailpit-export "$MP_API" "$PRIV/mail-81.jsonl" > /dev/null
"$NS" mail-report "$PRIV/mail-81.jsonl" > "$WORK/mail-81.txt"
FSHA=$(printf '%s' "$SMTP_FROM" | sha256sum | cut -d' ' -f1)
n=(); r=PASS; k=0
while IFS='|' read -r did typ dst dcode deid dalert; do
  [ "$typ" = email ] || continue; k=$((k + 1))
  sev=$(q "SELECT CASE severity WHEN 'warning' THEN 'Warning' WHEN 'critical' THEN 'Critical' END FROM alerts WHERE id = '$dalert'")
  m=$(grep -c " message_id=<$did@$MID_DOMAIN> " "$WORK/mail-81.txt")
  L=$(grep " message_id=<$did@$MID_DOMAIN> " "$WORK/mail-81.txt" | head -1)
  [ "$m" = 1 ] || { r=FAIL; n+=("$did: $m messages"); continue; }
  for want in to_count=1 cc_count=0 "to_sha256=$RSHA" "from_sha256=$FSHA" ctype=text/plain\;charset=utf-8 auto=auto-generated "notification=$did" "subject=[FDDP]_${sev}_drift_alert_$dalert"; do
    [[ " $L " == *" $want "* ]] || { r=FAIL; n+=("$did: not ${want%%=*}=expected"); }
  done
  [ "$dst|$dcode" = "delivered|smtp_2xx" ] || { r=FAIL; n+=("$did: $dst/$dcode"); }
done < <(disp "tenant_id = '$TA'")
[ "$k" = 3 ] || { r=FAIL; n+=("$k email dispatches, want 3"); }
[ "$r" = PASS ] && n=("3 email dispatches: exactly one message each; one To; From = SMTP_FROM; Subject [FDDP] <Severity> drift alert <alert_id>; Message-ID <notification_id@$MID_DOMAIN>; text/plain; charset=utf-8; Auto-Submitted: auto-generated; body Notification: <id>; delivered/smtp_2xx")
check 85.4 "$r" "$(printf '%s; ' "${n[@]}" | sed 's/; $//')"

# deliveries <notification-id> -> number of real deliveries (webhook POSTs with test=false, or emails by Message-ID)
deliveries() {
  local w e
  w=$(grep " test=false " "$WORK/receiver-now.txt" | grep -c " hdr_nid=$1 ")
  e=$(grep -c " message_id=<$1@$MID_DOMAIN> " "$WORK/mail-now.txt")
  echo $((w + e))
}
snapshot_deliveries() {
  reqs '*' "$PRIV/secret-a" > "$WORK/receiver-now.txt"
  "$NS" mailpit-export "$MP_API" "$PRIV/mail-now.jsonl" > /dev/null && "$NS" mail-report "$PRIV/mail-now.jsonl" > "$WORK/mail-now.txt"
}
lag_dispatch() { "$NS" group-lag "$KAFKA" notification-dispatch notifications.dispatch; }

# ============================== NS-82 ===========================================
log "NS-82: dispatch group offsets across worker restarts"
n=(); r=PASS
stop_term worker; rc=$?
[ "$rc" = 0 ] && n+=("worker exit 0 on SIGTERM") || { r=FAIL; n+=("worker exit $rc on SIGTERM"); }
lag=$(lag_dispatch); [ "$lag" = lag=0 ] && n+=("notification-dispatch $lag") || { r=FAIL; n+=("notification-dispatch $lag"); }
check 82.1 "$r" "$(printf '%s; ' "${n[@]}" | sed 's/; $//')"

mv "$LOGS/worker.log" "$LOGS/worker-1.log"
OLD=$(q "SELECT count(*) FROM notification_dispatches")
alerts_for "$TA" b1 b2 b3 b4
n=(); r=PASS
waitfor "$WAIT" "8 new dispatches" qeq "SELECT count(*) FROM notification_dispatches" $((OLD + 8)) || r=FAIL
waitfor "$WAIT" "8 new events relayed" qeq "SELECT count(*) FROM notification_outbox WHERE published_at IS NULL" 0 || r=FAIL
NEW82=$(q "SELECT id FROM notification_dispatches WHERE tenant_id = '$TA' AND status = 'pending' ORDER BY id")
EVT82=$(q "SELECT o.event_id FROM notification_outbox o JOIN notification_dispatches d ON d.id = o.notification_id WHERE d.status = 'pending' AND d.tenant_id = '$TA'")
"$NS" consume-dispatch "$KAFKA" 60 > "$WORK/dispatch-82.txt"
k=0; for e in $EVT82; do grep -q " event_id=$e " "$WORK/dispatch-82.txt" && k=$((k + 1)); done
lag=$(lag_dispatch)
[ "$(wc -w <<<"$NEW82")" = 8 ] && [ "$k" = 8 ] && [ "$lag" = lag=8 ] && n+=("4 alerts (4 new rules) x 2 channels: 8 events on notifications.dispatch while the worker is down; notification-dispatch $lag") \
  || { r=FAIL; n+=("pending dispatches=$(wc -w <<<"$NEW82") events on topic=$k $lag (want 8, 8, lag=8)"); }
check 82.2 "$r" "$(printf '%s; ' "${n[@]}" | sed 's/; $//')"

start worker "$WRK" "${WENV[@]}"
n=(); r=PASS
waitfor "$WAIT" "8 dispatches delivered after restart" bash -c "[ \$(PGPASSWORD='$POSTGRES_ADMIN_PASSWORD' psql -h $PGH -p $PGP -U $ADM -d $DB -qAtX -c \"SELECT count(*) FROM notification_dispatches WHERE status <> 'delivered'\") = 0 ]" || r=FAIL
waitfor 60 "dispatch lag 0" bash -c "[ \"\$('$NS' group-lag '$KAFKA' notification-dispatch notifications.dispatch)\" = lag=0 ]"
lag=$(lag_dispatch); [ "$lag" = lag=0 ] || { r=FAIL; n+=("after restart $lag"); }
snapshot_deliveries
for d in $NEW82; do c=$(deliveries "$d"); [ "$c" = 1 ] || { r=FAIL; n+=("$d delivered $c times"); }; done
nd=$(q "SELECT count(*) FROM notification_dispatches WHERE id IN ('$(echo $NEW82 | sed "s/ /','/g")') AND status = 'delivered'")
[ "$nd" = 8 ] || { r=FAIL; n+=("$nd of 8 delivered"); }
[ "$r" = PASS ] && n=("all 8 delivered after restart; notification-dispatch $lag; exactly one delivery per notification id (webhook by X-FDDP-Notification-Id, email by Message-ID)")
check 82.3 "$r" "$(printf '%s; ' "${n[@]}" | sed 's/; $//')"

# 82.4 crash boundary (Q3 b): receiver delays 5 s; SIGKILL while >= 1 dispatch is in_flight.
log "NS-82.4: SIGKILL while in flight (claim TTL $CLAIM_TTL)"
echo '{"delay_ms":5000,"plans":{}}' > "$PRIV/receiver-control.json"
OLD=$(q "SELECT count(*) FROM notification_dispatches")
T824=$(q "SELECT clock_timestamp()")
alerts_for "$TA" c1 c2
waitfor "$WAIT" "4 new dispatches" qeq "SELECT count(*) FROM notification_dispatches" $((OLD + 4))
NEW824=$(q "SELECT id FROM notification_dispatches WHERE tenant_id = '$TA' AND created_at > '$T824' ORDER BY id")
if waitfor 90 "a dispatch in flight" bash -c "[ \$(PGPASSWORD='$POSTGRES_ADMIN_PASSWORD' psql -h $PGH -p $PGP -U $ADM -d $DB -qAtX -c \"SELECT count(*) FROM notification_dispatches WHERE status = 'in_flight'\") -ge 1 ]"; then
  stop_kill worker
  D=$(q "SELECT id FROM notification_dispatches WHERE status = 'in_flight' ORDER BY id")
  echo '{"delay_ms":0,"plans":{}}' > "$PRIV/receiver-control.json"
  echo "$D" > "$WORK/ns82-inflight-at-kill.txt"
  mv "$LOGS/worker.log" "$LOGS/worker-2.log"
  start worker "$WRK" "${WENV[@]}"
  n=(); r=PASS
  waitfor $((WAIT + 60)) "every dispatch delivered after the crash" bash -c "[ \$(PGPASSWORD='$POSTGRES_ADMIN_PASSWORD' psql -h $PGH -p $PGP -U $ADM -d $DB -qAtX -c \"SELECT count(*) FROM notification_dispatches WHERE status <> 'delivered'\") = 0 ]" \
    || { r=FAIL; n+=("$(q "SELECT count(*) FROM notification_dispatches WHERE status <> 'delivered'") not delivered"); }
  waitfor 90 "dispatch lag 0" bash -c "[ \"\$('$NS' group-lag '$KAFKA' notification-dispatch notifications.dispatch)\" = lag=0 ]"
  lag=$(lag_dispatch); [ "$lag" = lag=0 ] || { r=FAIL; n+=("$lag"); }
  snapshot_deliveries
  extra=0
  for d in $NEW824; do
    c=$(deliveries "$d")
    if grep -qx "$d" <<<"$D"; then
      if [ "$c" -lt 1 ] || [ "$c" -gt 2 ]; then r=FAIL; n+=("in-flight $d delivered $c times"); fi
      if [ "$c" = 2 ]; then
        extra=$((extra + 1))
        ids=$(grep " test=false " "$WORK/receiver-now.txt" | grep " hdr_nid=$d " | sed -n 's/.* hdr_eid=\([^ ]*\) attempt=\([^ ]*\) .*/\1|\2/p' | sort -u | wc -l)
        typ=$(q "SELECT channel_type FROM notification_dispatches WHERE id = '$d'")
        [ "$typ" = email ] || [ "$ids" = 1 ] || { r=FAIL; n+=("$d: duplicate with a different event id or attempt"); }
      fi
    else
      [ "$c" = 1 ] || { r=FAIL; n+=("$d (not in flight at the kill) delivered $c times"); }
    fi
  done
  [ "$(wc -w <<<"$NEW824")" = 4 ] || { r=FAIL; n+=("$(wc -w <<<"$NEW824") new dispatches, want 4"); }
  [ "$r" = PASS ] && n=("in flight at SIGKILL: $(wc -w <<<"$D") of $(wc -w <<<"$NEW824"); after the claim TTL and the rebalance every dispatch delivered; $lag; extra deliveries $extra, only for in-flight ids, at most one each, same notification id / Message-ID (and same X-FDDP-Event-Id and attempt); others exactly once")
  check 82.4 "$r" "$(printf '%s; ' "${n[@]}" | sed 's/; $//')"
else
  echo '{"delay_ms":0,"plans":{}}' > "$PRIV/receiver-control.json"
  check 82.4 "NOT RUN" "no dispatch was observed in_flight within 90 s, so the crash boundary could not be exercised"
  waitfor "$WAIT" "deliveries" qeq "SELECT count(*) FROM notification_dispatches WHERE status <> 'delivered'" 0
fi

# ============================== NS-83 ===========================================
log "NS-83: broker outage during relay and dispatch"
stop_term relay; rc=$?; mv "$LOGS/relay.log" "$LOGS/relay-1.log"
OLD=$(q "SELECT count(*) FROM notification_dispatches")
alerts_for "$TA" d1 d2 d3 d4
waitfor "$WAIT" "8 new routed rows pending" qeq "SELECT count(*) FROM notification_outbox WHERE published_at IS NULL" 8
NEW83=$(q "SELECT d.id FROM notification_dispatches d WHERE d.tenant_id = '$TA' AND d.status = 'pending' ORDER BY d.id")
pend=$(q "SELECT count(*) FROM notification_outbox WHERE published_at IS NULL")
[ "$pend" = 8 ] && [ "$rc" = 0 ] && check 83.1 PASS "relay stopped (exit 0); 4 alerts routed: 8 unpublished outbox rows" \
  || check 83.1 FAIL "relay exit $rc; unpublished outbox rows: $pend (want 8)"
# Procedure adaptation (documented in the kit README): the relay ensures its
# topic at startup and cannot start while the broker is down, so it is
# started BEFORE the outage with the 8 routed rows held back through
# available_at (the column the retry schedule uses). Only after the broker is
# stopped AND confirmed unreachable are the rows released (available_at =
# now()), so they come due during the outage whatever the stop takes. If the
# outage cannot be confirmed, 83.2 and 83.3 are NOT RUN: a simulated or
# failed outage is never reported as a real one. The 83.2 PASS checks are
# applied unchanged.
OB83="SELECT o.seq FROM notification_outbox o JOIN notification_dispatches d ON d.id = o.notification_id WHERE d.id IN ('$(echo $NEW83 | sed "s/ /','/g")')"
q "UPDATE notification_outbox SET available_at = now() + interval '1 hour' WHERE seq IN ($OB83)" > /dev/null
start relay "$NSVC" "${DBENV[@]}" KAFKA_BOOTSTRAP_SERVERS="$KAFKA" NOTIFICATION_API_ENABLED=false NOTIFICATION_ROUTER_ENABLED=false NOTIFICATION_RELAY_ENABLED=true \
  NOTIFICATION_RELAY_POSTGRES_PASSWORD="$NOTIFICATION_RELAY_PASSWORD" NOTIFICATIONS_TOPIC_PARTITIONS=$PARTITIONS NOTIFICATIONS_TOPIC_REPLICATION_FACTOR=1
sleep 5
alive relay || log "WARNING: the relay is not running (logs/relay.log)"
early=$(q "SELECT count(*) FROM notification_outbox WHERE published_at IS NOT NULL AND seq IN ($OB83)")
wl=$(wc -l < "$LOGS/worker.log"); rl=$(wc -l < "$LOGS/relay.log")
log "stopping the broker: $KAFKA_STOP_CMD"
T0=$(date +%s)
eval "$KAFKA_STOP_CMD" > "$WORK/kafka-stop.log" 2>&1; src=$?
# Outage confirmation: the advertised listener must be unreachable from here.
if timeout 15 "$K" kafka-check "$KAFKA" > "$WORK/kafka-check-during-outage.txt" 2>&1; then OUTAGE=0; else OUTAGE=1; fi
echo "stop exit $src; broker reachable after the stop: $([ "$OUTAGE" = 1 ] && echo no || echo YES); confirmed $(( $(date +%s) - T0 ))s after the stop began" >> "$WORK/kafka-check-during-outage.txt"
q "UPDATE notification_outbox SET available_at = now() WHERE seq IN ($OB83)" > /dev/null
n=(); r=PASS
[ "$src" = 0 ] || { r=FAIL; n+=("broker stop failed (exit $src)"); }
[ "$early" = 0 ] || { r=FAIL; n+=("$early rows published before the outage began"); }
c_att=FAIL c_rel=FAIL c_wrk=FAIL
for ((i = 0; i < 120; i++)); do
  [ "$(q "SELECT count(*) FROM notification_outbox WHERE published_at IS NULL AND attempts >= 1")" -ge 1 ] 2>/dev/null && c_att=PASS
  tail -n +$((rl + 1)) "$LOGS/relay.log" | grep '"event":"transient_failure"' | grep -q '"stage":"publish"' && c_rel=PASS
  tail -n +$((wl + 1)) "$LOGS/worker.log" | grep '"event":"transient_failure"' | grep -q '"stage":"fetch"' && c_wrk=PASS
  [ "$c_att$c_rel$c_wrk" = PASSPASSPASS ] && break
  [ $(( $(date +%s) - T0 )) -ge 60 ] && break
  sleep 0.5
done
pub_down=$(q "SELECT count(*) FROM notification_outbox WHERE published_at IS NOT NULL AND seq IN ($OB83)")
tsec=$(( $(date +%s) - T0 ))
[ "$c_att" = PASS ] && n+=("attempts >= 1 on pending rows") || { r=FAIL; n+=("no attempt recorded on pending rows within 60 s"); }
[ "$c_rel" = PASS ] && n+=("relay transient_failure stage:publish logged") || { r=FAIL; n+=("no relay transient_failure stage:publish within 60 s"); }
[ "$c_wrk" = PASS ] && n+=("worker fetch transient_failure logged") || { r=FAIL; n+=("no worker transient_failure stage:fetch within 60 s"); }
[ "$pub_down" = 0 ] && n+=("no row published while the broker was down") || { r=FAIL; n+=("$pub_down rows published while the broker was down"); }
if [ "$OUTAGE" = 1 ]; then
  check 83.2 "$r" "broker confirmed unreachable after the stop; $(printf '%s; ' "${n[@]}" | sed 's/; $//') (observed for ${tsec}s after the stop)"
else
  check 83.2 "NOT RUN" "the broker was still reachable after the stop request (stop exit $src): the outage did not happen, so it is not reported as one"
fi
log "starting the broker: $KAFKA_START_CMD"
eval "$KAFKA_START_CMD" > "$WORK/kafka-start.log" 2>&1; sst=$?
n=(); r=PASS
[ "$sst" = 0 ] || { r=FAIL; n+=("broker start failed (exit $sst)"); }
waitfor 180 "every outbox row published" qeq "SELECT count(*) FROM notification_outbox WHERE published_at IS NULL" 0 || { r=FAIL; n+=("$(q "SELECT count(*) FROM notification_outbox WHERE published_at IS NULL") unpublished"); }
waitfor 180 "every dispatch delivered" qeq "SELECT count(*) FROM notification_dispatches WHERE status <> 'delivered'" 0 || { r=FAIL; n+=("$(q "SELECT count(*) FROM notification_dispatches WHERE status <> 'delivered'") not delivered"); }
waitfor 120 "lags 0" bash -c "[ \"\$('$NS' group-lag '$KAFKA' notification-dispatch notifications.dispatch)\" = lag=0 ] && [ \"\$('$NS' group-lag '$KAFKA' notification-router alerts.triggered)\" = lag=0 ]"
l1=$(lag_dispatch); l2=$("$NS" group-lag "$KAFKA" notification-router alerts.triggered)
[ "$l1" = lag=0 ] && [ "$l2" = lag=0 ] || { r=FAIL; n+=("notification-dispatch $l1, notification-router $l2"); }
[ "$r" = PASS ] && n=("within 180 s of the restart: every outbox row published; every dispatch delivered; notification-dispatch $l1; notification-router $l2")
if [ "$OUTAGE" = 1 ]; then check 83.3 "$r" "$(printf '%s; ' "${n[@]}" | sed 's/; $//')"
else check 83.3 "NOT RUN" "no confirmed outage to recover from ($(printf '%s; ' "${n[@]}" | sed 's/; $//'))"; fi
n=(); r=PASS
snapshot_deliveries
qeq "SELECT count(*) FROM notification_quarantine" 0 || { r=FAIL; n+=("notification_quarantine=$(q "SELECT count(*) FROM notification_quarantine")"); }
qeq "SELECT count(*) FROM notification_outbox WHERE quarantined_at IS NOT NULL" 0 || { r=FAIL; n+=("quarantined_at rows"); }
qeq "SELECT count(*) FROM notification_dispatches WHERE status IN ('failed_permanent','dead_lettered')" 0 || { r=FAIL; n+=("failed_permanent/dead_lettered rows"); }
for d in $NEW83; do c=$(deliveries "$d"); [ "$c" = 1 ] || { r=FAIL; n+=("$d delivered $c times"); }; done
[ "$(wc -w <<<"$NEW83")" = 8 ] || { r=FAIL; n+=("$(wc -w <<<"$NEW83") outage dispatches, want 8"); }
[ "$r" = PASS ] && n=("0 notification_quarantine rows; 0 quarantined_at; 0 failed_permanent / dead_lettered; exactly one delivery per notification id for the 8 outage dispatches")
check 83.4 "$r" "$(printf '%s; ' "${n[@]}" | sed 's/; $//')"

# ============================== S-1 .. S-6 (supplementary) ========================
log "supplementary checks S-1 to S-6 (never part of a PASS)"
reqs /hook-b "$PRIV/secret-b" > "$WORK/receiver-hook-b-before-s4.txt"
bn=$(grep " test=false " "$WORK/receiver-hook-b-before-s4.txt" | grep -c '^req ')
st=$(api crossAB "$APORT" POST "/v1/notification-channels/$CH_WB/verify" ownerA)
if [ "$S1_VERIFY" = 200 ] && [ "$bn" = 0 ] && [ "$st" = 404 ] && qeq "SELECT count(*) FROM notification_dispatches WHERE notification_channel_id = '$CH_WB'" 0; then
  check S-1 PASS "tenant B's verified webhook channel received none of tenant A's $(q "SELECT count(*) FROM alerts WHERE tenant_id = '$TA'") alerts (0 dispatches, 0 requests); tenant A verifying tenant B's channel -> 404"
else check S-1 FAIL "tenant B verify=$S1_VERIFY; tenant A deliveries to B=$bn; cross-tenant verify -> $st"; fi

st=$(api createU "$APORT" POST /v1/notification-channels ownerC "{\"type\":\"webhook\",\"config\":{\"url\":\"https://127.0.0.1:$UPORT/hook-u\"}}")
CH_U=$(jget createU id); printf '%s' "$(jget createU signing_secret)" > "$PRIV/secret-values/NS20_WEBHOOK_SECRET_U"
st2=$(api verifyU "$APORT" POST "/v1/notification-channels/$CH_U/verify" ownerC)
un=$(grep -c . "$PRIV/untrusted-requests.jsonl" 2>/dev/null || true)
if [ "$st" = 201 ] && [ "$st2" = 422 ] && [ "$(jget verifyU reason)" = unreachable_or_blocked ] && [ "${un:-0}" = 0 ]; then
  check S-2 PASS "receiver with a certificate from an unknown CA: verify -> 422 unreachable_or_blocked; no request logged by that receiver"
else check S-2 FAIL "create $st; verify $st2 reason=$(jget verifyU reason); requests logged=${un:-0}"; fi

start api-noverride "$NSVC" "${DBENV[@]}" KAFKA_BOOTSTRAP_SERVERS="$KAFKA" NOTIFICATION_API_ENABLED=true NOTIFICATION_ROUTER_ENABLED=false NOTIFICATION_RELAY_ENABLED=false \
  "${KEYENV[@]}" "${SMTPENV[@]}" NOTIFICATION_WEBHOOK_ALLOWED_PORTS="$RPORT" "${OIDCENV[@]}" "${TRUSTENV[@]}" PORT="$A2PORT"
waitfor 30 "second API (no override)" bash -c "curl -s --noproxy '*' -o /dev/null -w '%{http_code}' http://127.0.0.1:$A2PORT/v1/notification-channels -X POST | grep -q 401"
before3=$(grep -c '"path":"/hook-s3"' "$PRIV/requests.jsonl" || true)
st=$(api createS3 "$A2PORT" POST /v1/notification-channels ownerC "{\"type\":\"webhook\",\"config\":{\"url\":\"https://localhost:$RPORT/hook-s3\"}}")
CH_S3=$(jget createS3 id); printf '%s' "$(jget createS3 signing_secret)" > "$PRIV/secret-values/NS20_WEBHOOK_SECRET_S3"
st2=$(api verifyS3 "$A2PORT" POST "/v1/notification-channels/$CH_S3/verify" ownerC)
after3=$(grep -c '"path":"/hook-s3"' "$PRIV/requests.jsonl" || true)
if [ "$st" = 201 ] && [ "$st2" = 422 ] && [ "$(jget verifyS3 reason)" = unreachable_or_blocked ] && [ "$before3" = "$after3" ]; then
  check S-3 PASS "API without the egress override (no FDDP_ENVIRONMENT=test): https://localhost:<port>/ verify -> 422 unreachable_or_blocked; no request reached the receiver"
else check S-3 FAIL "create $st; verify $st2 reason=$(jget verifyS3 reason); requests before/after=$before3/$after3"; fi
stop_term api-noverride

echo '{"delay_ms":0,"plans":{"/hook-b":[503]}}' > "$PRIV/receiver-control.json"
alerts_for "$TB" s4
waitfor "$WAIT" "tenant B dispatch" qeq "SELECT count(*) FROM notification_dispatches WHERE tenant_id = '$TB'" 1
DB4=$(q "SELECT id FROM notification_dispatches WHERE tenant_id = '$TB'")
s4mid=FAIL
waitfor "$WAIT" "S-4 retry scheduled" qeq "SELECT (status = 'pending' AND attempts = 1 AND next_attempt_at IS NOT NULL AND last_result_code = 'http_5xx')::text FROM notification_dispatches WHERE id = '$DB4'" true && \
  qeq "SELECT count(*) FROM notification_outbox WHERE notification_id = '$DB4' AND attempt_number = 2" 1 && s4mid=PASS
waitfor $((WAIT + 60)) "S-4 delivered on attempt 2" qeq "SELECT status FROM notification_dispatches WHERE id = '$DB4'" delivered
reqs /hook-b "$PRIV/secret-b" > "$WORK/receiver-hook-b.txt"
s4=$(grep " test=false " "$WORK/receiver-hook-b.txt" | sed -n 's/.* status=\([0-9]*\) .* attempt=\([0-9]*\) .*/\2:\1/p' | tr '\n' ' ')
if [ "$s4mid" = PASS ] && [ "$s4" = "1:503 2:200 " ] && qeq "SELECT status FROM notification_dispatches WHERE id = '$DB4'" delivered; then
  check S-4 PASS "attempt 1 -> 503: pending, attempts 1, next_attempt_at set, attempt-2 outbox row; attempt 2 -> 200: delivered (real-broker retry path)"
else check S-4 FAIL "intermediate state $s4mid; attempts:status = ${s4:-none}; final $(q "SELECT status||'/'||attempts FROM notification_dispatches WHERE id = '$DB4'")"; fi
echo '{"delay_ms":0,"plans":{}}' > "$PRIV/receiver-control.json"

q "SELECT resource_id||'|'||action||'|'||encode(payload, 'escape')||'|'||summary FROM audit_outbox WHERE resource_type = 'notification_channel'" > "$PRIV/audit-rows.txt"
n=(); r=PASS
for c in "$CH_WA:2" "$CH_EA:2" "$CH_WB:2" "$CH_U:1" "$CH_S3:1"; do
  ch=${c%%:*}; cr=$(grep -c "^$ch|notification_channel.created|" "$PRIV/audit-rows.txt"); vr=$(grep -c "^$ch|notification_channel.verified|" "$PRIV/audit-rows.txt")
  want_v=$(( ${c##*:} - 1 ))
  [ "$cr" = 1 ] && [ "$vr" = "$want_v" ] || { r=FAIL; n+=("channel ${ch:0:8}: created=$cr verified=$vr (want 1/$want_v)"); }
done
for pat in "https://" "127.0.0.1" "localhost" "tenant-a.test" "whsec_" "hook-"; do grep -qF -- "$pat" "$PRIV/audit-rows.txt" && { r=FAIL; n+=("audit rows contain '$pat'"); }; done
[ -n "$CODE" ] && grep -qF -- "$CODE" "$PRIV/audit-rows.txt" && { r=FAIL; n+=("audit rows contain the code"); }
[ "$r" = PASS ] && n=("audit_outbox: exactly one notification_channel.created per channel (5) and one .verified per verified channel (3); no URL, host, recipient, secret or code in any row (delivery to MinIO not checked: AE-79 domain)")
check S-5 "$r" "$(printf '%s; ' "${n[@]}" | sed 's/; $//')"

# S-6 log scan: every captured service log, for every per-run secret and identifier class.
q "SELECT encode(secret_ciphertext, 'hex') FROM notification_channels WHERE secret_ciphertext IS NOT NULL" > "$PRIV/ciphertexts.txt"
q "SELECT encode(secret_ciphertext, 'base64') FROM notification_channels WHERE secret_ciphertext IS NOT NULL" >> "$PRIV/ciphertexts.txt"
: > "$PRIV/scan-patterns.txt"
for f in "$PRIV"/secret-values/*; do [ -s "$f" ] && { cat "$f"; echo; } >> "$PRIV/scan-patterns.txt"; done
for v in "$APP_PASSWORD" "$ALERT_RELAY_PASSWORD" "$NOTIFICATION_RELAY_PASSWORD" "$POSTGRES_ADMIN_PASSWORD"; do echo "$v" >> "$PRIV/scan-patterns.txt"; done
cat "$PRIV/ciphertexts.txt" >> "$PRIV/scan-patterns.txt"
printf '%s\n' "https://" "127.0.0.1:$RPORT" "localhost:$RPORT" "127.0.0.1:$UPORT" "/hook-" "tenant-a.test" "-----BEGIN" "Bearer " "password=" "$(printf '%s' "$KEYRING" | cut -d: -f2)" >> "$PRIV/scan-patterns.txt"
sed -i '/^$/d' "$PRIV/scan-patterns.txt"
SVC_LOGS=$(for f in "$LOGS"/*.log; do case "${f##*/}" in oidc.log|receiver.log|untrusted-receiver.log) ;; *) echo "$f" ;; esac; done)
hits=$(grep -lF -f "$PRIV/scan-patterns.txt" $SVC_LOGS 2>/dev/null | xargs -r -n1 basename | tr '\n' ' ')
if [ -z "$hits" ]; then
  check S-6 PASS "$(wc -l < "$PRIV/scan-patterns.txt") patterns (per-run secrets, tokens, keyring key, code, ciphertexts, recipients full and masked, webhook URLs/hosts, the receiver's response body, credential markers) found in none of $(wc -w <<<"$SVC_LOGS") service logs"
else check S-6 FAIL "a sensitive pattern (not shown) appears in: $hits"; fi

# 84.4 certificate trust (proven by S-2)
n=(); r=PASS
for p in api worker; do
  envl=$(grep "^$p:" "$WORK/env-names.txt" | head -1)
  [[ " $envl " == *" SSL_CERT_FILE "* && " $envl " == *" SSL_CERT_DIR "* ]] || { r=FAIL; n+=("$p lacks SSL_CERT_FILE/SSL_CERT_DIR"); }
done
[ "$(ls "$TRUST")" = ca.crt ] || { r=FAIL; n+=("trust directory holds more than the kit CA"); }
s2="${CK_STATUS[S-2]:-NOT RUN}"
if [ "$s2" != PASS ]; then n+=("S-2 $s2"); if [ "$r" = PASS ]; then if [ "$s2" = FAIL ]; then r=FAIL; else r="NOT RUN"; fi; fi; fi
[ "$r" = PASS ] && n=("API and worker start with a clean environment (env -i) whose only trust settings are SSL_CERT_FILE and SSL_CERT_DIR = the kit CA alone; S-2 PASS")
check 84.4 "$r" "$(printf '%s; ' "${n[@]}" | sed 's/; $//')"

# final snapshots for the evidence (counts only; no bodies, no recipients)
q "SELECT channel_type||' '||status||' '||coalesce(last_result_code,'-')||' '||count(*) FROM notification_dispatches GROUP BY 1 ORDER BY 1" > "$WORK/db-dispatch-status.txt" 2>&1
q "SELECT 'outbox rows='||count(*)||' published='||count(published_at)||' quarantined='||count(quarantined_at)||' max_attempts='||coalesce(max(attempts),0) FROM notification_outbox" > "$WORK/db-outbox.txt" 2>&1
q "SELECT 'quarantine rows='||count(*) FROM notification_quarantine" >> "$WORK/db-outbox.txt" 2>&1
for t in alerts.triggered notifications.dispatch drift.metrics.computed; do echo "$t $("$NS" topic-describe "$KAFKA" "$t")"; done > "$WORK/topics-after.txt"
for g in "notification-router alerts.triggered" "notification-dispatch notifications.dispatch" "alert-engine drift.metrics.computed"; do echo "$g $("$NS" group-lag "$KAFKA" $g)"; done > "$WORK/lags-after.txt"
reqs '*' - | sed 's/ body_sha256=.*//' > "$WORK/receiver-requests.txt"
"$NS" mailpit-export "$MP_API" "$PRIV/mail-final.jsonl" > /dev/null && "$NS" mail-report "$PRIV/mail-final.jsonl" > "$WORK/mailpit-messages.txt"
log "kit finished"
exit 0
