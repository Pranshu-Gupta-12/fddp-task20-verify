#!/usr/bin/env bash
#
# runner-entrypoint.sh <run-a|run-b> — Task 20 real-infrastructure run,
# INSIDE the fddp-task20-runner container.
#
# The container is attached to ONE disposable compose project's internal
# network (fddp-ae20 for Run A, fddp-ns20 for Run B) and reaches the REAL
# services by their compose service names only. The names below are fixed;
# no environment variable can point the run at another host or broker.
#
#   Run A (fddp-ae20): postgres:5432, timescaledb:5432, kafka:9092 (+ minio:9000
#          for the optional AE-79). The UNCHANGED Task 19 alert-engine kit
#          (AE-65 to AE-68 -> AE-55) runs against the Task 20 checkpoint.
#   Run B (fddp-ns20): postgres:5432, kafka:9092, mailpit:1025/8025. The NS
#          kit (NS-81 to NS-85, S-1 to S-6). No TimescaleDB, Redis or MinIO:
#          the alert-engine evaluator and relay, the notification service,
#          the dispatch worker and packages/audit use only PostgreSQL and
#          Kafka (PACKAGE_MANIFEST.md, "Run B dependencies").
#
# Steps (recorded in $OUT/steps.tsv):
#   0 secrets   1 inputs    2 services (+ freshness)   3 prep-oltp
#   4 prep-tsdb (Run A)     5a identity   5 kit   6 audit-kit (Run A, optional)
#   7 tree      8 sanitize  9 summary
#
# Exit code: Run A: 0 = AE-55 PASS, 1 = FAIL, 2 = NOT RUN.
#            Run B: 0 = NS-86 PASS, 1 = any FAIL, 2 = any NOT RUN.
# AE-79 never changes either exit code (it is reported separately).
set -uo pipefail
umask 022

RUN="${1:-}"
case "$RUN" in run-a | run-b) ;; *) echo "usage: runner-entrypoint.sh run-a|run-b" >&2; exit 64 ;; esac

FDDP="${NS20_HOME:-/opt/fddp}"
OUT="${NS20_OUT:-/ns20/out}"
IN="${NS20_IN:-/ns20/in}"
PRIV="${NS20_PRIV:-/ns20/priv}"
BUILD="${NS20_BUILD:-/ns20/build}"
MAILPIT_TLS_DIR="${NS20_MAILPIT_TLS:-/ns20/mailpit-tls}"
# service-control.sh (verbatim from the Task 19 package) reads AE19_*.
export AE19_SIGNALS="${AE19_SIGNALS:-/ns20/signals}" AE19_OUT="$OUT" AE19_IN="$IN"
INCLUDE_AE79="${FDDP_NS20_INCLUDE_AE79:-0}"
REPO="$FDDP/repo/feature-drift-platform"
AKIT="$FDDP/kits/alert-engine-real-infra-verification-kit"
UKIT="$FDDP/kits/audit-real-infra-verification-kit"
NKIT="$FDDP/kits/notification-real-infra-verification-kit"
PY="$FDDP/venv/bin/python"
RUNNER="$FDDP/runner"

# The real services, by compose service name (fixed).
PG_HOST=postgres; PG_PORT=5432
TS_HOST=timescaledb; TS_PORT=5432
KAFKA=kafka:9092
MINIO_HOST=minio; S3_EP="http://minio:9000"
MP_HOST=mailpit
ADMIN_USER=fddp_dev
OLTP_DB=fddp
TS_DB=fddp_metrics
if [ "$RUN" = run-a ]; then PREP_DB=ae20_prep; else PREP_DB=ns20_prep; fi

export GOFLAGS=-mod=mod GOTOOLCHAIN=local GOPROXY=off

