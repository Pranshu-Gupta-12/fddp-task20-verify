#!/usr/bin/env bash
#
# verify-notification-real-infra.sh — Task 20 real-infrastructure criteria
# NS-81 to NS-85 (and the supplementary, never-gating checks S-1 to S-6),
# and, since r13, the Task 21 Tier R criteria SP-35 to SP-37 plus the kit's
# SP-38 isolation checks (reported separately; never part of NS-86),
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
#   "SP-3x PASS|FAIL|NOT RUN — <notes>"  (r13, Task 21 Tier R, after a "# Task 21" line)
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
#            MODE_LABEL, KEEP_DB (0), VERSIONS_FILE (the launcher's
#            versions.txt, read by SP-38's isolation check 38.1).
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
PVPORT=18446  # r13: Slack and PagerDuty contract receiver (Task 21 Tier R)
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
  echo "# Task 21 Tier R (r13; reported separately; never part of NS-86; the SP-38 gate is computed in the SUMMARY):" >> "$RES"
  crit SP-35 35.1 35.2 35.3 35.4
  crit SP-36 36.1 36.2 36.3
  crit SP-37 37.1 37.2 37.3
  crit SP-38i 38.1 38.2 38.3 38.4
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
qge() { [ "$(q "$1")" -ge "$2" ]; }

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
TA=$(id tenant-a) TB=$(id tenant-b) TC=$(id tenant-c) TD=$(id tenant-d)  # r13: tenant D is Task 21's (SP-35 to SP-38)
for t in "$TA:a" "$TB:b" "$TC:c" "$TD:d"; do
  q "INSERT INTO tenants (id, name, tier, region) VALUES ('${t%%:*}', 'nskit-${t##*:}', 'standard', 'us-east-1')" || b0_fail "seed tenants"
done
env -i PATH=/usr/bin:/bin "$NS" oidc "127.0.0.1:$OPORT" "http://127.0.0.1:$OPORT" "$CLIENT_ID" "$PRIV/tokens" \
  "ownerA:$TA:owner" "ownerB:$TB:owner" "ownerC:$TC:owner" "ownerD:$TD:owner" > "$LOGS/oidc.log" 2>&1 &
PID[oidc]=$!
waitfor 20 "OIDC tokens" test -s "$PRIV/tokens/ownerD" || b0_fail "OIDC issuer did not start"
for n in ownerA ownerB ownerC ownerD; do printf 'Authorization: Bearer %s\n' "$(cat "$PRIV/tokens/$n")" > "$PRIV/tokens/$n.hdr"; cp "$PRIV/tokens/$n" "$PRIV/secret-values/NS20_TOKEN_$n"; done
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
  for want in to_count=1 cc_count=0 "to_sha256=$RSHA" "from_sha256=$FSHA" ctype=text/plain\;charset=utf-8 auto=auto-generated names_model=true internal_numbers=0 "subject=Feature_Drift:_${sev}_alert"; do
    [[ " $L " == *" $want "* ]] || { r=FAIL; n+=("$did: not ${want%%=*}=expected"); }
  done
  [ "$dst|$dcode" = "delivered|smtp_2xx" ] || { r=FAIL; n+=("$did: $dst/$dcode"); }
done < <(disp "tenant_id = '$TA'")
[ "$k" = 3 ] || { r=FAIL; n+=("$k email dispatches, want 3"); }
[ "$r" = PASS ] && n=("3 email dispatches: exactly one message each; one To; From = SMTP_FROM; Subject Feature Drift: <Severity> alert; Message-ID <notification_id@$MID_DOMAIN>; text/plain; charset=utf-8; Auto-Submitted: auto-generated; body names the model, the version and the input, and holds no internal number; delivered/smtp_2xx")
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
waitfor "$WAIT" "8 dispatches delivered after restart" qeq "SELECT count(*) FROM notification_dispatches WHERE status <> 'delivered'" 0 || r=FAIL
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
if waitfor 90 "a dispatch in flight" qge "SELECT count(*) FROM notification_dispatches WHERE status = 'in_flight'" 1; then
  stop_kill worker
  D=$(q "SELECT id FROM notification_dispatches WHERE status = 'in_flight' ORDER BY id")
  echo '{"delay_ms":0,"plans":{}}' > "$PRIV/receiver-control.json"
  echo "$D" > "$WORK/ns82-inflight-at-kill.txt"
  mv "$LOGS/worker.log" "$LOGS/worker-2.log"
  start worker "$WRK" "${WENV[@]}"
  n=(); r=PASS
  waitfor $((WAIT + 60)) "every dispatch delivered after the crash" qeq "SELECT count(*) FROM notification_dispatches WHERE status <> 'delivered'" 0 \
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