mkdir -p "$OUT" "$AE19_SIGNALS" "$PRIV" "$BUILD"
chmod 0700 "$PRIV"
: > "$OUT/steps.tsv"
RUNLOG="$OUT/runner.log"
log() { echo "[runner $(date -u +%H:%M:%S)] $*" | tee -a "$RUNLOG"; }
step() { printf '%s\t%s\t%s\n' "$1" "$2" "$3" >> "$OUT/steps.tsv"; log "step $1: $2 — $3"; }

if [ "$RUN" = run-a ]; then
  SECRET_NAMES=(FDDP_NS20_PG_ADMIN_PASSWORD FDDP_NS20_TS_ADMIN_PASSWORD FDDP_NS20_APP_PASSWORD
    FDDP_NS20_METRICS_APP_PASSWORD FDDP_NS20_ALERT_RELAY_PASSWORD FDDP_NS20_AUDIT_RELAY_PASSWORD
    FDDP_NS20_AUDIT_WRITER_PASSWORD)
  [ "$INCLUDE_AE79" = 1 ] && SECRET_NAMES+=(FDDP_NS20_MINIO_ROOT_PASSWORD)
else
  SECRET_NAMES=(FDDP_NS20_PG_ADMIN_PASSWORD FDDP_NS20_APP_PASSWORD FDDP_NS20_ALERT_RELAY_PASSWORD
    FDDP_NS20_NOTIFICATION_RELAY_PASSWORD)
fi

KIT_RC=-1 AU_RC=-1
finish() {
  # 7 tree
  if (cd "$FDDP/repo" && sha256sum -c --quiet "$RUNNER/checkpoint-tree.sha256" > "$OUT/tree-check.txt" 2>&1) \
     && [ "$(cd "$FDDP/repo" && find . -type f | wc -l)" = "$(wc -l < "$RUNNER/checkpoint-tree.sha256")" ]; then
    step 7-tree OK "checkpoint tree byte-identical after the run ($(wc -l < "$RUNNER/checkpoint-tree.sha256") files)"
  else
    step 7-tree CHANGED "the checkpoint tree differs after the run (see tree-check.txt)"
  fi
  # 8 sanitize: binaries and kit copies the Task 19 kits built in their work dirs
  for d in "$OUT/alert-engine-kit" "$OUT/audit-kit"; do
    [ -d "$d" ] || continue
    rm -f "$d"/stream-worker "$d"/alert-engine "$d"/aekit "$d"/registry "$d"/auditsvc "$d"/auditverify
    rm -rf "$d"/kit "$d"/tools
  done
  names=("${SECRET_NAMES[@]}")
  if [ -s "$OUT/audit-kit/token" ]; then
    export NS20_AUDIT_OIDC_TOKEN; NS20_AUDIT_OIDC_TOKEN="$(cat "$OUT/audit-kit/token")"; names+=(NS20_AUDIT_OIDC_TOKEN)
  fi
  rm -f "$OUT/audit-kit/token"
  # Per-run values the NS kit kept in tmpfs (keyring key, signing secrets,
  # OIDC tokens, the verification code, the synthetic recipient, the
  # receiver's response marker): redact every occurrence in $OUT too.
  if [ -d "$PRIV/ns/secret-values" ]; then
    for f in "$PRIV"/ns/secret-values/*; do
      [ -s "$f" ] || continue
      n="$(basename "$f")"
      [[ "$n" =~ ^NS20_[A-Za-z0-9_]+$ ]] || continue
      export "$n=$(cat "$f")"; names+=("$n")
    done
  fi
  if "$PY" -I "$RUNNER/sanitize.py" "$OUT" "${names[@]}" > "$OUT/sanitize-report.txt" 2>&1; then
    step 8-sanitize OK "$(tail -1 "$OUT/sanitize-report.txt")"
  else
    step 8-sanitize ERROR "sanitize.py failed: $(tail -1 "$OUT/sanitize-report.txt")"
  fi
  rm -rf "${PRIV:?}"/* 2>/dev/null
  # 9 summary
  if [ "$RUN" = run-a ]; then
    "$PY" -I "$RUNNER/summarize.py" run-a "$OUT" "$INCLUDE_AE79" "$KIT_RC" "$AU_RC"
  else
    "$PY" -I "$RUNNER/summarize.py" run-b "$OUT" "$KIT_RC" "$IN/run-a"
  fi
  rc=$?
  step 9-summary DONE "exit code $rc"
  touch "$OUT/.finished"
  exit "$rc"
}

log "Task 20 real-infrastructure run ($RUN) — inside the fddp-task20 runner"

# ---- 0 secrets present and well-formed (names only, never values) ----------
bad=()
for n in "${SECRET_NAMES[@]}"; do
  v="${!n:-}"
  [[ "$v" =~ ^[A-Za-z0-9]{16,64}$ ]] || bad+=("$n")
done
if [ ${#bad[@]} -gt 0 ]; then step 0-secrets ERROR "missing or not 16-64 letters/digits: ${bad[*]}"; finish; fi
step 0-secrets OK "${#SECRET_NAMES[@]} password variables present (values not shown)"

# ---- 1 inputs ----------------------------------------------------------------
if (cd "$FDDP/inputs" && sha256sum -c "$RUNNER/expected-inputs.sha256") > "$OUT/input-hashes.txt" 2>&1 \
   && (cd "$FDDP/repo" && sha256sum -c --quiet "$RUNNER/checkpoint-tree.sha256") >> "$OUT/input-hashes.txt" 2>&1; then
  cp "$RUNNER/expected-inputs.sha256" "$OUT/inputs.sha256"
  step 1-inputs OK "archives match expected SHA-256; extracted checkpoint matches its tree manifest ($(wc -l < "$RUNNER/checkpoint-tree.sha256") files)"
else
  step 1-inputs ERROR "input hash mismatch (see input-hashes.txt)"; finish
fi

# ---- 2 services and freshness -----------------------------------------------
adm() { PGPASSWORD="$FDDP_NS20_PG_ADMIN_PASSWORD" psql -h "$PG_HOST" -p "$PG_PORT" -U "$ADMIN_USER" -v ON_ERROR_STOP=1 -qAtX "$@"; }
tsadm() { PGPASSWORD="$FDDP_NS20_TS_ADMIN_PASSWORD" psql -h "$TS_HOST" -p "$TS_PORT" -U "$ADMIN_USER" -v ON_ERROR_STOP=1 -qAtX "$@"; }
svc_ok=1 notes=()
if [ "$RUN" = run-a ]; then hosts=("$PG_HOST" "$TS_HOST" kafka); [ "$INCLUDE_AE79" = 1 ] && hosts+=("$MINIO_HOST")
else hosts=("$PG_HOST" kafka "$MP_HOST"); fi
for h in "${hosts[@]}"; do
  if ip=$(getent hosts "$h" | awk '{print $1; exit}') && [ -n "$ip" ]; then notes+=("$h=$ip"); else svc_ok=0; notes+=("$h does not resolve"); fi
done
: > "$OUT/service-identity.txt"
echo "== OLTP PostgreSQL ($PG_HOST)" >> "$OUT/service-identity.txt"
adm -d postgres -c "SELECT version()" >> "$OUT/service-identity.txt" 2>&1 || { svc_ok=0; notes+=("cannot log in to $PG_HOST as $ADMIN_USER"); }
if [ "$RUN" = run-a ]; then
  echo "== TimescaleDB ($TS_HOST)" >> "$OUT/service-identity.txt"
  tsadm -d postgres -c "SELECT version()" >> "$OUT/service-identity.txt" 2>&1 || { svc_ok=0; notes+=("cannot log in to $TS_HOST as $ADMIN_USER"); }
  tsadm -d postgres -c "SELECT 'timescaledb extension available: '||coalesce(max(default_version),'NO') FROM pg_available_extensions WHERE name = 'timescaledb'" >> "$OUT/service-identity.txt" 2>&1
  grep -q 'timescaledb extension available: [0-9]' "$OUT/service-identity.txt" || { svc_ok=0; notes+=("TimescaleDB extension not available on $TS_HOST"); }
fi
if [ "$svc_ok" = 1 ]; then
  for d in $(adm -d postgres -c "SELECT string_agg(datname, ' ' ORDER BY datname) FROM pg_database"); do
    case "$RUN:$d" in
      *:postgres | *:template0 | *:template1 | *:"$OLTP_DB" | *:"$PREP_DB") ;;
      run-a:ae_realinfra_* | run-a:audit_realinfra_* | run-b:nt_realinfra_*) ;;
      *) svc_ok=0; notes+=("unexpected database '$d': this is not a fresh disposable stack") ;;
    esac
  done
  if [ "$RUN" = run-a ]; then
    for d in $(tsadm -d postgres -c "SELECT string_agg(datname, ' ' ORDER BY datname) FROM pg_database"); do
      case "$d" in postgres | template0 | template1 | "$TS_DB") ;;
        *) svc_ok=0; notes+=("unexpected TimescaleDB database '$d': not a fresh stack") ;; esac
    done
  fi
  t=$(adm -d "$OLTP_DB" -c "SELECT count(*) FROM pg_tables WHERE schemaname NOT IN ('pg_catalog','information_schema')")
  [ "$t" = 0 ] || { svc_ok=0; notes+=("database $OLTP_DB already holds $t tables: not a fresh stack"); }
fi
if [ "$svc_ok" = 1 ]; then step 2-services OK "${notes[*]}; fresh stack"; else step 2-services ERROR "${notes[*]:-service check failed (see service-identity.txt)}"; finish; fi

# ---- 3 prep OLTP: the cluster-wide roles exist (via the prep database) and
#        get per-run passwords through \getenv (never on a command line) ----
mkdir -p "$OUT/prep"
prep_ok=1
[ "$(adm -d postgres -c "SELECT count(*) FROM pg_database WHERE datname = '$PREP_DB'")" = 1 ] || adm -d postgres -c "CREATE DATABASE $PREP_DB" || prep_ok=0
POSTGRES_HOST=$PG_HOST POSTGRES_PORT=$PG_PORT POSTGRES_USER=$ADMIN_USER POSTGRES_PASSWORD="$FDDP_NS20_PG_ADMIN_PASSWORD" POSTGRES_DB=$PREP_DB \
  bash "$REPO/packages/db-schema/migrate.sh" > "$OUT/prep/oltp-migrate.log" 2>&1 || prep_ok=0
if [ "$RUN" = run-a ]; then
  adm -d postgres > "$OUT/prep/oltp-roles.log" 2>&1 <<'SQL' || prep_ok=0
\getenv p FDDP_NS20_APP_PASSWORD
ALTER ROLE fddp_app PASSWORD :'p';
\getenv p FDDP_NS20_ALERT_RELAY_PASSWORD
ALTER ROLE fddp_alert_relay PASSWORD :'p';
\getenv p FDDP_NS20_AUDIT_RELAY_PASSWORD
ALTER ROLE fddp_audit_relay PASSWORD :'p';
\getenv p FDDP_NS20_AUDIT_WRITER_PASSWORD
ALTER ROLE fddp_audit_writer PASSWORD :'p';
\unset p
SELECT 'roles: ' || string_agg(rolname, ' ' ORDER BY rolname) FROM pg_roles WHERE rolname LIKE 'fddp\_%';
SQL
else
  adm -d postgres > "$OUT/prep/oltp-roles.log" 2>&1 <<'SQL' || prep_ok=0
\getenv p FDDP_NS20_APP_PASSWORD
ALTER ROLE fddp_app PASSWORD :'p';
\getenv p FDDP_NS20_ALERT_RELAY_PASSWORD
ALTER ROLE fddp_alert_relay PASSWORD :'p';
\getenv p FDDP_NS20_NOTIFICATION_RELAY_PASSWORD
ALTER ROLE fddp_notification_relay PASSWORD :'p';
\unset p
SELECT 'roles: ' || string_agg(rolname, ' ' ORDER BY rolname) FROM pg_roles WHERE rolname LIKE 'fddp\_%';
SQL
fi
if [ "$prep_ok" = 1 ]; then
  step 3-prep-oltp OK "$(grep -c APPLY "$OUT/prep/oltp-migrate.log") migrations applied to $PREP_DB (disposable); $(tail -1 "$OUT/prep/oltp-roles.log")"
else
  step 3-prep-oltp ERROR "see prep/oltp-migrate.log and prep/oltp-roles.log"; finish
fi

# ---- 4 prep TimescaleDB (Run A only: AE-65's stream-worker writes there) -----
if [ "$RUN" = run-a ]; then
  ts_ok=1
  TIMESCALE_HOST=$TS_HOST TIMESCALE_PORT=$TS_PORT TIMESCALE_USER=$ADMIN_USER TIMESCALE_PASSWORD="$FDDP_NS20_TS_ADMIN_PASSWORD" TIMESCALE_DB=$TS_DB \
    bash "$REPO/packages/db-schema/timeseries/migrate.sh" > "$OUT/prep/tsdb-migrate.log" 2>&1 || ts_ok=0
  tsadm -d "$TS_DB" > "$OUT/prep/tsdb-roles.log" 2>&1 <<'SQL' || ts_ok=0
\getenv p FDDP_NS20_METRICS_APP_PASSWORD
ALTER ROLE fddp_metrics_app PASSWORD :'p';
\unset p
SELECT 'timescaledb ' || extversion FROM pg_extension WHERE extname = 'timescaledb';
SQL
  if [ "$ts_ok" = 1 ]; then step 4-prep-tsdb OK "$(tail -1 "$OUT/prep/tsdb-migrate.log"); $(tail -1 "$OUT/prep/tsdb-roles.log")"
  else step 4-prep-tsdb ERROR "see prep/tsdb-migrate.log and prep/tsdb-roles.log"; finish; fi
else
  step 4-prep-tsdb SKIPPED "Run B uses no TimescaleDB"
fi

# ---- 5a identity: each service name must resolve to the IP of the expected
#         container of THIS project (the launcher records them from the host).
[ -s "$IN/versions.txt" ] || { mkdir -p "$IN" 2>/dev/null; echo "(the launcher did not provide versions.txt)" > "$IN/versions.txt" 2>/dev/null || true; }
cp "$IN/versions.txt" "$OUT/versions.txt" 2>/dev/null || true
identity() { # <service-name> <container> <image>
  local want got
  want=$(tr -d '\r' < "$IN/versions.txt" | awk -v c="$2" -v i="image=$3" '$1 == "container" && $2 == c && $3 == i { sub(/^ip=/, "", $4); print $4 }')
  got=$(getent hosts "$1" | awk '{print $1; exit}')
  [ -n "$want" ] && [ "$want" = "$got" ]
}
id_ok=1 id_notes=()
check_id() { if identity "$1" "$2" "$3"; then id_notes+=("$1 -> $2 ($3)"); else id_ok=0; id_notes+=("$1 NOT confirmed as $2 ($3)"); fi; }
check_id postgres fddp-postgres postgres:16-alpine
check_id kafka fddp-kafka apache/kafka:3.7.0
if [ "$RUN" = run-a ]; then
  check_id timescaledb fddp-timescaledb timescale/timescaledb:2.15.2-pg16
  PROJECT=fddp-ae20
  STACK="compose project $PROJECT: apache/kafka:3.7.0 at kafka:9092, postgres:16-alpine, timescale/timescaledb:2.15.2-pg16"
else
  check_id mailpit fddp-mailpit axllent/mailpit:v1.31.3
  PROJECT=fddp-ns20
  STACK="compose project $PROJECT: apache/kafka:3.7.0 at kafka:9092, postgres:16-alpine, axllent/mailpit:v1.31.3"
fi
tr -d '\r' < "$IN/versions.txt" 2>/dev/null | grep -qx "project $PROJECT" || { id_ok=0; id_notes+=("versions.txt does not name project $PROJECT"); }
if [ "$id_ok" = 1 ]; then
  MODE="REAL INFRASTRUCTURE (Task 20 run package $RUN: $STACK)"
  step 5a-identity OK "${id_notes[*]}"
else
  MODE="UNVERIFIED STACK: services not confirmed as the $PROJECT containers (NOT EVIDENCE)"
  step 5a-identity UNVERIFIED "${id_notes[*]}; results will not count"
fi

if [ "$RUN" = run-a ]; then
  # ---- 5 alert-engine kit, UNCHANGED: AE-65 to AE-68 against the Task 20 tree --
  mkdir -p "$OUT/alert-engine-kit"
  log "running verify-alert-engine-real-infra.sh (AE-65 to AE-68) against kafka:9092 (Task 20 checkpoint)"
  REPO="$REPO" WORK="$OUT/alert-engine-kit" BRIDGE_PYTHON="$PY" MODE_LABEL="$MODE" \
  POSTGRES_APP_PASSWORD="$FDDP_NS20_APP_PASSWORD" TIMESCALE_PASSWORD="$FDDP_NS20_METRICS_APP_PASSWORD" \
  POSTGRES_HOST=$PG_HOST POSTGRES_PORT=$PG_PORT POSTGRES_ADMIN_USER=$ADMIN_USER POSTGRES_ADMIN_PASSWORD="$FDDP_NS20_PG_ADMIN_PASSWORD" \
  ALERT_RELAY_PASSWORD="$FDDP_NS20_ALERT_RELAY_PASSWORD" \
  TIMESCALE_HOST=$TS_HOST TIMESCALE_PORT=$TS_PORT TIMESCALE_DB=$TS_DB TIMESCALE_ADMIN_USER=$ADMIN_USER TIMESCALE_ADMIN_PASSWORD="$FDDP_NS20_TS_ADMIN_PASSWORD" \
  KAFKA_BOOTSTRAP_SERVERS=$KAFKA COMPOSE="false compose-is-not-available-inside-the-runner" \
  KAFKA_STOP_CMD="$RUNNER/service-control.sh stop kafka" KAFKA_START_CMD="$RUNNER/service-control.sh start kafka" \
  VERSIONS_CMD="cat $IN/versions.txt" \
    bash "$AKIT/verify-alert-engine-real-infra.sh" 2>&1 | tee "$OUT/alert-engine-kit/console.log"
  KIT_RC=${PIPESTATUS[0]}
  step 5-ae-kit "exit=$KIT_RC" "results: alert-engine-kit/results.txt (the kit's log says 0001-0019; on this tree migrate.sh also applies 0020 to its scratch database)"

  # ---- 6 audit kit, UNCHANGED: AE-79 (optional; never part of NS-86) --------
  if [ "$INCLUDE_AE79" = 1 ]; then
    AU_MODE="UNVERIFIED BROKER OR OBJECT STORE (NOT EVIDENCE)"
    if [ "$id_ok" = 1 ] && identity minio fddp-minio fddp-local/minio:RELEASE.2024-07-16T23-46-41Z; then
      AU_MODE="REAL INFRASTRUCTURE (Task 20 run package run-a: compose project fddp-ae20, apache/kafka:3.7.0 + fddp-local/minio:RELEASE.2024-07-16T23-46-41Z (MinIO built from official source))"
    fi
    mkdir -p "$OUT/audit-kit"
    log "running verify-audit-real-infra.sh (AE-79, optional) against kafka:9092 and minio:9000"
    REPO="$REPO" WORK="$OUT/audit-kit" MODE_LABEL="$AU_MODE" \
    POSTGRES_APP_PASSWORD="$FDDP_NS20_APP_PASSWORD" \
    POSTGRES_HOST=$PG_HOST POSTGRES_PORT=$PG_PORT POSTGRES_ADMIN_USER=$ADMIN_USER POSTGRES_ADMIN_PASSWORD="$FDDP_NS20_PG_ADMIN_PASSWORD" \
    AUDIT_RELAY_PASSWORD="$FDDP_NS20_AUDIT_RELAY_PASSWORD" AUDIT_WRITER_PASSWORD="$FDDP_NS20_AUDIT_WRITER_PASSWORD" \
    KAFKA_BOOTSTRAP_SERVERS=$KAFKA S3_ENDPOINT=$S3_EP S3_ACCESS_KEY_ID=$ADMIN_USER S3_SECRET_ACCESS_KEY="$FDDP_NS20_MINIO_ROOT_PASSWORD" \
    COMPOSE="false compose-is-not-available-inside-the-runner" \
    KAFKA_STOP_CMD="$RUNNER/service-control.sh stop kafka" KAFKA_START_CMD="$RUNNER/service-control.sh start kafka" \
    MINIO_STOP_CMD="$RUNNER/service-control.sh stop minio" MINIO_START_CMD="$RUNNER/service-control.sh start minio" \
    VERSIONS_CMD="cat $IN/versions.txt" \
      bash "$UKIT/verify-audit-real-infra.sh" 2>&1 | tee "$OUT/audit-kit/console.log"
    AU_RC=${PIPESTATUS[0]}
    step 6-audit-kit "exit=$AU_RC" "results: audit-kit/results.txt (AE-79, reported separately)"
  else
    step 6-audit-kit SKIPPED "AE-79 not requested (optional; never part of NS-86)"
  fi
else
  # ---- 5 NS kit: NS-81 to NS-85, S-1 to S-6; r13: Task 21 SP-35 to SP-38 ------
  mkdir -p "$OUT/notification-kit" "$PRIV/ns"
  log "running verify-notification-real-infra.sh (NS-81 to NS-85; Task 21 SP-35 to SP-38) against kafka:9092, postgres:5432, mailpit:1025"
  REPO="$REPO" WORK="$OUT/notification-kit" PRIV="$PRIV/ns" BUILD_DIR="$BUILD" MAILPIT_TLS_DIR="$MAILPIT_TLS_DIR" AEKIT_DIR="$AKIT" \
  MODE_LABEL="$MODE" POSTGRES_HOST=$PG_HOST POSTGRES_PORT=$PG_PORT POSTGRES_ADMIN_USER=$ADMIN_USER \
  POSTGRES_ADMIN_PASSWORD="$FDDP_NS20_PG_ADMIN_PASSWORD" APP_PASSWORD="$FDDP_NS20_APP_PASSWORD" \
  ALERT_RELAY_PASSWORD="$FDDP_NS20_ALERT_RELAY_PASSWORD" NOTIFICATION_RELAY_PASSWORD="$FDDP_NS20_NOTIFICATION_RELAY_PASSWORD" \
  KAFKA_BOOTSTRAP_SERVERS=$KAFKA MAILPIT_HOST=$MP_HOST MAILPIT_SMTP_PORT=1025 MAILPIT_API="http://$MP_HOST:8025" \
  KAFKA_STOP_CMD="$RUNNER/service-control.sh stop kafka" KAFKA_START_CMD="$RUNNER/service-control.sh start kafka" \
  VERSIONS_FILE="$IN/versions.txt" \
    bash "$NKIT/verify-notification-real-infra.sh" 2>&1 | tee "$OUT/notification-kit/console.log"
  KIT_RC=${PIPESTATUS[0]}
  step 5-ns-kit "exit=$KIT_RC" "results: notification-kit/results.txt"
  step 6-audit-kit SKIPPED "Run B has no audit-kit step (AE-79 is optional in Run A)"
fi

finish