# ============================== Task 21 Tier R: SP-35 to SP-38 (r13) ================
# Task 21 (ADR-0011): Slack and PagerDuty channels on the same real Kafka and
# PostgreSQL. It runs after every Task 20 check above, on its own tenant D,
# so no NS-8x or S-x count changes. The results are reported separately and
# are never part of NS-86; the SP-38 gate itself (SP-35 to SP-37 PASS, NS-86
# PASS, these isolation checks) is computed by summarize.py. The contract
# receiver is a loopback TLS server that emulates FDDP's reading of the
# provider documentation (ADR-0011): it is never Slack or PagerDuty, and
# nothing here is provider verification (SP-X stays BLOCKED).
T21IDS="35.1 35.2 35.3 35.4 36.1 36.2 36.3 37.1 37.2 37.3 38.1 38.2 38.3 38.4"
t21_skip() { local i; for i in $T21IDS; do [ -n "${CK_STATUS[$i]+x}" ] || check "$i" "NOT RUN" "$1"; done; }
hex() { head -c "$1" /dev/urandom | od -An -tx1 | tr -d ' \n'; }
PCTL="$PRIV/provider-control.json" PREQ="$PRIV/provider-requests.jsonl"
t21_report() { # per-request lines (no secret: the routing key is compared, the Slack URL path never shown)
  q "SELECT d.id||' '||d.alert_id||' '||coalesce(a.severity,'-') FROM notification_dispatches d JOIN alerts a ON a.id = d.alert_id WHERE d.tenant_id = '$TD'" > "$PRIV/t21-expect.txt"
  "$NS" provider-report "$PREQ" slack "$PRIV/t21-expect.txt" "$PRIV/t21-sentinels.txt" - > "$WORK/t21-slack-requests.txt"
  "$NS" provider-report "$PREQ" pagerduty "$PRIV/t21-expect.txt" "$PRIV/t21-sentinels.txt" "$PRIV/routing-key-d" > "$WORK/t21-pagerduty-requests.txt"
}
preq() { grep -h "^req kind=\(slack\|pagerduty\) .* nid=$1 " "$WORK/t21-slack-requests.txt" "$WORK/t21-pagerduty-requests.txt"; }
t21_content_ok() { # <request line> <type>: every content and transport check of SP-35
  local L=" $1 " want
  for want in no_link=true sentinels=0 known=true shape_ok=true ua=FDDP-Notifications/1 ctype=application/json; do [[ "$L" == *" $want "* ]] || return 1; done
  [[ "$L" =~ \ tls=TLS1\.[23]\  ]] || return 1
  if [ "$2" = slack ]; then [[ "$L" == *" text_ok=true "* ]]; else [[ "$L" == *" fields_ok=true "* && "$L" == *" routing_key_ok=true "* ]]; fi
}
t21_inflight() { [ "$(grep -c '"kind":"pagerduty"' "$PREQ")" -gt "$npd0" ] && qeq "SELECT status FROM notification_dispatches WHERE id = '$PD361'" in_flight; }

t21() {
  local r n st st2 st3 st4 ck uh x d c L typ p rc wl rl i
  echo '{"delay_ms":0,"plans":{}}' > "$PCTL"
  env -i PATH=/usr/bin:/bin "$NS" provider-receiver "127.0.0.1:$PVPORT" "$PRIV/pki/receiver.crt" "$PRIV/pki/receiver.key" "$PREQ" "$PCTL" > "$LOGS/provider-receiver.log" 2>&1 &
  PID[provider]=$!
  env -i PATH=/usr/bin:/bin "$NS" conn-watch "$WORK/t21-connections.txt" "$PGH" "${KAFKA%%:*}" "$MP_HOST" > "$LOGS/conn-watch.log" 2>&1 &
  PID[connwatch]=$!
  waitfor 20 "provider contract receiver" grep -q listening "$LOGS/provider-receiver.log" || { T21WHY="the contract receiver did not start"; return 1; }
  # Every FDDP process of this phase runs with FDDP_ENVIRONMENT=test (SP-38): the
  # long-running Task 20 processes are replaced by t21-* instances; the API
  # already has it (TESTEGRESS). The worker also gets the loopback PagerDuty URL.
  for p in relay router ae-relay ae-evaluator worker; do [ -n "${PID[$p]+x}" ] && stop_term "$p"; done
  T21E=(FDDP_ENVIRONMENT=test)
  PDURL="https://127.0.0.1:$PVPORT/v2/enqueue"
  T21W=("${WENV[@]}" PAGERDUTY_EVENTS_URL="$PDURL")
  start t21-relay "$NSVC" "${DBENV[@]}" KAFKA_BOOTSTRAP_SERVERS="$KAFKA" NOTIFICATION_API_ENABLED=false NOTIFICATION_ROUTER_ENABLED=false NOTIFICATION_RELAY_ENABLED=true \
    NOTIFICATION_RELAY_POSTGRES_PASSWORD="$NOTIFICATION_RELAY_PASSWORD" NOTIFICATIONS_TOPIC_PARTITIONS=$PARTITIONS NOTIFICATIONS_TOPIC_REPLICATION_FACTOR=1 "${T21E[@]}"
  start t21-ae-relay "$AE" "${AEENV[@]}" ALERT_ENGINE_EVALUATOR_ENABLED=false ALERT_ENGINE_RELAY_ENABLED=true "${T21E[@]}"
  start t21-ae-evaluator "$AE" "${AEENV[@]}" ALERT_ENGINE_EVALUATOR_ENABLED=true ALERT_ENGINE_RELAY_ENABLED=false "${T21E[@]}"
  start t21-router "$NSVC" "${DBENV[@]}" KAFKA_BOOTSTRAP_SERVERS="$KAFKA" NOTIFICATION_API_ENABLED=false NOTIFICATION_ROUTER_ENABLED=true NOTIFICATION_RELAY_ENABLED=false "${T21E[@]}"
  start t21-worker "$WRK" "${T21W[@]}"
  sleep 5
  for p in t21-relay t21-ae-relay t21-ae-evaluator t21-router t21-worker api; do alive "$p" || { T21WHY="process $p is not running (logs/$p.log)"; return 1; }; done

  # Per-run credentials (tmpfs only; redacted from the evidence by the runner).
  SLACK_PATH="/services/T$(hex 6)/B$(hex 6)/$(hex 12)"
  SLACK_URL="https://127.0.0.1:$PVPORT$SLACK_PATH"
  RK_D="$(hex 16)"  # 32 printable ASCII characters (OD-13 A)
  printf '%s' "$SLACK_URL" > "$PRIV/secret-values/NS20_SLACK_URL_D"
  printf '%s' "$SLACK_PATH" > "$PRIV/secret-values/NS20_SLACK_PATH_D"
  printf '%s' "$RK_D" > "$PRIV/secret-values/NS20_ROUTING_KEY_D"; printf '%s' "$RK_D" > "$PRIV/routing-key-d"

  # Sentinels (SP-15 / SP-35): unique values in every other alert and rule field.
  SN=$(hex 6)
  S_FEAT="sntl_feat_$SN" S_MODEL="sntl-model-$SN" S_VER="sntl-ver-$SN" S_THR=0.0314159 S_OBS=7.654321
  printf '%s\n' "$S_FEAT" "$S_MODEL" "$S_VER" "$SN" "$S_THR" "$S_OBS" psi nskit "$TD" > "$PRIV/t21-sentinels.txt"
  BASELINE_D="{\"format_version\":1,\"features\":{\"$S_FEAT\":{\"feature_type\":\"numeric\",\"bin_edges\":[0,18,40,65],\"counts\":[2,30,40,25,3]}}}"
  t21_rule() { # <tag> -> "<version>|<rule>" for tenant D
    local m v rr; m=$(id "m-$1") v=$(id "v-$1") rr=$(id "r-$1")
    q "INSERT INTO models (id, tenant_id, name) VALUES ('$m', '$TD', '$S_MODEL-$1');
       INSERT INTO model_versions (id, model_id, tenant_id, version_label, feature_schema, status) VALUES ('$v', '$m', '$TD', '$S_VER-$1', '{\"$S_FEAT\":\"number\"}', 'active');
       INSERT INTO baselines (model_version_id, tenant_id, type, reference_pointer, computed_stats) VALUES ('$v', '$TD', 'static', 's3://nskit', '$BASELINE_D');
       INSERT INTO alert_rules (id, model_version_id, tenant_id, feature_name, metric_type, threshold, comparison, enabled) VALUES ('$rr', '$v', '$TD', '$S_FEAT', 'psi', $S_THR, 'gte', true);" >/dev/null || return 1
    printf '%s\n' "$m" "$v" "$rr" >> "$PRIV/t21-sentinels.txt"
    echo "$v|$rr"
  }
  t21_alerts() { local tag xx; for tag in "$@"; do xx=$(t21_rule "$tag") || return 1; "$K" produce-measurements "$KAFKA" "$TD" "${xx%%|*}" "$W0" 1 "$S_FEAT" psi "$S_OBS" > /dev/null || return 1; done; }
  t21_new() { q "SELECT id FROM notification_dispatches WHERE tenant_id = '$TD' AND created_at > '$1' ORDER BY id"; }

  # ---------------- SP-35 ----------------
  log "SP-35: Slack and PagerDuty channels end to end on real Kafka and PostgreSQL"
  st=$(api createSD "$APORT" POST /v1/notification-channels ownerD "{\"type\":\"slack\",\"config\":{\"webhook_url\":\"$SLACK_URL\"}}")
  CH_SD=$(jget createSD id); ck=$("$NS" json-keys "$PRIV/api/createSD.body" config 2>/dev/null); uh=$(jget createSD config.url_host)
  st2=$(api verifySD "$APORT" POST "/v1/notification-channels/$CH_SD/verify" ownerD '{"send_test_message":true}')
  : > "$PRIV/t21-expect.txt"; : > "$PRIV/t21-sentinels-empty.txt"
  "$NS" provider-report "$PREQ" slack "$PRIV/t21-expect.txt" "$PRIV/t21-sentinels-empty.txt" - > "$WORK/t21-slack-verify.txt"
  n=(); r=PASS
  [ "$st" = 201 ] && isuuid "$CH_SD" && n+=("create 201") || { r=FAIL; n+=("create status $st"); }
  [ "$ck" = url_host ] && [ "$uh" = 127.0.0.1 ] && n+=("config = {url_host: 127.0.0.1} (the URL is never returned)") || { r=FAIL; n+=("config keys {$ck} url_host=$uh"); }
  [ -z "$(jget createSD signing_secret)" ] || { r=FAIL; n+=("a signing_secret was returned"); }
  [ "$st2" = 200 ] && [ "$(jget verifySD verified)" = true ] && [ "$(jget verifySD verification_basis)" = slack_test_message ] \
    && n+=("send_test_message -> 200 verified, verification_basis slack_test_message") || { r=FAIL; n+=("verify $st2 verified=$(jget verifySD verified) basis=$(jget verifySD verification_basis)"); }
  c=$(grep -c '^req kind=slack-verify ' "$WORK/t21-slack-verify.txt"); L=$(grep '^req kind=slack-verify ' "$WORK/t21-slack-verify.txt" | head -1)
  [ "$c" = 1 ] && [[ " $L " == *" shape_ok=true "* && " $L " == *" no_link=true "* ]] && [[ "$L" =~ \ tls=TLS1\.[23]\  ]] \
    && n+=("exactly one request at the contract receiver: the fixed §8.2 test text, body {text} only, TLS 1.2+") || { r=FAIL; n+=("$c verification requests at the receiver"); }
  [ "$(grep -c '^req kind=slack ' "$WORK/t21-slack-verify.txt")" = 0 ] || { r=FAIL; n+=("a delivery request during verification"); }
  qeq "SELECT (secret_ciphertext IS NOT NULL AND secret_key_id IS NOT NULL AND verified_at IS NOT NULL AND config::text NOT LIKE '%/services/%' AND config::text NOT LIKE '%webhook_url%')::text FROM notification_channels WHERE id = '$CH_SD'" true \
    && n+=("URL sealed (ciphertext + key id), not in config; verified_at set") || { r=FAIL; n+=("credential storage or verified_at wrong"); }
  check 35.1 "$r" "$(printf '%s; ' "${n[@]}" | sed 's/; $//')"

  st3=$(api createPD "$APORT" POST /v1/notification-channels ownerD "{\"type\":\"pagerduty\",\"config\":{\"routing_key\":\"$RK_D\"}}")
  CH_PD=$(jget createPD id); ck=$("$NS" json-keys "$PRIV/api/createPD.body" config 2>/dev/null)
  st4=$(api verifyPD "$APORT" POST "/v1/notification-channels/$CH_PD/verify" ownerD '{"administrative_confirmation":true}')
  n=(); r=PASS
  [ "$st3" = 201 ] && isuuid "$CH_PD" && n+=("create 201") || { r=FAIL; n+=("create status $st3"); }
  [ "$ck" = integration ] && [ "$(jget createPD config.integration)" = events_v2 ] && n+=("config = {integration: events_v2}") || { r=FAIL; n+=("config keys {$ck}"); }
  [ "$st4" = 200 ] && [ "$(jget verifyPD verified)" = true ] && [ "$(jget verifyPD verification_basis)" = administrative_confirmation ] \
    && n+=("administrative_confirmation -> 200 verified, verification_basis administrative_confirmation") || { r=FAIL; n+=("verify $st4 verified=$(jget verifyPD verified) basis=$(jget verifyPD verification_basis)"); }
  [ "$(grep -c '"kind":"pagerduty"' "$PREQ" 2>/dev/null || true)" = 0 ] && n+=("0 requests to the PagerDuty contract receiver (nothing is sent on verification)") || { r=FAIL; n+=("PagerDuty requests during verification"); }
  qeq "SELECT (secret_ciphertext IS NOT NULL AND secret_key_id IS NOT NULL AND verified_at IS NOT NULL AND config::text NOT LIKE '%routing_key%')::text FROM notification_channels WHERE id = '$CH_PD'" true \
    && n+=("routing key sealed (ciphertext + key id), no routing_key in config; verified_at set") || { r=FAIL; n+=("credential storage or verified_at wrong"); }
  check 35.2 "$r" "$(printf '%s; ' "${n[@]}" | sed 's/; $//')"

  T35=$(q "SELECT clock_timestamp()")
  t21_alerts e1 || { T21WHY="seeding or producing the SP-35 alert failed"; return 1; }
  n=(); r=PASS
  waitfor "$WAIT" "2 dispatches for tenant D" qeq "SELECT count(*) FROM notification_dispatches WHERE tenant_id = '$TD' AND created_at > '$T35'" 2 || r=FAIL
  waitfor "$WAIT" "both delivered" qeq "SELECT count(*) FROM notification_dispatches WHERE tenant_id = '$TD' AND created_at > '$T35' AND status = 'delivered'" 2 || r=FAIL
  t21_report
  N35=$(t21_new "$T35")
  qeq "SELECT string_agg(channel_type||':'||notification_channel_id, ',' ORDER BY channel_type) FROM notification_dispatches WHERE tenant_id = '$TD' AND created_at > '$T35'" "pagerduty:$CH_PD,slack:$CH_SD" \
    || { r=FAIL; n+=("dispatches are not exactly one Slack and one PagerDuty for tenant D's two channels"); }
  for d in $N35; do
    typ=$(q "SELECT channel_type FROM notification_dispatches WHERE id = '$d'")
    c=$(preq "$d" | grep -c .); L=$(preq "$d" | head -1)
    [ "$c" = 1 ] || { r=FAIL; n+=("$typ $d: $c requests"); continue; }
    t21_content_ok "$L" "$typ" || { r=FAIL; n+=("$typ $d: content check failed ($(sed 's/^req //; s/ received=[^ ]*//' <<<"$L"))"); }
    qeq "SELECT status||'/'||coalesce(last_result_code,'-')||'/'||attempts FROM notification_dispatches WHERE id = '$d'" "delivered/http_2xx/1" || { r=FAIL; n+=("$typ $d: $(q "SELECT status||'/'||coalesce(last_result_code,'-')||'/'||attempts FROM notification_dispatches WHERE id = '$d'")"); }
  done
  [ "$r" = PASS ] && n=("one real alert -> exactly 1 Slack and 1 PagerDuty dispatch, each delivered on attempt 1 (http_2xx) with exactly 1 request at its contract receiver; Slack text and PagerDuty trigger (routing key, dedup_key, summary, source, severity, custom_details) equal the §8.2 templates; body fields only; 0 sentinels in headers or body; no link; TLS 1.2+; User-Agent FDDP-Notifications/1")
  check 35.3 "$r" "$(printf '%s; ' "${n[@]}" | sed 's/; $//')"

  n=(); r=PASS
  qeq "SELECT count(*) FROM alert_event_outbox WHERE tenant_id = '$TD' AND published_at IS NOT NULL" 1 || { r=FAIL; n+=("tenant D alert events published: $(q "SELECT count(*) FROM alert_event_outbox WHERE tenant_id = '$TD' AND published_at IS NOT NULL")"); }
  qeq "SELECT count(*) FROM notification_outbox WHERE tenant_id = '$TD' AND published_at IS NULL" 0 || { r=FAIL; n+=("unpublished tenant D outbox rows"); }
  "$NS" consume-dispatch "$KAFKA" 60 > "$WORK/t21-dispatch-35.txt"
  # r14: the record's channel type must equal its dispatch's (SLACK / PAGERDUTY, SP-13).
  while read -r x ct; do
    L=$(grep " event_id=$x " "$WORK/t21-dispatch-35.txt" | head -1)
    [ -n "$L" ] || { r=FAIL; n+=("outbox event $x not on notifications.dispatch"); continue; }
    for want in decode_ok=true key_ok=true eid_ok=true ids_only=true "type=$ct"; do [[ " $L " == *" $want "* ]] || { r=FAIL; n+=("event $x: not $want"); }; done
  done < <(q "SELECT o.event_id||' '||d.channel_type FROM notification_outbox o JOIN notification_dispatches d ON d.id = o.notification_id WHERE o.tenant_id = '$TD' ORDER BY o.seq")
  waitfor 60 "router and dispatch lag 0" bash -c "[ \"\$('$NS' group-lag '$KAFKA' notification-router alerts.triggered)\" = lag=0 ] && [ \"\$('$NS' group-lag '$KAFKA' notification-dispatch notifications.dispatch)\" = lag=0 ]"
  l1=$(lag_dispatch); l2=$("$NS" group-lag "$KAFKA" notification-router alerts.triggered)
  [ "$l1" = lag=0 ] && [ "$l2" = lag=0 ] || { r=FAIL; n+=("notification-dispatch $l1, notification-router $l2"); }
  [ "$r" = PASS ] && n=("the alert event went through the real alerts.triggered (published_at set) and both dispatches through the real notifications.dispatch (key, event id, ids-only and channel-type checks: SLACK and PAGERDUTY); notification-router $l2; notification-dispatch $l1")
  check 35.4 "$r" "$(printf '%s; ' "${n[@]}" | sed 's/; $//')"

  # ---------------- SP-36 ----------------
  log "SP-36: crash re-send keeps the dedup_key; 429 + Retry-After then 2xx -> attempt 2"
  echo '{"delay_ms":6000,"plan_id":"sp36-1","plans":{}}' > "$PCTL"
  npd0=$(grep -c '"kind":"pagerduty"' "$PREQ" || true)
  T361=$(q "SELECT clock_timestamp()")
  t21_alerts e2 || { T21WHY="producing the SP-36 crash alert failed"; return 1; }
  waitfor "$WAIT" "2 dispatches for the crash alert" qeq "SELECT count(*) FROM notification_dispatches WHERE tenant_id = '$TD' AND created_at > '$T361'" 2
  PD361=$(q "SELECT id FROM notification_dispatches WHERE tenant_id = '$TD' AND created_at > '$T361' AND channel_type = 'pagerduty'")
  if isuuid "$PD361" && waitfor 90 "the PagerDuty request received while in flight" t21_inflight; then
    stop_kill t21-worker
    echo '{"delay_ms":0,"plan_id":"sp36-1","plans":{}}' > "$PCTL"
    mv "$LOGS/t21-worker.log" "$LOGS/t21-worker-1.log"
    start t21-worker "$WRK" "${T21W[@]}"
    n=(); r=PASS
    waitfor $((WAIT + 60)) "both crash-alert dispatches delivered" qeq "SELECT count(*) FROM notification_dispatches WHERE tenant_id = '$TD' AND created_at > '$T361' AND status = 'delivered'" 2 || { r=FAIL; n+=("not delivered after the crash"); }
    t21_report
    c=$(preq "$PD361" | grep -c .)
    dks=$(preq "$PD361" | sed -n 's/.* dedup_key=\([^ ]*\) .*/\1/p' | sort -u)
    al=$(q "SELECT alert_id FROM notification_dispatches WHERE id = '$PD361'")
    [ "$c" = 2 ] && [ "$dks" = "fddp-alert-$al" ] && n+=("PagerDuty request received, worker SIGKILLed while in flight, re-sent after the claim expired: 2 requests, identical dedup_key fddp-alert-<alert_id> and notification id") \
      || { r=FAIL; n+=("PagerDuty requests for the in-flight dispatch: $c; dedup_keys: $(tr '\n' ' ' <<<"$dks")"); }
    while read -r L; do t21_content_ok "$L" pagerduty || { r=FAIL; n+=("a re-sent PagerDuty request fails the content check"); }; done < <(preq "$PD361")
    SL361=$(q "SELECT id FROM notification_dispatches WHERE tenant_id = '$TD' AND created_at > '$T361' AND channel_type = 'slack'")
    c=$(preq "$SL361" | grep -c .); [ "$c" -ge 1 ] && [ "$c" -le 2 ] && n+=("the Slack dispatch of the same alert: $c request(s) (Slack has no deduplication, R-1; at most one re-send)") || { r=FAIL; n+=("Slack dispatch: $c requests"); }
    check 36.1 "$r" "$(printf '%s; ' "${n[@]}" | sed 's/; $//')"
  else
    echo '{"delay_ms":0,"plan_id":"sp36-1","plans":{}}' > "$PCTL"
    check 36.1 "NOT RUN" "the PagerDuty dispatch was not observed received and in flight within 90 s, so the crash re-send could not be exercised"
    waitfor "$WAIT" "deliveries" qeq "SELECT count(*) FROM notification_dispatches WHERE tenant_id = '$TD' AND status <> 'delivered'" 0
  fi

  echo '{"delay_ms":0,"plan_id":"sp36-2","plans":{"slack":[{"status":429,"retry_after":"3"}],"pagerduty":[{"status":429,"retry_after":"3"}]}}' > "$PCTL"
  T362=$(q "SELECT clock_timestamp()")
  t21_alerts e3 || { T21WHY="producing the SP-36 retry alert failed"; return 1; }
  waitfor "$WAIT" "2 dispatches for the retry alert" qeq "SELECT count(*) FROM notification_dispatches WHERE tenant_id = '$TD' AND created_at > '$T362'" 2
  mid=no
  waitfor 60 "attempt 1 answered 429 (pending, attempts 1, http_429, next_attempt_at set)" qge "SELECT count(*) FROM notification_dispatches WHERE tenant_id = '$TD' AND created_at > '$T362' AND attempts = 1 AND last_result_code = 'http_429' AND next_attempt_at IS NOT NULL" 1 && mid=yes
  n=(); r=PASS
  waitfor $((WAIT + 60)) "both retry-alert dispatches delivered" qeq "SELECT count(*) FROM notification_dispatches WHERE tenant_id = '$TD' AND created_at > '$T362' AND status = 'delivered'" 2 || { r=FAIL; n+=("not delivered"); }
  echo '{"delay_ms":0,"plan_id":"sp36-3","plans":{}}' > "$PCTL"
  t21_report
  for d in $(t21_new "$T362"); do
    typ=$(q "SELECT channel_type FROM notification_dispatches WHERE id = '$d'")
    mapfile -t RL < <(preq "$d")
    if [ "${#RL[@]}" != 2 ]; then r=FAIL; n+=("$typ: ${#RL[@]} requests (want 2)"); continue; fi
    [[ " ${RL[0]} " == *" status=429 retry_after=3 "* ]] || { r=FAIL; n+=("$typ: first answer not 429 with Retry-After 3"); }
    [[ " ${RL[1]} " =~ \ status=20[02]\  ]] || { r=FAIL; n+=("$typ: second answer not 2xx"); }
    t1=$(sed -n 's/.* t_ms=\([0-9]*\) .*/\1/p' <<<"${RL[0]}"); t2=$(sed -n 's/.* t_ms=\([0-9]*\) .*/\1/p' <<<"${RL[1]}")
    gap=$(( ${t2:-0} - ${t1:-0} ))
    [ "$gap" -ge 2900 ] || { r=FAIL; n+=("$typ: second attempt ${gap} ms after the first (Retry-After 3 s not honoured)"); }
    for L in "${RL[@]}"; do t21_content_ok "$L" "$typ" || { r=FAIL; n+=("$typ: a request fails the content check"); }; done
    qeq "SELECT status||'/'||coalesce(last_result_code,'-')||'/'||attempts FROM notification_dispatches WHERE id = '$d'" "delivered/http_2xx/2" || { r=FAIL; n+=("$typ: $(q "SELECT status||'/'||coalesce(last_result_code,'-')||'/'||attempts FROM notification_dispatches WHERE id = '$d'")"); }
    qeq "SELECT count(*) FROM notification_outbox WHERE notification_id = '$d' AND attempt_number = 2" 1 || { r=FAIL; n+=("$typ: no attempt-2 outbox row"); }
    n+=("$typ: 429 (Retry-After 3) then 2xx ${gap} ms later")
  done
  [ "$mid" = yes ] && n+=("intermediate state observed: pending, attempts 1, http_429, next_attempt_at set") || n+=("intermediate state not sampled (not required)")
  [ "$r" = PASS ] && n=("Slack and PagerDuty each: attempt 1 -> 429 with Retry-After 3, attempt 2 (new outbox row through the real broker) -> 2xx at least 3 s later; delivered/http_2xx/attempts 2; content unchanged" "${n[@]}")
  check 36.2 "$r" "$(printf '%s; ' "${n[@]}" | sed 's/; $//')"

  n=(); r=PASS
  qeq "SELECT count(*) FROM notification_quarantine" 0 || { r=FAIL; n+=("notification_quarantine=$(q "SELECT count(*) FROM notification_quarantine")"); }
  qeq "SELECT count(*) FROM notification_outbox WHERE quarantined_at IS NOT NULL" 0 || { r=FAIL; n+=("quarantined_at rows"); }
  qeq "SELECT count(*) FROM notification_dispatches WHERE tenant_id = '$TD' AND (status IN ('failed_permanent','dead_lettered') OR last_result_code IN ('egress_blocked','secret_unavailable','pagerduty_not_configured'))" 0 \
    || { r=FAIL; n+=("tenant D: $(q "SELECT string_agg(status||'/'||coalesce(last_result_code,'-'), ',') FROM notification_dispatches WHERE tenant_id = '$TD' AND status <> 'delivered'")"); }
  [ "$r" = PASS ] && n=("0 notification_quarantine rows; 0 quarantined_at; tenant D: 0 failed_permanent / dead_lettered, no egress_blocked, secret_unavailable or pagerduty_not_configured")
  check 36.3 "$r" "$(printf '%s; ' "${n[@]}" | sed 's/; $//')"

  # ---------------- SP-37 ----------------
  log "SP-37: broker outage while dispatching Slack and PagerDuty"
  stop_term t21-relay; rc=$?; mv "$LOGS/t21-relay.log" "$LOGS/t21-relay-1.log"
  T37=$(q "SELECT clock_timestamp()")
  t21_alerts f1 f2 || { T21WHY="producing the SP-37 alerts failed"; return 1; }
  waitfor "$WAIT" "4 tenant D rows routed and pending" qeq "SELECT count(*) FROM notification_outbox WHERE tenant_id = '$TD' AND published_at IS NULL" 4
  N37=$(t21_new "$T37")
  OB37="SELECT seq FROM notification_outbox WHERE tenant_id = '$TD' AND published_at IS NULL"
  q "UPDATE notification_outbox SET available_at = now() + interval '1 hour' WHERE seq IN ($OB37)" > /dev/null
  SEQ37=$(q "$OB37" | tr '\n' ',' | sed 's/,$//')
  start t21-relay "$NSVC" "${DBENV[@]}" KAFKA_BOOTSTRAP_SERVERS="$KAFKA" NOTIFICATION_API_ENABLED=false NOTIFICATION_ROUTER_ENABLED=false NOTIFICATION_RELAY_ENABLED=true \
    NOTIFICATION_RELAY_POSTGRES_PASSWORD="$NOTIFICATION_RELAY_PASSWORD" NOTIFICATIONS_TOPIC_PARTITIONS=$PARTITIONS NOTIFICATIONS_TOPIC_REPLICATION_FACTOR=1 "${T21E[@]}"
  sleep 5
  early=$(q "SELECT count(*) FROM notification_outbox WHERE published_at IS NOT NULL AND seq IN (${SEQ37:-0})")
  wl=$(wc -l < "$LOGS/t21-worker.log"); rl=$(wc -l < "$LOGS/t21-relay.log")
  log "stopping the broker: $KAFKA_STOP_CMD"
  T0=$(date +%s)
  eval "$KAFKA_STOP_CMD" > "$WORK/t21-kafka-stop.log" 2>&1; src=$?
  if timeout 15 "$K" kafka-check "$KAFKA" > "$WORK/t21-kafka-check-during-outage.txt" 2>&1; then OUTAGE=0; else OUTAGE=1; fi
  q "UPDATE notification_outbox SET available_at = now() WHERE seq IN (${SEQ37:-0})" > /dev/null
  n=(); r=PASS
  [ "$src" = 0 ] || { r=FAIL; n+=("broker stop failed (exit $src)"); }
  [ "$rc" = 0 ] || { r=FAIL; n+=("relay exit $rc on SIGTERM"); }
  [ "$early" = 0 ] || { r=FAIL; n+=("$early rows published before the outage"); }
  c_att=FAIL c_rel=FAIL c_wrk=FAIL
  for ((i = 0; i < 120; i++)); do
    [ "$(q "SELECT count(*) FROM notification_outbox WHERE tenant_id = '$TD' AND published_at IS NULL AND attempts >= 1")" -ge 1 ] 2>/dev/null && c_att=PASS
    tail -n +$((rl + 1)) "$LOGS/t21-relay.log" | grep '"event":"transient_failure"' | grep -q '"stage":"publish"' && c_rel=PASS
    tail -n +$((wl + 1)) "$LOGS/t21-worker.log" | grep '"event":"transient_failure"' | grep -q '"stage":"fetch"' && c_wrk=PASS
    [ "$c_att$c_rel$c_wrk" = PASSPASSPASS ] && break
    [ $(( $(date +%s) - T0 )) -ge 60 ] && break
    sleep 0.5
  done
  pub_down=$(q "SELECT count(*) FROM notification_outbox WHERE published_at IS NOT NULL AND seq IN (${SEQ37:-0})")
  [ "$c_att" = PASS ] && n+=("attempts >= 1 on the pending rows") || { r=FAIL; n+=("no attempt recorded within 60 s"); }
  [ "$c_rel" = PASS ] && n+=("relay transient_failure stage:publish") || { r=FAIL; n+=("no relay transient_failure stage:publish"); }
  [ "$c_wrk" = PASS ] && n+=("worker transient_failure stage:fetch") || { r=FAIL; n+=("no worker transient_failure stage:fetch"); }
  [ "$pub_down" = 0 ] && n+=("nothing published while the broker was down") || { r=FAIL; n+=("$pub_down rows published while the broker was down"); }
  if [ "$OUTAGE" = 1 ]; then check 37.1 "$r" "broker confirmed unreachable after the stop; 2 alerts -> 4 Slack/PagerDuty dispatches pending; $(printf '%s; ' "${n[@]}" | sed 's/; $//')"
  else check 37.1 "NOT RUN" "the broker was still reachable after the stop request (stop exit $src): no outage happened, so none is reported"; fi
  log "starting the broker: $KAFKA_START_CMD"
  eval "$KAFKA_START_CMD" > "$WORK/t21-kafka-start.log" 2>&1; sst=$?
  n=(); r=PASS
  [ "$sst" = 0 ] || { r=FAIL; n+=("broker start failed (exit $sst)"); }
  waitfor 180 "tenant D rows published" qeq "SELECT count(*) FROM notification_outbox WHERE tenant_id = '$TD' AND published_at IS NULL" 0 || { r=FAIL; n+=("unpublished rows remain"); }
  waitfor 180 "tenant D dispatches delivered" qeq "SELECT count(*) FROM notification_dispatches WHERE tenant_id = '$TD' AND status <> 'delivered'" 0 || { r=FAIL; n+=("$(q "SELECT count(*) FROM notification_dispatches WHERE tenant_id = '$TD' AND status <> 'delivered'") not delivered"); }
  waitfor 120 "lags 0" bash -c "[ \"\$('$NS' group-lag '$KAFKA' notification-dispatch notifications.dispatch)\" = lag=0 ] && [ \"\$('$NS' group-lag '$KAFKA' notification-router alerts.triggered)\" = lag=0 ]"
  l1=$(lag_dispatch); l2=$("$NS" group-lag "$KAFKA" notification-router alerts.triggered)
  [ "$l1" = lag=0 ] && [ "$l2" = lag=0 ] || { r=FAIL; n+=("notification-dispatch $l1, notification-router $l2"); }
  t21_report
  for d in $N37; do c=$(preq "$d" | grep -c .); typ=$(q "SELECT channel_type FROM notification_dispatches WHERE id = '$d'"); [ "$c" = 1 ] || { r=FAIL; n+=("$typ $d: $c requests"); }; done
  [ "$(wc -w <<<"$N37")" = 4 ] || { r=FAIL; n+=("$(wc -w <<<"$N37") outage dispatches, want 4"); }
  [ "$r" = PASS ] && n=("within 180 s of the restart: every row published, the 4 Slack/PagerDuty dispatches delivered with exactly one request each; notification-dispatch $l1; notification-router $l2")
  if [ "$OUTAGE" = 1 ]; then check 37.2 "$r" "$(printf '%s; ' "${n[@]}" | sed 's/; $//')"
  else check 37.2 "NOT RUN" "no confirmed outage to recover from ($(printf '%s; ' "${n[@]}" | sed 's/; $//'))"; fi
  n=(); r=PASS
  qeq "SELECT count(*) FROM notification_dispatches WHERE tenant_id = '$TD' AND status IN ('failed_permanent','dead_lettered')" 0 || { r=FAIL; n+=("failed_permanent/dead_lettered rows"); }
  qeq "SELECT count(*) FROM notification_quarantine" 0 || { r=FAIL; n+=("notification_quarantine rows"); }
  qeq "SELECT count(*) FROM notification_outbox WHERE quarantined_at IS NOT NULL" 0 || { r=FAIL; n+=("quarantined_at rows"); }
  [ "$r" = PASS ] && n=("tenant D: 0 failed_permanent, 0 dead_lettered; 0 quarantined rows")
  check 37.3 "$r" "$(printf '%s; ' "${n[@]}" | sed 's/; $//')"

  # ---------------- SP-38 (kit isolation checks; the gate is in the SUMMARY) ----------------
  log "SP-38: isolation checks"
  n=(); r=PASS
  if [ -n "${VERSIONS_FILE:-}" ] && [ -s "$VERSIONS_FILE" ]; then
    grep -qE '^network [^ ]+_default internal=true$' "$VERSIONS_FILE" && n+=("launcher: $(grep -E '^network ' "$VERSIONS_FILE" | head -1) (it also refuses a merged compose configuration that publishes a host port)") || { r=FAIL; n+=("launcher versions.txt does not show an internal network"); }
  else r="NOT RUN"; n+=("no launcher versions.txt (VERSIONS_FILE)"); fi
  # Recorded, not judged: Docker may give an internal network a gateway; the launcher's internal=true is the fact checked.
  if awk 'NR > 1 && $2 == "00000000" { f = 1 } END { exit !f }' /proc/net/route 2>/dev/null; then n+=("note: the runner's namespace lists a default route (traffic beyond the internal network is not forwarded)"); else n+=("no default route in the runner's network namespace"); fi
  check 38.1 "$r" "$(printf '%s; ' "${n[@]}" | sed 's/; $//')"

  n=(); r=PASS
  while read -r line; do
    p=${line%%:*}
    [[ "$p" == t21-* || "$p" == api ]] || continue
    [[ " ${line#*:} " == *" FDDP_ENVIRONMENT "* ]] && n+=("$p") || { r=FAIL; n+=("$p WITHOUT FDDP_ENVIRONMENT"); }
  done < "$WORK/env-names.txt"
  [ "$r" = PASS ] && n=("every FDDP process of the Task 21 phase started with FDDP_ENVIRONMENT=test (clean env -i; names recorded in env-names.txt): $(printf '%s ' "${n[@]}")")
  check 38.2 "$r" "$(printf '%s; ' "${n[@]}" | sed 's/; $//')"

  n=(); r=PASS
  stop_term connwatch
  if [ -s "$WORK/t21-connections.txt" ] && [ "$(sed -n 's/^#readable //p' "$WORK/t21-connections.txt")" -gt 0 ] 2>/dev/null; then
    u=$(sed -n 's/^#unexpected //p' "$WORK/t21-connections.txt")
    [ "$u" = 0 ] && n+=("connection watch over the whole Task 21 phase ($(sed -n 's/^#samples //p' "$WORK/t21-connections.txt") samples of /proc/net/tcp{,6}): 0 connections to anything but loopback and the stack's own containers") \
      || { r=FAIL; n+=("$u unexpected remote connection(s) (t21-connections.txt)"); }
  else r=FAIL; n+=("the connection watch produced no readable sample"); fi
  [ "$uh" = 127.0.0.1 ] && [[ "$PDURL" == https://127.0.0.1:* ]] && n+=("the only provider endpoints configured are loopback (Slack url_host 127.0.0.1; PAGERDUTY_EVENTS_URL 127.0.0.1)") || { r=FAIL; n+=("a non-loopback provider endpoint is configured"); }
  qeq "SELECT count(*) FROM notification_dispatches WHERE tenant_id = '$TD' AND last_result_code = 'egress_blocked'" 0 && n+=("no dispatch refused as egress_blocked") || { r=FAIL; n+=("egress_blocked dispatches"); }
  nd=$(q "SELECT count(*) FROM notification_dispatches WHERE tenant_id = '$TD'")
  t21_report
  nr=$(( $(grep -c '^req ' "$WORK/t21-slack-requests.txt") + $(grep -c '^req ' "$WORK/t21-pagerduty-requests.txt") ))
  nu=$(grep -h '^req ' "$WORK/t21-slack-requests.txt" "$WORK/t21-pagerduty-requests.txt" | grep -c ' known=false ' || true)
  [ "$nu" = 0 ] && n+=("every one of the $nr delivery requests at the loopback receiver belongs to one of tenant D's $nd dispatches") || { r=FAIL; n+=("$nu requests not matching a tenant D dispatch"); }
  [ "$r" = PASS ] && n=("${n[@]}" "(the clients' dial counters are in-process only: Tier L SP-39)")
  check 38.3 "$r" "$(printf '%s; ' "${n[@]}" | sed 's/; $//')"

  q "SELECT encode(secret_ciphertext, 'hex') FROM notification_channels WHERE tenant_id = '$TD' AND secret_ciphertext IS NOT NULL" > "$PRIV/t21-ciphertexts.txt"
  q "SELECT encode(secret_ciphertext, 'base64') FROM notification_channels WHERE tenant_id = '$TD' AND secret_ciphertext IS NOT NULL" >> "$PRIV/t21-ciphertexts.txt"
  { printf '%s\n' "$SLACK_URL" "$SLACK_PATH" "$RK_D" "/services/"; cat "$PRIV/t21-ciphertexts.txt"; } | sed '/^$/d' > "$PRIV/t21-scan-patterns.txt"
  T21_LOGS=$(for f in "$LOGS"/*.log; do case "${f##*/}" in oidc.log|receiver.log|untrusted-receiver.log|provider-receiver.log|conn-watch.log) ;; *) echo "$f" ;; esac; done)
  hits=$(grep -lF -f "$PRIV/t21-scan-patterns.txt" $T21_LOGS 2>/dev/null | xargs -r -n1 basename | tr '\n' ' ')
  if [ -z "$hits" ]; then check 38.4 PASS "$(wc -l < "$PRIV/t21-scan-patterns.txt") patterns (Slack URL and path, routing key, tenant D ciphertexts, '/services/') found in none of $(wc -w <<<"$T21_LOGS") service logs"
  else check 38.4 FAIL "a Task 21 credential pattern (not shown) appears in: $hits"; fi
  return 0
}
T21WHY=""
t21 || { log "Task 21 phase stopped: $T21WHY"; t21_skip "Task 21 phase stopped before this check: $T21WHY"; }
echo '{"delay_ms":0,"plans":{}}' > "$PCTL"

# final snapshots for the evidence (counts only; no bodies, no recipients)
q "SELECT channel_type||' '||status||' '||coalesce(last_result_code,'-')||' '||count(*) FROM notification_dispatches GROUP BY channel_type, status, last_result_code ORDER BY 1" > "$WORK/db-dispatch-status.txt" 2>&1
q "SELECT 'outbox rows='||count(*)||' published='||count(published_at)||' quarantined='||count(quarantined_at)||' max_attempts='||coalesce(max(attempts),0) FROM notification_outbox" > "$WORK/db-outbox.txt" 2>&1
q "SELECT 'quarantine rows='||count(*) FROM notification_quarantine" >> "$WORK/db-outbox.txt" 2>&1
for t in alerts.triggered notifications.dispatch drift.metrics.computed; do echo "$t $("$NS" topic-describe "$KAFKA" "$t")"; done > "$WORK/topics-after.txt"
for g in "notification-router alerts.triggered" "notification-dispatch notifications.dispatch" "alert-engine drift.metrics.computed"; do echo "$g $("$NS" group-lag "$KAFKA" $g)"; done > "$WORK/lags-after.txt"
reqs '*' - | sed 's/ body_sha256=.*//' > "$WORK/receiver-requests.txt"
"$NS" mailpit-export "$MP_API" "$PRIV/mail-final.jsonl" > /dev/null && "$NS" mail-report "$PRIV/mail-final.jsonl" > "$WORK/mailpit-messages.txt"
log "kit finished"
exit 0
