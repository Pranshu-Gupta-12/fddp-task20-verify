#!/usr/bin/env bash
# db-checks.sh <check-id> <repo-dir>
# SQL checks for the Task 5/6/16 checklist rows (db-*, ts-migrate), run against
# the dev stack started by `make dev-up` (tools/local-dev-stack defaults).
# Exit 0 = the check holds. Passwords are the repository's documented
# *_local_only placeholders for throw-away containers, not secrets.
set -euo pipefail
ID="${1:?check id}"; R="$(cd "${2:?repo}" && pwd)"
export PGHOST=localhost PGPORT=5432 PGUSER=fddp_dev PGDATABASE=fddp PGPASSWORD=fddp_dev_local_only
q() { psql -X -q -v ON_ERROR_STOP=1 -tA -c "$1"; }
app() { PGUSER=fddp_app PGPASSWORD=fddp_app_local_only psql -X -q -v ON_ERROR_STOP=1 -tA "$@"; }
want() { [ "$1" = "$2" ] || { echo "expected [$2], got [$1]"; exit 1; }; }
TABLES="tenants users models model_versions baselines alert_rules alerts notification_channels api_keys audit_log_pointers usage_counters"
NMIG=$(find "$R/packages/db-schema/migrations" -maxdepth 1 -name '*.sql' | wc -l)
ROLES24="fddp_registry fddp_ingestion fddp_baseline fddp_query fddp_alert_rules fddp_notification fddp_alert_engine fddp_dispatch fddp_stream"  # Task 22, migration 0024

case "$ID" in
  db-migrate-all)
    (cd "$R" && bash packages/db-schema/migrate.sh)
    want "$(q 'SELECT count(*) FROM schema_migrations')" "$NMIG" ;;
  db-migrate-rerun)
    # r8: pg_dump >= 16.10 (CVE-2025-8714) writes "\restrict <random key>" and
    # "\unrestrict <key>" with a new key on every dump, so raw dumps of the same
    # schema never hash equal (run 7: FAIL). Drop those two lines and diff.
    dump() { docker exec fddp-postgres pg_dump -U fddp_dev -d fddp -s | grep -Ev '^[\\](un)?restrict ' > "$1"; }
    D=$(mktemp -d); dump "$D/before.sql"
    out=$(cd "$R" && bash packages/db-schema/migrate.sh)
    echo "$out" | tail -1
    echo "$out" | grep -q "Migrations complete: 0 applied, $NMIG already up to date." || { echo "re-run applied something"; exit 1; }
    dump "$D/after.sql"
    [ -s "$D/before.sql" ] || { echo "empty schema dump"; exit 1; }
    diff -u "$D/before.sql" "$D/after.sql" || { echo "schema changed by the re-run"; exit 1; }
    echo "schema identical before and after the re-run ($(wc -l < "$D/before.sql") lines)" ;;
  db-11-tables)
    for t in $TABLES; do want "$(q "SELECT to_regclass('public.$t') IS NOT NULL")" t; done ;;
  db-tenant-id-columns)
    for t in model_versions baselines alert_rules alerts; do
      want "$(q "SELECT count(*) FROM information_schema.columns WHERE table_name='$t' AND column_name='tenant_id' AND data_type='uuid' AND is_nullable='NO'")" 1
    done ;;
  db-rls-enabled-11)
    for t in $TABLES; do
      want "$(q "SELECT relrowsecurity FROM pg_class WHERE oid='public.$t'::regclass")" t
      want "$(q "SELECT count(*) FROM pg_policies WHERE tablename='$t' AND policyname='tenant_isolation' AND qual LIKE '%app.tenant_id%' AND with_check LIKE '%app.tenant_id%'")" 1
    done ;;
  db-app-role)
    want "$(q "SELECT rolsuper OR rolbypassrls OR rolcreaterole OR rolcreatedb FROM pg_roles WHERE rolname='fddp_app'")" f
    for t in $TABLES; do want "$(q "SELECT pg_get_userbyid(relowner) <> 'fddp_app' FROM pg_class WHERE oid='public.$t'::regclass")" t; done
    want "$(q "SELECT has_table_privilege('fddp_app','models','SELECT,INSERT,UPDATE,DELETE')")" t
    want "$(q "SELECT has_table_privilege('fddp_app','models','TRUNCATE') OR has_schema_privilege('fddp_app','public','CREATE')")" f ;;
  db-rls-isolation)
    q "ALTER ROLE fddp_app PASSWORD 'fddp_app_local_only'" >/dev/null
    A=$(q "SELECT gen_random_uuid()"); B=$(q "SELECT gen_random_uuid()"); C=$(q "SELECT gen_random_uuid()")
    cleanup() { q "DELETE FROM tenants WHERE id IN ('$A','$B','$C') OR name='rls-forged'" >/dev/null; }
    trap cleanup EXIT
    q "INSERT INTO tenants (id,name,tier,region) VALUES ('$A','rls-a','free','eu'),('$B','rls-b','free','eu')" >/dev/null
    # Reads: with app.tenant_id = A only A is visible; with no setting, nothing.
    want "$(app -c "BEGIN" -c "SET LOCAL app.tenant_id = '$A'" -c "SELECT string_agg(id::text, ',') FROM tenants" -c "COMMIT")" "$A"
    want "$(app -c "SELECT count(*) FROM tenants")" 0
    # Positive control: writing its own tenant's row is allowed (so a failure below is RLS, not a missing grant).
    app -c "BEGIN" -c "SET LOCAL app.tenant_id = '$C'" -c "INSERT INTO tenants (id,name,tier,region) VALUES ('$C','rls-c','free','eu')" -c "COMMIT" >/dev/null
    # Writing another tenant's row while set to A is rejected by WITH CHECK.
    if app -c "BEGIN" -c "SET LOCAL app.tenant_id = '$A'" -c "INSERT INTO tenants (id,name,tier,region) VALUES (gen_random_uuid(),'rls-forged','free','eu')" -c "COMMIT" >/dev/null 2>&1; then
      echo "a write outside tenant A was accepted"; exit 1; fi
    want "$(q "SELECT count(*) FROM tenants WHERE name='rls-forged'")" 0 ;;
  db-tenant-status)
    want "$(q "SELECT data_type||'|'||is_nullable||'|'||column_default FROM information_schema.columns WHERE table_name='tenants' AND column_name='status'")" "text|NO|'active'::text"
    if q "BEGIN; INSERT INTO tenants (name,tier,region,status) VALUES ('s','free','eu','pending'); ROLLBACK" >/dev/null 2>&1; then echo "status 'pending' accepted"; exit 1; fi
    q "BEGIN; INSERT INTO tenants (name,tier,region,status) VALUES ('s','free','eu','suspended'); ROLLBACK" >/dev/null ;;
  db-tenant-retention)
    want "$(q "SELECT data_type||'|'||is_nullable||'|'||column_default FROM information_schema.columns WHERE table_name='tenants' AND column_name='retention_policy'")" "jsonb|NO|'{}'::jsonb" ;;
  # ---- r8: migration 0022 ----
  db-0022-stats-columns)
    want "$(q "SELECT string_agg(column_name||':'||data_type||':'||is_nullable||':'||coalesce(column_default,'-'), ',' ORDER BY column_name) FROM information_schema.columns WHERE table_name='baselines' AND column_name LIKE 'stats_%'")" \
      "stats_error:text:YES:-,stats_skipped:jsonb:YES:-,stats_status:text:NO:'pending'::text"
    T=$(q "SELECT gen_random_uuid()"); M=$(q "SELECT gen_random_uuid()"); V=$(q "SELECT gen_random_uuid()"); B=$(q "SELECT gen_random_uuid()")
    cleanup() { q "DELETE FROM baselines WHERE tenant_id='$T'; DELETE FROM model_versions WHERE tenant_id='$T'; DELETE FROM models WHERE tenant_id='$T'; DELETE FROM tenants WHERE id='$T'" >/dev/null; }
    trap cleanup EXIT
    q "INSERT INTO tenants (id,name,tier,region) VALUES ('$T','r8-stats','free','eu');
       INSERT INTO models (id,tenant_id,name) VALUES ('$M','$T','m');
       INSERT INTO model_versions (id,model_id,tenant_id,version_label,feature_schema,status) VALUES ('$V','$M','$T','v1','{\"x\":\"number\"}','active');
       INSERT INTO baselines (id,model_version_id,tenant_id,type,reference_pointer) VALUES ('$B','$V','$T','static','s3://b/k')" >/dev/null
    want "$(q "SELECT stats_status FROM baselines WHERE id='$B'")" pending
    for bad in "stats_status='ready'" "stats_status='failed'" "stats_status='done'" "stats_error='x'" "stats_skipped='[1]'"; do
      if q "UPDATE baselines SET $bad WHERE id='$B'" >/dev/null 2>&1; then echo "accepted: $bad"; exit 1; fi
    done
    # The trigger: writing statistics to a pending row makes it ready.
    q "UPDATE baselines SET computed_stats='{\"format_version\":1,\"features\":{}}' WHERE id='$B'" >/dev/null
    want "$(q "SELECT stats_status FROM baselines WHERE id='$B'")" ready ;;
  db-0022-retention-format)
    T=$(q "SELECT gen_random_uuid()")
    cleanup() { q "DELETE FROM tenants WHERE id='$T'" >/dev/null; }
    trap cleanup EXIT
    q "INSERT INTO tenants (id,name,tier,region) VALUES ('$T','r8-ret','free','eu')" >/dev/null
    for good in '{}' '{"version": 1, "raw_archive_days": 1}' '{"version": 1, "raw_archive_days": 36500}'; do
      q "UPDATE tenants SET retention_policy='$good' WHERE id='$T'" >/dev/null || { echo "rejected: $good"; exit 1; }
    done
    for bad in '{"raw_archive_days": 30}' '{"version": 1}' '{"version": 2, "raw_archive_days": 30}' '{"version": 1, "raw_archive_days": 0}' \
               '{"version": 1, "raw_archive_days": 36501}' '{"version": 1, "raw_archive_days": 30.5}' '{"version": 1, "raw_archive_days": "30"}' \
               '{"version": 1, "raw_archive_days": 30, "x": 1}' '[]' '"30"'; do
      if q "UPDATE tenants SET retention_policy='$bad' WHERE id='$T'" >/dev/null 2>&1; then echo "accepted: $bad"; exit 1; fi
    done ;;
  db-0022-roles)
    for r in fddp_baseline_stats fddp_archive_retention; do
      want "$(q "SELECT rolcanlogin AND NOT (rolsuper OR rolbypassrls OR rolcreaterole OR rolcreatedb OR rolreplication) FROM pg_roles WHERE rolname='$r'")" t
    done
    want "$(q "SELECT has_function_privilege('fddp_baseline_stats','list_baselines_pending_stats(integer)','EXECUTE')")" t
    want "$(q "SELECT has_function_privilege('fddp_archive_retention','list_retention_policies()','EXECUTE')")" t
    for r in fddp_app fddp_archive_retention; do
      want "$(q "SELECT has_function_privilege('$r','list_baselines_pending_stats(integer)','EXECUTE')")" f
    done
    for r in fddp_app fddp_baseline_stats; do
      want "$(q "SELECT has_function_privilege('$r','list_retention_policies()','EXECUTE')")" f
    done
    want "$(q "SELECT has_table_privilege('fddp_archive_retention','tenants','SELECT') OR has_table_privilege('fddp_archive_retention','baselines','SELECT')")" f
    want "$(q "SELECT has_table_privilege('fddp_baseline_stats','baselines','INSERT') OR has_table_privilege('fddp_baseline_stats','baselines','DELETE') OR has_table_privilege('fddp_baseline_stats','tenants','SELECT')")" f
    # Task 30 (0031): the stats worker's column grants are gone; it writes only through its functions.
    want "$(q "SELECT has_any_column_privilege('fddp_baseline_stats','baselines','SELECT, UPDATE') OR has_any_column_privilege('fddp_baseline_stats','model_versions','SELECT')")" f
    want "$(q "SELECT has_function_privilege('fddp_baseline_stats','baseline_stats_done(uuid,uuid,jsonb,jsonb)','EXECUTE')")" t
    want "$(q "SELECT count(*) FROM pg_proc WHERE proname IN ('list_baselines_pending_stats','list_retention_policies') AND prosecdef")" 2 ;;
  db-0024-roles)  # Task 22: the nine service logins, safe and unprivileged as roles
    for r in $ROLES24; do
      want "$(q "SELECT rolcanlogin AND NOT (rolsuper OR rolbypassrls OR rolcreaterole OR rolcreatedb OR rolreplication) FROM pg_roles WHERE rolname='$r'")" t
      want "$(q "SELECT count(*) FROM pg_auth_members m JOIN pg_roles r ON r.oid = m.member WHERE r.rolname='$r'")" 0
      want "$(q "SELECT count(*) FROM pg_class c JOIN pg_roles r ON r.oid = c.relowner WHERE r.rolname='$r'")" 0
    done ;;
  db-0024-grant-matrix)  # Task 22: exactly the grants ADR-0012 lists, nothing more (Task 30, 0031: fddp_dispatch and fddp_stream have none; Task 31, 0032: nor fddp_alert_engine; Task 33, 0033: fddp_alert_rules reads alerts; Task 38, 0038: fddp_ingestion reads batch_upload_jobs; Task 39C, 0041: fddp_query reads drift_exports and writes audit_outbox; Task 43, 0042: fddp_registry reads repairs and their files, and the training setting)
    got=$(q "SELECT string_agg(x, ' ' ORDER BY x) FROM (
      SELECT r||':'||c.relname||':'||p AS x FROM unnest(string_to_array('$ROLES24', ' ')) r, pg_class c,
             unnest(ARRAY['SELECT','INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER']) p
       WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r','p','v') AND has_table_privilege(r, c.oid, p)) z")
    exp=$(printf '%s\n' \
      fddp_registry:tenants:SELECT fddp_registry:models:SELECT fddp_registry:models:INSERT fddp_registry:model_versions:SELECT \
      fddp_registry:model_versions:INSERT fddp_registry:model_versions:UPDATE fddp_registry:audit_outbox:INSERT \
      fddp_registry:baselines:SELECT fddp_registry:reprocess_jobs:SELECT fddp_registry:reprocess_jobs:INSERT \
      fddp_registry:repair_jobs:SELECT fddp_registry:repair_model_files:SELECT fddp_registry:training_settings:SELECT fddp_registry:training_settings:INSERT \
      fddp_ingestion:tenants:SELECT fddp_ingestion:model_versions:SELECT fddp_ingestion:batch_upload_jobs:SELECT \
      fddp_baseline:tenants:SELECT fddp_baseline:baselines:SELECT fddp_baseline:baselines:INSERT fddp_baseline:model_versions:SELECT fddp_baseline:audit_outbox:INSERT \
      fddp_query:tenants:SELECT fddp_query:model_versions:SELECT fddp_query:drift_exports:SELECT fddp_query:audit_outbox:INSERT \
      fddp_alert_rules:tenants:SELECT fddp_alert_rules:alert_rules:SELECT fddp_alert_rules:alert_rules:INSERT fddp_alert_rules:alert_rules:UPDATE \
      fddp_alert_rules:alert_rules:DELETE fddp_alert_rules:model_versions:SELECT fddp_alert_rules:audit_outbox:INSERT \
      fddp_alert_rules:alerts:SELECT \
      fddp_notification:tenants:SELECT fddp_notification:notification_channels:SELECT fddp_notification:notification_channels:INSERT \
      fddp_notification:notification_channels:UPDATE fddp_notification:notification_dispatches:SELECT fddp_notification:notification_dispatches:INSERT \
      fddp_notification:notification_dispatches:UPDATE fddp_notification:alerts:SELECT fddp_notification:audit_outbox:INSERT \
      fddp_notification:notification_outbox:INSERT fddp_notification:notification_quarantine:INSERT | LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//')
    got=$(printf '%s\n' $got | LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//')
    [ "$got" = "$exp" ] || { echo "grant matrix differs"; diff <(tr ' ' '\n' <<<"$exp") <(tr ' ' '\n' <<<"$got"); exit 1; }
    # column-level: model_versions UPDATE only on tenant_id (lock-only) for baseline and alert rules
    for r in fddp_baseline fddp_alert_rules; do
      want "$(q "SELECT string_agg(attname, ',' ORDER BY attname) FROM pg_attribute WHERE attrelid = 'model_versions'::regclass AND attnum > 0 AND NOT attisdropped AND has_column_privilege('$r', 'model_versions', attname, 'UPDATE')")" tenant_id
    done
    want "$(q "SELECT string_agg(attname, ',' ORDER BY attname) FROM pg_attribute WHERE attrelid = 'notification_quarantine'::regclass AND attnum > 0 AND NOT attisdropped AND has_column_privilege('fddp_notification', 'notification_quarantine', attname, 'SELECT')")" kafka_offset,kafka_partition,record_sha256,topic
    want "$(q "SELECT has_any_column_privilege('fddp_dispatch', 'notification_quarantine', 'SELECT, INSERT, UPDATE')")" f
    # Task 33 (0033): the alert-rule service updates only status and resolved_at of alerts
    want "$(q "SELECT string_agg(attname, ',' ORDER BY attname) FROM pg_attribute WHERE attrelid = 'alerts'::regclass AND attnum > 0 AND NOT attisdropped AND has_column_privilege('fddp_alert_rules', 'alerts', attname, 'UPDATE')")" resolved_at,status
    # Task 31 (0032): the evaluator's column grants (quarantine conflict columns, the rule-lock UPDATE on
    # alert_rules.tenant_id) are gone with its table grants
    want "$(q "SELECT bool_or(has_any_column_privilege('fddp_alert_engine', c.oid, 'SELECT, INSERT, UPDATE, REFERENCES')) FROM pg_class c WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r','p','v')")" f
    # functions: the API-key lookup only for the three API-key services
    want "$(q "SELECT string_agg(r, ' ' ORDER BY r) FROM unnest(string_to_array('$ROLES24', ' ')) r WHERE has_function_privilege(r, 'lookup_api_key_by_hash(text)', 'EXECUTE')")" "fddp_ingestion fddp_query fddp_registry"
    # fddp_app unchanged (owner decision H2): SELECT on all 11 base tables; INSERT/UPDATE/DELETE on all but
    # audit_log_pointers, which 0017 made append-only for runtime roles (r17: corrected expectation)
    want "$(q "SELECT bool_and(has_table_privilege('fddp_app', t, 'SELECT') AND (t = 'audit_log_pointers' OR (has_table_privilege('fddp_app', t, 'INSERT') AND has_table_privilege('fddp_app', t, 'UPDATE') AND has_table_privilege('fddp_app', t, 'DELETE')))) FROM unnest(string_to_array('$TABLES', ' ')) t")" t ;;
  db-0024-login-probes)  # Task 22: each login logs in, is refused outside its grants, reads its own table under a tenant
    as() { local r=$1; shift; PGUSER=$r PGPASSWORD="${r}_local_only" psql -X -q -v ON_ERROR_STOP=1 -tA "$@"; }
    T=$(q "INSERT INTO tenants (id, name, tier, region) VALUES (gen_random_uuid(), 'h22-probe', 'standard', 'us-east-1') RETURNING id")
    for r in $ROLES24; do
      want "$(as "$r" -c 'SELECT current_user')" "$r"
      if as "$r" -c "SELECT 1 FROM api_keys LIMIT 1" >/dev/null 2>&1; then echo "$r can read api_keys"; exit 1; fi
      if as "$r" -c "BEGIN; SET LOCAL app.tenant_id = '$T'; DELETE FROM tenants WHERE id = '$T'; COMMIT;" >/dev/null 2>&1; then echo "$r can delete tenants"; exit 1; fi
    done
    for rt in fddp_registry:models fddp_ingestion:model_versions fddp_baseline:baselines fddp_query:model_versions fddp_alert_rules:alert_rules \
              fddp_notification:notification_channels; do
      want "$(as "${rt%%:*}" -c "BEGIN; SET LOCAL app.tenant_id = '$T'; SELECT count(*) FROM ${rt#*:}; COMMIT;" | grep -E '^[0-9]+$')" 0
    done
    # Task 30 (0031) and Task 31 (0032): the dispatch worker's, stream worker's and alert engine's logins read no table at all.
    for rt in fddp_dispatch:notification_dispatches fddp_stream:baselines fddp_alert_engine:alerts; do
      if as "${rt%%:*}" -c "BEGIN; SET LOCAL app.tenant_id = '$T'; SELECT count(*) FROM ${rt#*:}; COMMIT;" >/dev/null 2>&1; then echo "${rt%%:*} reads ${rt#*:}"; exit 1; fi
    done
    q "DELETE FROM tenants WHERE id = '$T'" >/dev/null ;;
  db-0024-fail-closed)  # Task 22: an unsafe pre-existing login stops 0024 before any change
    S=h22_failclosed_$$
    q "DROP DATABASE IF EXISTS $S" >/dev/null; q "CREATE DATABASE $S" >/dev/null
    restore() { q "ALTER ROLE fddp_stream NOCREATEDB" >/dev/null; q "DROP DATABASE IF EXISTS $S" >/dev/null; }
    trap restore EXIT
    for f in $(ls "$R"/packages/db-schema/migrations/*.sql | sort); do
      case "$(basename "$f")" in 0024_*) break ;; esac
      PGDATABASE=$S psql -X -q -v ON_ERROR_STOP=1 -f "$f" >/dev/null
    done
    before=$(PGDATABASE=$S q "SELECT count(*) FROM pg_policy")
    q "ALTER ROLE fddp_stream CREATEDB" >/dev/null
    if PGDATABASE=$S psql -X -q -v ON_ERROR_STOP=1 -f "$R"/packages/db-schema/migrations/0024_per_service_roles.sql >/tmp/h22-fc.log 2>&1; then
      echo "0024 applied despite an unsafe fddp_stream"; exit 1; fi
    grep -q "fddp_stream exists with an unsafe attribute" /tmp/h22-fc.log || { echo "unexpected error: $(tail -2 /tmp/h22-fc.log)"; exit 1; }
    want "$(PGDATABASE=$S q "SELECT count(*) FROM pg_policy")" "$before"
    want "$(PGDATABASE=$S q "SELECT has_table_privilege('fddp_stream', 'baselines', 'SELECT')")" f ;;
  db-0025-gateway-role)  # Task 23: the gateway's login: API-key lookup and tenant status only; probes; fail-closed
    want "$(q "SELECT rolcanlogin AND NOT (rolsuper OR rolbypassrls OR rolcreaterole OR rolcreatedb OR rolreplication) FROM pg_roles WHERE rolname = 'fddp_gateway'")" t
    want "$(q "SELECT count(*) FROM pg_auth_members m JOIN pg_roles r ON r.oid = m.member WHERE r.rolname = 'fddp_gateway'")" 0
    want "$(q "SELECT count(*) FROM pg_class WHERE relowner = 'fddp_gateway'::regrole")" 0
    want "$(q "SELECT coalesce(string_agg(c.relname || ':' || p, ' ' ORDER BY c.relname, p), '') FROM pg_class c,
                 unnest(ARRAY['SELECT','INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER']) p
               WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r','p','v') AND has_table_privilege('fddp_gateway', c.oid, p)")" "tenants:SELECT"
    want "$(q "SELECT count(*) FROM pg_attribute a JOIN pg_class c ON c.oid = a.attrelid
               WHERE c.relnamespace = 'public'::regnamespace AND a.attacl::text LIKE '%fddp_gateway=%'")" 0
    # r20: CASE keeps has_sequence_privilege off non-sequences (the planner may evaluate it before the filters)
    want "$(q "SELECT count(*) FROM pg_class WHERE relnamespace = 'public'::regnamespace AND relkind = 'S'
                 AND CASE WHEN relkind = 'S' THEN has_sequence_privilege('fddp_gateway', oid, 'USAGE') ELSE false END")" 0
    want "$(q "SELECT string_agg(proname, ' ' ORDER BY proname) FROM pg_proc
               WHERE pronamespace = 'public'::regnamespace AND prosecdef AND has_function_privilege('fddp_gateway', oid, 'EXECUTE')")" lookup_api_key_by_hash
    as() { PGUSER=fddp_gateway PGPASSWORD=fddp_gateway_local_only psql -X -q -v ON_ERROR_STOP=1 -tA "$@"; }
    want "$(as -c 'SELECT current_user')" fddp_gateway
    T=$(q "INSERT INTO tenants (id, name, tier, region) VALUES (gen_random_uuid(), 'h23-probe', 'standard', 'us-east-1') RETURNING id")
    want "$(as -c "SELECT count(*) FROM tenants")" 0  # no tenant in the transaction: RLS hides every row
    want "$(as -c "BEGIN" -c "SELECT set_config('app.tenant_id', '$T', true)" -c "SELECT status FROM tenants WHERE id = '$T'" -c "COMMIT" | grep -x active)" active
    want "$(as -c "SELECT count(*) FROM lookup_api_key_by_hash('no-such-hash')")" 0
    for sql in "SELECT 1 FROM api_keys LIMIT 1" "SELECT 1 FROM models LIMIT 1" "SELECT 1 FROM audit_outbox LIMIT 1" \
               "BEGIN; SET LOCAL app.tenant_id = '$T'; UPDATE tenants SET name = name WHERE id = '$T'; COMMIT;"; do
      if as -c "$sql" >/dev/null 2>&1; then echo "fddp_gateway can: $sql"; exit 1; fi
    done
    q "DELETE FROM tenants WHERE id = '$T'" >/dev/null
    # fail-closed: an unsafe pre-existing fddp_gateway stops 0025 before any change (scratch database)
    S=h23_failclosed_$$
    q "DROP DATABASE IF EXISTS $S" >/dev/null; q "CREATE DATABASE $S" >/dev/null
    restore() { q "ALTER ROLE fddp_gateway NOCREATEDB" >/dev/null; q "DROP DATABASE IF EXISTS $S" >/dev/null; }
    trap restore EXIT
    for f in $(ls "$R"/packages/db-schema/migrations/*.sql | sort); do
      case "$(basename "$f")" in 0025_*) break ;; esac
      PGDATABASE=$S psql -X -q -v ON_ERROR_STOP=1 -f "$f" >/dev/null
    done
    q "ALTER ROLE fddp_gateway CREATEDB" >/dev/null
    if PGDATABASE=$S psql -X -q -v ON_ERROR_STOP=1 -f "$R"/packages/db-schema/migrations/0025_gateway_role.sql >/tmp/h23-fc.log 2>&1; then
      echo "0025 applied despite an unsafe fddp_gateway"; exit 1; fi
    grep -q "fddp_gateway exists with an unsafe attribute" /tmp/h23-fc.log || { echo "unexpected error: $(tail -2 /tmp/h23-fc.log)"; exit 1; }
    want "$(PGDATABASE=$S q "SELECT has_table_privilege('fddp_gateway', 'tenants', 'SELECT')")" f
    echo "fddp_gateway: tenants SELECT and lookup_api_key_by_hash only; probes refused; unsafe role stops 0025" ;;
  ts-0004-writer)  # Task 22: the metrics writer reaches drift_metrics only through the stream functions
    tq() { PGPORT=5433 PGDATABASE=fddp_metrics q "$1"; }
    want "$(tq "SELECT has_table_privilege('fddp_metrics_app','drift_metrics','SELECT') OR has_table_privilege('fddp_metrics_app','drift_metrics','INSERT') OR has_table_privilege('fddp_metrics_app','drift_metrics','UPDATE') OR has_table_privilege('fddp_metrics_app','drift_metrics','DELETE')")" f
    want "$(tq "SELECT count(*) FROM show_chunks('drift_metrics') c WHERE has_table_privilege('fddp_metrics_app', c, 'SELECT') OR has_table_privilege('fddp_metrics_app', c, 'INSERT') OR has_table_privilege('fddp_metrics_app', c, 'UPDATE')")" 0
    want "$(tq "SELECT count(*) FROM pg_proc WHERE proname IN ('metrics_stream_window_exists','metrics_stream_window_rows','metrics_stream_upsert') AND prosecdef AND has_function_privilege('fddp_metrics_app', oid, 'EXECUTE')")" 3
    want "$(tq "SELECT has_function_privilege('fddp_metrics_reader','metrics_stream_upsert(uuid,uuid,text,text,timestamptz,timestamptz,double precision,bigint)','EXECUTE')")" f ;;
  db-0027-batch-role)  # Task 26: the batch worker's OLTP login: baseline statistics and the target list only; fail-closed
    want "$(q "SELECT rolcanlogin AND NOT (rolsuper OR rolbypassrls OR rolcreaterole OR rolcreatedb OR rolreplication) FROM pg_roles WHERE rolname = 'fddp_batch'")" t
    want "$(q "SELECT count(*) FROM pg_auth_members m JOIN pg_roles r ON r.oid = m.member WHERE r.rolname = 'fddp_batch'")" 0
    want "$(q "SELECT coalesce(string_agg(c.relname || ':' || p, ' ' ORDER BY c.relname, p), '') FROM pg_class c,
                 unnest(ARRAY['SELECT','INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER']) p
               WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r','p','v') AND has_table_privilege('fddp_batch', c.oid, p)")" ""
    want "$(q "SELECT string_agg(attname, ',' ORDER BY attname) FROM pg_attribute WHERE attrelid = 'baselines'::regclass AND attnum > 0 AND NOT attisdropped AND has_column_privilege('fddp_batch', 'baselines', attname, 'SELECT')")" "computed_stats,created_at,id,model_version_id,tenant_id"
    # Task 27 (0028) adds list_concept_targets for the same login.
    want "$(q "SELECT string_agg(proname, ' ' ORDER BY proname) FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND prosecdef AND has_function_privilege('fddp_batch', oid, 'EXECUTE')")" "concept_enqueue list_batch_targets list_concept_targets rolling_baselines_due"  # + Task 29 (0030), Task 39B (0040)
    want "$(q "SELECT has_function_privilege('fddp_app', 'list_batch_targets()', 'EXECUTE') OR has_function_privilege('fddp_gateway', 'list_batch_targets()', 'EXECUTE')")" f
    as() { PGUSER=fddp_batch PGPASSWORD=fddp_batch_local_only psql -X -q -v ON_ERROR_STOP=1 -tA "$@"; }
    T=$(q "INSERT INTO tenants (id, name, tier, region) VALUES (gen_random_uuid(), 'b26-probe', 'standard', 'us-east-1') RETURNING id")
    M=$(q "INSERT INTO models (tenant_id, name) VALUES ('$T', 'm') RETURNING id")
    V=$(q "INSERT INTO model_versions (model_id, tenant_id, version_label, feature_schema, status) VALUES ('$M', '$T', 'v1', '{\"x\":\"number\"}', 'active') RETURNING id")
    B=$(q "INSERT INTO baselines (model_version_id, tenant_id, type, reference_pointer) VALUES ('$V', '$T', 'static', 's3://b/k') RETURNING id")
    q "UPDATE baselines SET computed_stats = '{\"format_version\":1,\"features\":{}}' WHERE id = '$B'" >/dev/null
    cleanup() { q "DELETE FROM baselines WHERE tenant_id = '$T'; DELETE FROM model_versions WHERE tenant_id = '$T'; DELETE FROM models WHERE tenant_id = '$T'; DELETE FROM tenants WHERE id = '$T'" >/dev/null; }
    trap cleanup EXIT
    want "$(as -c "SELECT count(*) FROM list_batch_targets() WHERE tenant_id = '$T' AND model_version_id = '$V'")" 1
    q "UPDATE tenants SET status = 'suspended' WHERE id = '$T'" >/dev/null
    want "$(as -c "SELECT count(*) FROM list_batch_targets() WHERE tenant_id = '$T'")" 0  # suspended tenants are skipped
    want "$(as -c "SELECT count(*) FROM baselines")" 0  # no tenant: RLS hides every row
    want "$(as -c "BEGIN" -c "SELECT set_config('app.tenant_id', '$T', true)" -c "SELECT count(*) FROM baselines WHERE id = '$B'" -c "COMMIT" | tail -1)" 1
    for sql in "SELECT 1 FROM api_keys LIMIT 1" "SELECT reference_pointer FROM baselines LIMIT 1" "SELECT 1 FROM models LIMIT 1" \
               "BEGIN; SET LOCAL app.tenant_id = '$T'; UPDATE baselines SET computed_stats = NULL WHERE id = '$B'; COMMIT;"; do
      if as -c "$sql" >/dev/null 2>&1; then echo "fddp_batch can: $sql"; exit 1; fi
    done
    S=b26_failclosed_$$
    q "DROP DATABASE IF EXISTS $S" >/dev/null; q "CREATE DATABASE $S" >/dev/null
    restore() { cleanup; q "ALTER ROLE fddp_batch NOCREATEDB" >/dev/null; q "DROP DATABASE IF EXISTS $S" >/dev/null; }
    trap restore EXIT
    for f in $(ls "$R"/packages/db-schema/migrations/*.sql | sort); do
      case "$(basename "$f")" in 0027_*) break ;; esac
      PGDATABASE=$S psql -X -q -v ON_ERROR_STOP=1 -f "$f" >/dev/null
    done
    q "ALTER ROLE fddp_batch CREATEDB" >/dev/null
    if PGDATABASE=$S psql -X -q -v ON_ERROR_STOP=1 -f "$R"/packages/db-schema/migrations/0027_batch_worker.sql >/tmp/b26-fc.log 2>&1; then
      echo "0027 applied despite an unsafe fddp_batch"; exit 1; fi
    grep -q "fddp_batch exists with an unsafe attribute" /tmp/b26-fc.log || { echo "unexpected error: $(tail -2 /tmp/b26-fc.log)"; exit 1; }
    want "$(PGDATABASE=$S q "SELECT to_regprocedure('list_batch_targets()') IS NULL")" t
    echo "fddp_batch: baseline statistics columns and list_batch_targets only; probes refused; unsafe role stops 0027" ;;
  ts-0006-batch)  # Task 26: rollups table, batch writes and purge only through definer functions; the reader only through the view
    tq() { PGPORT=5433 PGDATABASE=fddp_metrics q "$1"; }
    tas() { local r=$1; shift; PGPORT=5433 PGDATABASE=fddp_metrics PGUSER=$r PGPASSWORD="${r}_local_only" psql -X -q -v ON_ERROR_STOP=1 -tA "$@"; }
    want "$(tq "SELECT count(*) FROM timescaledb_information.hypertables WHERE hypertable_name = 'drift_metrics_rollups'")" 1
    want "$(tq "SELECT relrowsecurity FROM pg_class WHERE oid = 'drift_metrics_rollups'::regclass")" t
    want "$(tq "SELECT rolcanlogin AND NOT (rolsuper OR rolbypassrls OR rolcreaterole OR rolcreatedb OR rolreplication) FROM pg_roles WHERE rolname = 'fddp_metrics_batch'")" t
    for r in fddp_metrics_batch fddp_metrics_app fddp_metrics_reader; do
      want "$(tq "SELECT has_table_privilege('$r','drift_metrics_rollups','SELECT') OR has_table_privilege('$r','drift_metrics_rollups','INSERT') OR has_table_privilege('$r','drift_metrics_rollups','UPDATE') OR has_table_privilege('$r','drift_metrics_rollups','DELETE')")" f
    done
    want "$(tq "SELECT has_table_privilege('fddp_metrics_batch','drift_metrics','SELECT') OR has_table_privilege('fddp_metrics_batch','drift_metrics','INSERT')")" f
    # (TimescaleDB keeps its own functions in public too: only ours are compared.)
    want "$(tq "SELECT string_agg(proname, ' ' ORDER BY proname) FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND prosecdef AND proname LIKE 'metrics\\_%' AND has_function_privilege('fddp_metrics_batch', oid, 'EXECUTE')")" "metrics_batch_upsert metrics_concept_replace metrics_concept_series metrics_purge metrics_rollup_upsert"  # + Task 27 (timeseries/0007)
    want "$(tq "SELECT has_function_privilege('fddp_metrics_app','metrics_purge(integer,integer)','EXECUTE') OR has_function_privilege('fddp_metrics_reader','metrics_purge(integer,integer)','EXECUTE')")" f
    want "$(tq "SELECT has_table_privilege('fddp_metrics_reader','drift_metrics_rollups_reader_v','SELECT')")" t
    T=$(tq "SELECT gen_random_uuid()"); O=$(tq "SELECT gen_random_uuid()"); V=$(tq "SELECT gen_random_uuid()")
    cleanup() { tq "DELETE FROM drift_metrics WHERE model_version_id = '$V'; DELETE FROM drift_metrics_rollups WHERE model_version_id = '$V'" >/dev/null; }
    trap cleanup EXIT
    W0="date_trunc('hour', now()) - interval '2 hours'"
    tas fddp_metrics_batch -c "BEGIN" -c "SELECT set_config('app.tenant_id', '$T', true)" \
      -c "SELECT metrics_batch_upsert('$T','$V','x','psi',$W0,$W0 + interval '5 minutes',0.1,10)" \
      -c "SELECT metrics_rollup_upsert('$T','$V','x','psi','1h',$W0,$W0 + interval '1 hour',0.2,100)" -c "COMMIT" >/dev/null
    want "$(tq "SELECT computed_by || ':' || sample_count FROM drift_metrics WHERE model_version_id = '$V'")" "batch:10"
    want "$(tq "SELECT resolution || ':' || sample_count FROM drift_metrics_rollups WHERE model_version_id = '$V'")" "1h:100"
    if tas fddp_metrics_batch -c "BEGIN" -c "SELECT set_config('app.tenant_id', '$T', true)" \
         -c "SELECT metrics_rollup_upsert('$O','$V','x','psi','1h',$W0,$W0 + interval '1 hour',0.2,100)" -c "COMMIT" >/dev/null 2>&1; then
      echo "fddp_metrics_batch wrote another tenant's rollup"; exit 1; fi
    if tas fddp_metrics_batch -c "SELECT metrics_rollup_upsert('$T','$V','x','psi','1h',$W0,$W0 + interval '1 hour',0.2,100)" >/dev/null 2>&1; then
      echo "fddp_metrics_batch wrote without a tenant"; exit 1; fi
    if tas fddp_metrics_batch -c "BEGIN" -c "SELECT set_config('app.tenant_id', '$T', true)" \
         -c "SELECT metrics_rollup_upsert('$T','$V','x','psi','1h',$W0,$W0 + interval '2 hours',0.2,100)" -c "COMMIT" >/dev/null 2>&1; then
      echo "a 1h rollup with a 2-hour window was accepted"; exit 1; fi
    for args in "1, 90" "14, 1" "60, 30" "NULL, 90"; do
      if tas fddp_metrics_batch -c "SELECT * FROM metrics_purge($args)" >/dev/null 2>&1; then echo "metrics_purge($args) accepted"; exit 1; fi
    done
    if tas fddp_metrics_batch -c "SELECT 1 FROM drift_metrics_rollups LIMIT 1" >/dev/null 2>&1; then echo "fddp_metrics_batch reads the rollups table"; exit 1; fi
    if tas fddp_metrics_reader -c "SELECT 1 FROM drift_metrics_rollups LIMIT 1" >/dev/null 2>&1; then echo "the reader reads the rollups table"; exit 1; fi
    want "$(tas fddp_metrics_reader -c "SELECT count(*) FROM drift_metrics_rollups_reader_v")" 0  # no verified tenant
    echo "rollups: hypertable with RLS; batch writes and purge only through definer functions, tenant-checked; purge horizons bounded; reader only through the view" ;;
  db-0028-performance-spec)  # Task 27: model_versions.performance_spec (objects only) and list_concept_targets for fddp_batch only
    want "$(q "SELECT data_type || ':' || is_nullable FROM information_schema.columns WHERE table_name = 'model_versions' AND column_name = 'performance_spec'")" "jsonb:YES"
    want "$(q "SELECT has_function_privilege('fddp_app', 'list_concept_targets()', 'EXECUTE') OR has_function_privilege('fddp_gateway', 'list_concept_targets()', 'EXECUTE') OR has_function_privilege('fddp_registry', 'list_concept_targets()', 'EXECUTE')")" f
    want "$(q "SELECT coalesce(string_agg(c.relname || ':' || p, ' ' ORDER BY c.relname, p), '') FROM pg_class c,
                 unnest(ARRAY['SELECT','INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER']) p
               WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r','p','v') AND has_table_privilege('fddp_batch', c.oid, p)")" ""
    want "$(q "SELECT has_column_privilege('fddp_registry', 'model_versions', 'performance_spec', 'UPDATE')")" t
    as() { PGUSER=fddp_batch PGPASSWORD=fddp_batch_local_only psql -X -q -v ON_ERROR_STOP=1 -tA "$@"; }
    T=$(q "INSERT INTO tenants (id, name, tier, region) VALUES (gen_random_uuid(), 'c27-probe', 'standard', 'us-east-1') RETURNING id")
    M=$(q "INSERT INTO models (tenant_id, name) VALUES ('$T', 'm') RETURNING id")
    SPEC='{"targets":[{"label":"y","task":"binary","positive":true,"threshold":0.5}]}'
    V=$(q "INSERT INTO model_versions (model_id, tenant_id, version_label, feature_schema, prediction_schema, status, performance_spec) VALUES ('$M', '$T', 'v1', '{\"x\":\"number\"}', '{\"y\":\"boolean\"}', 'active', '$SPEC') RETURNING id")
    V2=$(q "INSERT INTO model_versions (model_id, tenant_id, version_label, feature_schema, status) VALUES ('$M', '$T', 'v2', '{\"x\":\"number\"}', 'active') RETURNING id")
    cleanup() { q "DELETE FROM model_versions WHERE tenant_id = '$T'; DELETE FROM models WHERE tenant_id = '$T'; DELETE FROM tenants WHERE id = '$T'" >/dev/null; }
    trap cleanup EXIT
    want "$(as -c "SELECT count(*) || ':' || min(performance_spec->'targets'->0->>'label') FROM list_concept_targets() WHERE tenant_id = '$T'")" "1:y"  # v2 (no spec) is not listed
    q "UPDATE tenants SET status = 'suspended' WHERE id = '$T'" >/dev/null
    want "$(as -c "SELECT count(*) FROM list_concept_targets() WHERE tenant_id = '$T'")" 0  # suspended tenants are skipped
    for bad in "'[1]'" "'\"x\"'" "'3'"; do
      if q "UPDATE model_versions SET performance_spec = $bad WHERE id = '$V2'" >/dev/null 2>&1; then echo "performance_spec $bad was stored"; exit 1; fi
    done
    if as -c "SELECT performance_spec FROM model_versions LIMIT 1" >/dev/null 2>&1; then echo "fddp_batch reads model_versions"; exit 1; fi
    echo "performance_spec: JSON objects only; list_concept_targets for fddp_batch only, active tenants with a spec; fddp_batch has no table privilege" ;;
  ts-0007-concept)  # Task 27: metrics_concept_replace / metrics_concept_series for fddp_metrics_batch only, tenant-checked, bounded
    tq() { PGPORT=5433 PGDATABASE=fddp_metrics q "$1"; }
    tas() { local r=$1; shift; PGPORT=5433 PGDATABASE=fddp_metrics PGUSER=$r PGPASSWORD="${r}_local_only" psql -X -q -v ON_ERROR_STOP=1 -tA "$@"; }
    RS='metrics_concept_replace(uuid,uuid,text,timestamptz,text,text[],double precision[],bigint[])'
    SS='metrics_concept_series(uuid,uuid,text,text,timestamptz,timestamptz)'
    for r in fddp_metrics_app fddp_metrics_reader; do
      want "$(tq "SELECT has_function_privilege('$r','$RS','EXECUTE') OR has_function_privilege('$r','$SS','EXECUTE')")" f
    done
    want "$(tq "SELECT has_function_privilege('fddp_metrics_batch','$RS','EXECUTE') AND has_function_privilege('fddp_metrics_batch','$SS','EXECUTE')")" t
    T=$(tq "SELECT gen_random_uuid()"); O=$(tq "SELECT gen_random_uuid()"); V=$(tq "SELECT gen_random_uuid()")
    cleanup() { tq "DELETE FROM drift_metrics_rollups WHERE model_version_id = '$V'" >/dev/null; }
    trap cleanup EXIT
    D="date_trunc('day', now(), 'UTC') - interval '1 day'"
    inT() { tas fddp_metrics_batch -c "BEGIN" -c "SELECT set_config('app.tenant_id', '$T', true)" -c "$1" -c "COMMIT"; }
    inT "SELECT metrics_concept_replace('$T','$V','y',$D,'metrics',ARRAY['accuracy','label_count'],ARRAY[0.75,40]::float8[],ARRAY[40,40]::bigint[])" >/dev/null
    inT "SELECT metrics_concept_replace('$T','$V','y',$D,'cusum',ARRAY['cusum_accuracy'],ARRAY[1.5]::float8[],ARRAY[0]::bigint[])" >/dev/null
    want "$(tq "SELECT string_agg(metric_type || ':' || value || ':' || resolution, ' ' ORDER BY metric_type) FROM drift_metrics_rollups WHERE model_version_id = '$V'")" "accuracy:0.75:1d cusum_accuracy:1.5:1d label_count:40:1d"
    # a recomputed day is exact: accuracy disappears; the cusum kind is untouched
    inT "SELECT metrics_concept_replace('$T','$V','y',$D,'metrics',ARRAY['label_count'],ARRAY[41]::float8[],ARRAY[41]::bigint[])" >/dev/null
    want "$(tq "SELECT string_agg(metric_type || ':' || value, ' ' ORDER BY metric_type) FROM drift_metrics_rollups WHERE model_version_id = '$V'")" "cusum_accuracy:1.5 label_count:41"
    want "$(inT "SELECT count(*) FROM metrics_concept_series('$T','$V','y','label_count',$D - interval '89 days',$D)" | tail -1)" 1
    for bad in "'$O','$V','y',$D,'metrics',ARRAY['accuracy'],ARRAY[0.5]::float8[],ARRAY[1]::bigint[]" \
               "'$T','$V','y',$D,'metrics',ARRAY['cusum_accuracy'],ARRAY[0.5]::float8[],ARRAY[1]::bigint[]" \
               "'$T','$V','y',$D,'metrics',ARRAY['psi'],ARRAY[0.5]::float8[],ARRAY[1]::bigint[]" \
               "'$T','$V','y',$D,'metrics',ARRAY['accuracy'],ARRAY['NaN']::float8[],ARRAY[1]::bigint[]" \
               "'$T','$V','y',$D,'metrics',ARRAY['accuracy'],ARRAY[0.5]::float8[],ARRAY[-1]::bigint[]" \
               "'$T','$V','y',$D + interval '1 hour','metrics',ARRAY['accuracy'],ARRAY[0.5]::float8[],ARRAY[1]::bigint[]" \
               "'$T','$V','y',$D,'metrics',ARRAY['accuracy','f1'],ARRAY[0.5]::float8[],ARRAY[1]::bigint[]" \
               "'$T','$V','y',$D,'other',ARRAY[]::text[],ARRAY[]::float8[],ARRAY[]::bigint[]"; do
      if inT "SELECT metrics_concept_replace($bad)" >/dev/null 2>&1; then echo "metrics_concept_replace($bad) accepted"; exit 1; fi
    done
    if tas fddp_metrics_batch -c "SELECT metrics_concept_replace('$T','$V','y',$D,'metrics',ARRAY['accuracy'],ARRAY[0.5]::float8[],ARRAY[1]::bigint[])" >/dev/null 2>&1; then
      echo "metrics_concept_replace without a tenant accepted"; exit 1; fi
    for bad in "'$T','$V','y','psi',$D - interval '1 day',$D" "'$T','$V','y','accuracy',$D - interval '400 days',$D" "'$O','$V','y','accuracy',$D - interval '1 day',$D"; do
      if inT "SELECT count(*) FROM metrics_concept_series($bad)" >/dev/null 2>&1; then echo "metrics_concept_series($bad) accepted"; exit 1; fi
    done
    echo "concept rows: replaced per day and kind, tenant-checked, names, values, counts and days bounded; series tenant-checked, concept names, at most 366 days; EXECUTE for fddp_metrics_batch only" ;;
  db-0029-backfill)  # Task 28: reprocess_jobs (RLS + restrictive policy), the registry's and query's narrow grants, fddp_backfill definer-only; fail-closed
    CUT="fddp_registry fddp_ingestion fddp_baseline fddp_query fddp_alert_rules fddp_notification"
    want "$(q "SELECT relrowsecurity FROM pg_class WHERE oid = 'reprocess_jobs'::regclass")" t
    want "$(q "SELECT count(*) FROM pg_policies WHERE tablename = 'reprocess_jobs' AND policyname = 'tenant_isolation' AND qual LIKE '%app.tenant_id%'")" 1
    want "$(q "SELECT count(*) FROM pg_policies WHERE tablename = 'reprocess_jobs' AND policyname = 'tenant_assertion' AND permissive = 'RESTRICTIVE' AND roles @> string_to_array('$CUT', ' ')::name[]")" 1
    want "$(q "SELECT rolcanlogin AND NOT (rolsuper OR rolbypassrls OR rolcreaterole OR rolcreatedb OR rolreplication) FROM pg_roles WHERE rolname = 'fddp_backfill'")" t
    want "$(q "SELECT count(*) FROM pg_auth_members m JOIN pg_roles r ON r.oid = m.member WHERE r.rolname = 'fddp_backfill'")" 0
    want "$(q "SELECT coalesce(string_agg(c.relname || ':' || p, ' ' ORDER BY c.relname, p), '') FROM pg_class c,
                 unnest(ARRAY['SELECT','INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER']) p
               WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r','p','v') AND has_table_privilege('fddp_backfill', c.oid, p)")" ""
    want "$(q "SELECT string_agg(proname, ' ' ORDER BY proname) FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND prosecdef AND has_function_privilege('fddp_backfill', oid, 'EXECUTE')")" \
      "backfill_claim_jobs backfill_expired_jobs backfill_job_finish backfill_job_inputs backfill_job_progress backfill_mark_purged backfill_running_jobs"
    want "$(q "SELECT bool_or(has_function_privilege(r, 'backfill_claim_jobs(integer)', 'EXECUTE')) FROM unnest(ARRAY['fddp_app','fddp_registry','fddp_batch','fddp_gateway','fddp_query']) r")" f
    want "$(q "SELECT string_agg(attname, ',' ORDER BY attname) FROM pg_attribute WHERE attrelid = 'reprocess_jobs'::regclass AND attnum > 0 AND NOT attisdropped AND has_column_privilege('fddp_registry', 'reprocess_jobs', attname, 'UPDATE')")" "cancel_requested,expires_at,finished_at,status"
    want "$(q "SELECT string_agg(attname, ',' ORDER BY attname) FROM pg_attribute WHERE attrelid = 'reprocess_jobs'::regclass AND attnum > 0 AND NOT attisdropped AND has_column_privilege('fddp_query', 'reprocess_jobs', attname, 'SELECT')")" "id,model_version_id,tenant_id"
    want "$(q "SELECT has_table_privilege('fddp_registry', 'reprocess_jobs', 'DELETE') OR has_table_privilege('fddp_query', 'reprocess_jobs', 'SELECT')")" f
    as() { PGUSER=fddp_backfill PGPASSWORD=fddp_backfill_local_only psql -X -q -v ON_ERROR_STOP=1 -tA "$@"; }
    STATS='{"format_version":1,"features":{}}'
    mk() {  # mk <name> -> "tenant model version baseline"
      local t m v b
      t=$(q "INSERT INTO tenants (id, name, tier, region) VALUES (gen_random_uuid(), '$1', 'standard', 'us-east-1') RETURNING id")
      m=$(q "INSERT INTO models (tenant_id, name) VALUES ('$t', 'm') RETURNING id")
      v=$(q "INSERT INTO model_versions (model_id, tenant_id, version_label, feature_schema, status) VALUES ('$m', '$t', 'v1', '{\"x\":\"number\"}', 'active') RETURNING id")
      b=$(q "INSERT INTO baselines (model_version_id, tenant_id, type, reference_pointer) VALUES ('$v', '$t', 'static', 's3://b/k') RETURNING id")
      q "UPDATE baselines SET computed_stats = '$STATS' WHERE id = '$b'" >/dev/null
      echo "$t $m $v $b"
    }
    read -r T TM TV TB <<<"$(mk f28-t)"; read -r T2 T2M T2V T2B <<<"$(mk f28-t2)"; read -r S SM SV SB <<<"$(mk f28-s)"
    q "UPDATE tenants SET status = 'suspended' WHERE id = '$S'" >/dev/null
    job() { q "INSERT INTO reprocess_jobs (tenant_id, model_id, model_version_id, baseline_id, from_day, to_day, days_total, created_at)
               VALUES ('$1', '$2', '$3', '$4', current_date - 3, current_date - 1, 3, now() - make_interval(secs => $5)) RETURNING id"; }
    J1=$(job "$T" "$TM" "$TV" "$TB" 30); J2=$(job "$T" "$TM" "$TV" "$TB" 20); J3=$(job "$T2" "$T2M" "$T2V" "$T2B" 10); J4=$(job "$S" "$SM" "$SV" "$SB" 40)
    cleanup() { for x in "$T" "$T2" "$S"; do q "DELETE FROM reprocess_jobs WHERE tenant_id = '$x'; DELETE FROM baselines WHERE tenant_id = '$x'; DELETE FROM model_versions WHERE tenant_id = '$x'; DELETE FROM models WHERE tenant_id = '$x'; DELETE FROM tenants WHERE id = '$x'" >/dev/null; done; }
    trap cleanup EXIT
    # claims: oldest first, one running job per tenant, suspended tenants skipped
    want "$(as -c "SELECT string_agg(job_id::text, ' ' ORDER BY job_id) FROM backfill_claim_jobs(64) WHERE tenant_id IN ('$T','$T2','$S')")" "$(printf '%s\n' "$J1" "$J3" | LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//')"
    want "$(as -c "SELECT count(*) FROM backfill_claim_jobs(64) WHERE tenant_id IN ('$T','$T2','$S')")" 0
    want "$(as -c "SELECT count(*) FROM backfill_running_jobs() WHERE job_id IN ('$J1','$J3')")" 2
    want "$(as -c "SELECT baseline_id || '|' || (computed_stats IS NOT NULL) || '|' || days_done || '|' || status || '|' || coalesce(raw_archive_days::text, 'none') FROM backfill_job_inputs('$J1')")" "$TB|true|0|running|none"
    q "UPDATE tenants SET retention_policy = '{\"version\":1,\"raw_archive_days\":30}' WHERE id = '$T'" >/dev/null
    want "$(as -c "SELECT raw_archive_days FROM backfill_job_inputs('$J1')")" 30
    want "$(as -c "SELECT backfill_job_progress('$J1', 1)")" f
    want "$(as -c "SELECT coalesce(backfill_job_progress('$J2', 1)::text, 'null')")" null  # not running
    q "UPDATE reprocess_jobs SET cancel_requested = true WHERE id = '$J1'" >/dev/null
    want "$(as -c "SELECT backfill_job_progress('$J1', 2)")" t
    want "$(as -c "SELECT backfill_job_progress('$J1', 1)" >/dev/null; q "SELECT days_done FROM reprocess_jobs WHERE id = '$J1'")" 2  # never backwards
    for bad in "'$J1', 'failed', NULL, NULL, 90" "'$J1', 'completed', 'x', NULL, 90" "'$J1', 'done', NULL, NULL, 90" "'$J1', 'completed', NULL, NULL, 0"; do
      if as -c "SELECT backfill_job_finish($bad)" >/dev/null 2>&1; then echo "backfill_job_finish($bad) accepted"; exit 1; fi
    done
    want "$(as -c "SELECT backfill_job_finish('$J1', 'failed', 'day_failed', current_date - 2, 90)")" t
    want "$(q "SELECT status || '|' || error_code || '|' || (finished_at IS NOT NULL) || '|' || (expires_at > now() + interval '89 days')  FROM reprocess_jobs WHERE id = '$J1'")" "failed|day_failed|true|true"
    want "$(as -c "SELECT backfill_job_finish('$J1', 'completed', NULL, NULL, 90)")" f  # only from running
    want "$(as -c "SELECT string_agg(job_id::text, ' ') FROM backfill_claim_jobs(64) WHERE tenant_id = '$T'")" "$J2"
    # expiry
    q "UPDATE reprocess_jobs SET expires_at = now() - interval '1 minute' WHERE id = '$J1'" >/dev/null
    want "$(as -c "SELECT count(*) FROM backfill_expired_jobs(1000) WHERE job_id = '$J1'")" 1
    want "$(as -c "SELECT backfill_mark_purged(ARRAY['$J1']::uuid[])")" 1
    want "$(as -c "SELECT count(*) FROM backfill_expired_jobs(1000) WHERE job_id = '$J1'")" 0
    for sql in "SELECT * FROM backfill_claim_jobs(0)" "SELECT * FROM backfill_claim_jobs(65)" "SELECT 1 FROM reprocess_jobs LIMIT 1" \
               "SELECT 1 FROM baselines LIMIT 1" "UPDATE reprocess_jobs SET status = 'completed' WHERE id = '$J2'"; do
      if as -c "$sql" >/dev/null 2>&1; then echo "fddp_backfill can: $sql"; exit 1; fi
    done
    # the table refuses inconsistent rows, whoever writes them
    for vals in "current_date - 3, current_date - 1, 2" "current_date - 1, current_date - 3, 3" "current_date - 400, current_date, 401"; do
      if q "INSERT INTO reprocess_jobs (tenant_id, model_id, model_version_id, baseline_id, from_day, to_day, days_total) VALUES ('$T', '$TM', '$TV', '$TB', $vals)" >/dev/null 2>&1; then
        echo "reprocess_jobs accepted ($vals)"; exit 1; fi
    done
    if q "UPDATE reprocess_jobs SET status = 'bogus' WHERE id = '$J4'" >/dev/null 2>&1; then echo "status bogus accepted"; exit 1; fi
    if q "UPDATE reprocess_jobs SET status = 'cancelled' WHERE id = '$J4'" >/dev/null 2>&1; then echo "cancelled without finished_at accepted"; exit 1; fi
    S2=f28_failclosed_$$
    q "DROP DATABASE IF EXISTS $S2" >/dev/null; q "CREATE DATABASE $S2" >/dev/null
    restore() { cleanup; q "ALTER ROLE fddp_backfill NOCREATEDB" >/dev/null; q "DROP DATABASE IF EXISTS $S2" >/dev/null; }
    trap restore EXIT
    for f in $(ls "$R"/packages/db-schema/migrations/*.sql | sort); do
      case "$(basename "$f")" in 0029_*) break ;; esac
      PGDATABASE=$S2 psql -X -q -v ON_ERROR_STOP=1 -f "$f" >/dev/null
    done
    q "ALTER ROLE fddp_backfill CREATEDB" >/dev/null
    if PGDATABASE=$S2 psql -X -q -v ON_ERROR_STOP=1 -f "$R"/packages/db-schema/migrations/0029_backfill.sql >/tmp/f28-fc.log 2>&1; then
      echo "0029 applied despite an unsafe fddp_backfill"; exit 1; fi
    grep -q "fddp_backfill exists with an unsafe attribute" /tmp/f28-fc.log || { echo "unexpected error: $(tail -2 /tmp/f28-fc.log)"; exit 1; }
    want "$(PGDATABASE=$S2 q "SELECT to_regclass('reprocess_jobs') IS NULL")" t
    echo "reprocess_jobs: RLS + restrictive policy for the six; registry UPDATE of status/cancel/finish/expiry only, query reads id/tenant/version; fddp_backfill definer functions only (claims one per active tenant, progress forward, outcome once, expiry); unsafe role stops 0029" ;;
  ts-0008-reprocess)  # Task 28: drift_metrics_reprocess written only through definer functions by fddp_metrics_backfill, tenant-checked, exact per job-day; the reader only through the view
    tq() { PGPORT=5433 PGDATABASE=fddp_metrics q "$1"; }
    tas() { local r=$1; shift; PGPORT=5433 PGDATABASE=fddp_metrics PGUSER=$r PGPASSWORD="${r}_local_only" psql -X -q -v ON_ERROR_STOP=1 -tA "$@"; }
    want "$(tq "SELECT count(*) FROM timescaledb_information.hypertables WHERE hypertable_name = 'drift_metrics_reprocess'")" 1
    want "$(tq "SELECT relrowsecurity FROM pg_class WHERE oid = 'drift_metrics_reprocess'::regclass")" t
    want "$(tq "SELECT rolcanlogin AND NOT (rolsuper OR rolbypassrls OR rolcreaterole OR rolcreatedb OR rolreplication) FROM pg_roles WHERE rolname = 'fddp_metrics_backfill'")" t
    for r in fddp_metrics_backfill fddp_metrics_batch fddp_metrics_app fddp_metrics_reader; do
      want "$(tq "SELECT has_table_privilege('$r','drift_metrics_reprocess','SELECT') OR has_table_privilege('$r','drift_metrics_reprocess','INSERT') OR has_table_privilege('$r','drift_metrics_reprocess','UPDATE') OR has_table_privilege('$r','drift_metrics_reprocess','DELETE')")" f
    done
    for tb in drift_metrics drift_metrics_rollups; do
      want "$(tq "SELECT has_table_privilege('fddp_metrics_backfill','$tb','SELECT') OR has_table_privilege('fddp_metrics_backfill','$tb','INSERT')")" f
    done
    want "$(tq "SELECT string_agg(proname, ' ' ORDER BY proname) FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND prosecdef AND proname LIKE 'metrics\\_%' AND has_function_privilege('fddp_metrics_backfill', oid, 'EXECUTE')")" "metrics_reprocess_purge metrics_reprocess_replace_day"
    want "$(tq "SELECT has_function_privilege('fddp_metrics_batch','metrics_reprocess_purge(uuid[])','EXECUTE') OR has_function_privilege('fddp_metrics_reader','metrics_reprocess_purge(uuid[])','EXECUTE')")" f
    want "$(tq "SELECT has_table_privilege('fddp_metrics_reader','drift_metrics_reprocess_reader_v','SELECT')")" t
    T=$(tq "SELECT gen_random_uuid()"); O=$(tq "SELECT gen_random_uuid()"); V=$(tq "SELECT gen_random_uuid()"); J=$(tq "SELECT gen_random_uuid()"); B=$(tq "SELECT gen_random_uuid()")
    cleanup() { tq "DELETE FROM drift_metrics_reprocess WHERE model_version_id = '$V'" >/dev/null; }
    trap cleanup EXIT
    D="date_trunc('day', now(), 'UTC') - interval '1 day'"
    inT() { tas fddp_metrics_backfill -c "BEGIN" -c "SELECT set_config('app.tenant_id', '$T', true)" -c "$1" -c "COMMIT"; }
    rp() { echo "SELECT metrics_reprocess_replace_day($1)"; }
    A3="ARRAY['x','x','x'], ARRAY['psi','psi','psi'], ARRAY['5m','1h','1d'], ARRAY[$D, $D, $D], ARRAY[0.1,0.2,0.3]::float8[], ARRAY[5,50,500]::bigint[]"
    inT "$(rp "'$T','$J','$V','$B',$D,$A3")" >/dev/null
    want "$(tq "SELECT string_agg(resolution || ':' || value || ':' || sample_count || ':' || (window_end - window_start), ' ' ORDER BY resolution) FROM drift_metrics_reprocess WHERE job_id = '$J'")" "1d:0.3:500:1 day 1h:0.2:50:01:00:00 5m:0.1:5:00:05:00"
    # a recomputed job-day is exact
    inT "$(rp "'$T','$J','$V','$B',$D,ARRAY['x'],ARRAY['ks'],ARRAY['1d'],ARRAY[$D],ARRAY[0.4]::float8[],ARRAY[9]::bigint[]")" >/dev/null
    want "$(tq "SELECT string_agg(metric_type || ':' || value, ' ') FROM drift_metrics_reprocess WHERE job_id = '$J'")" "ks:0.4"
    for bad in "'$O','$J','$V','$B',$D,ARRAY['x'],ARRAY['psi'],ARRAY['1d'],ARRAY[$D],ARRAY[0.1]::float8[],ARRAY[1]::bigint[]" \
               "'$T','$J','$O','$B',$D,ARRAY['x'],ARRAY['psi'],ARRAY['1d'],ARRAY[$D],ARRAY[0.1]::float8[],ARRAY[1]::bigint[]" \
               "'$T','$J','$V','$B',$D,ARRAY['x'],ARRAY['accuracy'],ARRAY['1d'],ARRAY[$D],ARRAY[0.1]::float8[],ARRAY[1]::bigint[]" \
               "'$T','$J','$V','$B',$D,ARRAY['x'],ARRAY['psi'],ARRAY['2h'],ARRAY[$D],ARRAY[0.1]::float8[],ARRAY[1]::bigint[]" \
               "'$T','$J','$V','$B',$D,ARRAY['x'],ARRAY['psi'],ARRAY['1h'],ARRAY[$D + interval '1 day'],ARRAY[0.1]::float8[],ARRAY[1]::bigint[]" \
               "'$T','$J','$V','$B',$D,ARRAY['x'],ARRAY['psi'],ARRAY['1d'],ARRAY[$D],ARRAY['NaN']::float8[],ARRAY[1]::bigint[]" \
               "'$T','$J','$V','$B',$D,ARRAY['x'],ARRAY['psi'],ARRAY['1d'],ARRAY[$D],ARRAY[0.1]::float8[],ARRAY[-1]::bigint[]" \
               "'$T','$J','$V','$B',$D + interval '1 hour',ARRAY['x'],ARRAY['psi'],ARRAY['1h'],ARRAY[$D + interval '1 hour'],ARRAY[0.1]::float8[],ARRAY[1]::bigint[]" \
               "'$T','$J','$V','$B',$D,ARRAY['x','y'],ARRAY['psi'],ARRAY['1d'],ARRAY[$D],ARRAY[0.1]::float8[],ARRAY[1]::bigint[]"; do
      if inT "$(rp "$bad")" >/dev/null 2>&1; then echo "metrics_reprocess_replace_day($bad) accepted"; exit 1; fi
    done
    if tas fddp_metrics_backfill -c "$(rp "'$T','$J','$V','$B',$D,ARRAY['x'],ARRAY['psi'],ARRAY['1d'],ARRAY[$D],ARRAY[0.1]::float8[],ARRAY[1]::bigint[]")" >/dev/null 2>&1; then
      echo "metrics_reprocess_replace_day without a tenant accepted"; exit 1; fi
    if tas fddp_metrics_backfill -c "SELECT 1 FROM drift_metrics_reprocess LIMIT 1" >/dev/null 2>&1; then echo "fddp_metrics_backfill reads the table"; exit 1; fi
    if tas fddp_metrics_reader -c "SELECT 1 FROM drift_metrics_reprocess LIMIT 1" >/dev/null 2>&1; then echo "the reader reads the table"; exit 1; fi
    want "$(tas fddp_metrics_reader -c "SELECT count(*) FROM drift_metrics_reprocess_reader_v")" 0  # no verified tenant
    want "$(tas fddp_metrics_backfill -c "SELECT metrics_reprocess_purge(ARRAY['$J']::uuid[])")" 1
    want "$(tq "SELECT count(*) FROM drift_metrics_reprocess WHERE job_id = '$J'")" 0
    echo "reprocess rows: hypertable with RLS; written per job-day exactly through definer functions, tenant-checked, one version per job, rows inside the day, data-drift names, bounded; purge by job; reader only through the view" ;;
  db-0030-concept-queue)  # Task 29: concept_evaluation_queue (RLS), enqueue for fddp_batch only, claim/finish for fddp_alert_engine only; no table privilege
    want "$(q "SELECT relrowsecurity FROM pg_class WHERE oid = 'concept_evaluation_queue'::regclass")" t
    want "$(q "SELECT count(*) FROM pg_policies WHERE tablename = 'concept_evaluation_queue' AND policyname = 'tenant_isolation' AND qual LIKE '%app.tenant_id%'")" 1
    want "$(q "SELECT bool_or(has_table_privilege(r, 'concept_evaluation_queue', p)) FROM unnest(ARRAY['fddp_app','fddp_batch','fddp_alert_engine','fddp_alert_rules','fddp_registry','fddp_query']) r,
                 unnest(ARRAY['SELECT','INSERT','UPDATE','DELETE']) p")" f
    want "$(q "SELECT string_agg(proname, ' ' ORDER BY proname) FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND prosecdef AND proname LIKE 'concept\\_%' AND has_function_privilege('fddp_alert_engine', oid, 'EXECUTE')")" "concept_queue_claim concept_queue_finish"
    want "$(q "SELECT has_function_privilege('fddp_alert_engine', 'concept_enqueue(uuid,uuid,text,date,jsonb)', 'EXECUTE') OR has_function_privilege('fddp_batch', 'concept_queue_claim(integer)', 'EXECUTE') OR has_function_privilege('fddp_app', 'concept_enqueue(uuid,uuid,text,date,jsonb)', 'EXECUTE')")" f
    asb() { PGUSER=fddp_batch PGPASSWORD=fddp_batch_local_only psql -X -q -v ON_ERROR_STOP=1 -tA "$@"; }
    ase() { PGUSER=fddp_alert_engine PGPASSWORD=fddp_alert_engine_local_only psql -X -q -v ON_ERROR_STOP=1 -tA "$@"; }
    T=$(q "INSERT INTO tenants (id, name, tier, region) VALUES (gen_random_uuid(), 'm29-probe', 'standard', 'us-east-1') RETURNING id")
    O=$(q "INSERT INTO tenants (id, name, tier, region) VALUES (gen_random_uuid(), 'm29-other', 'standard', 'us-east-1') RETURNING id")
    M=$(q "INSERT INTO models (tenant_id, name) VALUES ('$T', 'm') RETURNING id")
    V=$(q "INSERT INTO model_versions (model_id, tenant_id, version_label, feature_schema, status) VALUES ('$M', '$T', 'v1', '{\"x\":\"number\"}', 'active') RETURNING id")
    cleanup() { q "DELETE FROM concept_evaluation_queue WHERE tenant_id IN ('$T','$O'); DELETE FROM model_versions WHERE tenant_id = '$T'; DELETE FROM models WHERE tenant_id = '$T'; DELETE FROM tenants WHERE id IN ('$T','$O')" >/dev/null; }
    trap cleanup EXIT
    D="current_date - 1"
    want "$(asb -c "SELECT concept_enqueue('$T', '$V', 'y', $D, '{\"accuracy\": 0.5, \"cusum_accuracy\": 6}')")" t
    want "$(asb -c "SELECT concept_enqueue('$T', '$V', 'y', $D, '{\"cusum_accuracy\": 6, \"accuracy\": 0.5}')")" f  # same values, any key order
    want "$(asb -c "SELECT concept_enqueue('$T', '$V', 'y', $D, '{\"accuracy\": 0.4}')")" t                        # a revision is new
    for bad in "'$O', '$V', 'y', $D, '{\"accuracy\": 0.5}'" "'$T', '$V', 'y', $D, '{\"psi\": 0.5}'" "'$T', '$V', 'y', $D, '{\"accuracy\": \"x\"}'" \
               "'$T', '$V', 'y', $D, '{}'" "'$T', '$V', '', $D, '{\"accuracy\": 0.5}'" "'$T', '$V', 'y', current_date - 500, '{\"accuracy\": 0.5}'" \
               "'$T', '$V', 'y', $D, '[1]'"; do
      if asb -c "SELECT concept_enqueue($bad)" >/dev/null 2>&1; then echo "concept_enqueue($bad) accepted"; exit 1; fi
    done
    # claims: oldest first, only unprocessed, then finished once
    CL=$(ase -c "SELECT string_agg(id::text || ':' || attempts, ' ' ORDER BY id) FROM concept_queue_claim(100) WHERE tenant_id = '$T'")
    [ "$(wc -w <<<"$CL")" = 2 ] || { echo "claimed: $CL"; exit 1; }
    want "$(ase -c "SELECT count(*) FROM concept_queue_claim(100) WHERE tenant_id = '$T'")" 0  # claimed rows are not claimed again within 10 minutes
    I1=$(cut -d' ' -f1 <<<"$CL" | cut -d: -f1); I2=$(cut -d' ' -f2 <<<"$CL" | cut -d: -f1)
    want "$(ase -c "SELECT concept_queue_finish('$I1', NULL)")" t
    want "$(ase -c "SELECT concept_queue_finish('$I1', NULL)")" f   # once
    want "$(ase -c "SELECT concept_queue_finish('$I2', 'audit_rejected')")" t
    if ase -c "SELECT concept_queue_finish('$I2', 'Bad Code')" >/dev/null 2>&1; then echo "a malformed error code was accepted"; exit 1; fi
    want "$(q "SELECT count(*) || '|' || count(*) FILTER (WHERE error_code = 'audit_rejected') FROM concept_evaluation_queue WHERE tenant_id = '$T' AND processed_at IS NOT NULL")" "2|1"
    # an expired claim is retried; at most 20 attempts
    want "$(asb -c "SELECT concept_enqueue('$T', '$V', 'y', $D, '{\"accuracy\": 0.3}')")" t
    want "$(ase -c "SELECT count(*) FROM concept_queue_claim(100) WHERE tenant_id = '$T'")" 1
    q "UPDATE concept_evaluation_queue SET claimed_at = now() - interval '11 minutes' WHERE tenant_id = '$T' AND processed_at IS NULL" >/dev/null
    want "$(ase -c "SELECT attempts FROM concept_queue_claim(100) WHERE tenant_id = '$T'")" 2
    q "UPDATE concept_evaluation_queue SET claimed_at = now() - interval '11 minutes', attempts = 20 WHERE tenant_id = '$T' AND processed_at IS NULL" >/dev/null
    want "$(ase -c "SELECT count(*) FROM concept_queue_claim(100) WHERE tenant_id = '$T'")" 0
    for sql in "SELECT 1 FROM concept_evaluation_queue LIMIT 1" "SELECT * FROM concept_queue_claim(0)" "SELECT * FROM concept_queue_claim(101)"; do
      if ase -c "$sql" >/dev/null 2>&1; then echo "fddp_alert_engine can: $sql"; exit 1; fi
    done
    if asb -c "SELECT 1 FROM concept_evaluation_queue LIMIT 1" >/dev/null 2>&1; then echo "fddp_batch reads the queue"; exit 1; fi
    echo "concept_evaluation_queue: RLS; enqueue for fddp_batch only (concept names, finite numbers, the tenant's version, days within 400; same values once); claim/finish for fddp_alert_engine only (oldest first, expired claims retried, at most 20 attempts, finished once); no table privilege" ;;
  ts-migrate)
    (cd "$R" && TIMESCALE_HOST=localhost TIMESCALE_PORT=5433 TIMESCALE_USER=fddp_dev TIMESCALE_PASSWORD=fddp_dev_local_only TIMESCALE_DB=fddp_metrics bash packages/db-schema/timeseries/migrate.sh)
    want "$(PGPORT=5433 PGDATABASE=fddp_metrics q "SELECT count(*) FROM timescaledb_information.hypertables WHERE hypertable_name='drift_metrics'")" 1 ;;
  db-0031-worker-logins)  # Task 30: five worker logins with no table privilege, only their own definer functions; probes with each password
    W5="fddp_notification_router fddp_dispatch fddp_stream fddp_audit_writer fddp_baseline_stats"
    for r in $W5; do
      want "$(q "SELECT rolcanlogin AND NOT (rolsuper OR rolbypassrls OR rolcreaterole OR rolcreatedb OR rolreplication) FROM pg_roles WHERE rolname = '$r'")" t
      want "$(q "SELECT coalesce(string_agg(c.relname, ' ' ORDER BY c.relname), '') FROM pg_class c
                  WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r','p','v','m','S')
                    AND CASE WHEN c.relkind = 'S' THEN has_sequence_privilege('$r', c.oid, 'USAGE, SELECT, UPDATE')
                             ELSE has_table_privilege('$r', c.oid, 'SELECT, INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER')
                                  OR has_any_column_privilege('$r', c.oid, 'SELECT, INSERT, UPDATE, REFERENCES') END")" ""
    done
    # execute matrix over the 0031 functions (and 0022's discovery function)
    FN="router_alert_known router_alert_channels router_create_dispatch dispatch_lock dispatch_channel dispatch_model dispatch_fail_unsent dispatch_claim dispatch_record dispatch_enqueue notification_quarantine_add stream_latest_baseline audit_pointer_add audit_sink_quarantine_add baseline_stats_schema baseline_stats_done baseline_stats_failed list_baselines_pending_stats"
    can() { q "SELECT coalesce(string_agg(proname, ' ' ORDER BY proname), '') FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND prosecdef
                 AND proname = ANY (string_to_array('$FN', ' ')) AND has_function_privilege('$1', oid, 'EXECUTE')"; }
    want "$(can fddp_notification_router)" "notification_quarantine_add router_alert_channels router_alert_known router_create_dispatch"
    want "$(can fddp_dispatch)" "dispatch_channel dispatch_claim dispatch_enqueue dispatch_fail_unsent dispatch_lock dispatch_model dispatch_record notification_quarantine_add"
    want "$(can fddp_stream)" "stream_latest_baseline"
    want "$(can fddp_audit_writer)" "audit_pointer_add audit_sink_quarantine_add"
    want "$(can fddp_baseline_stats)" "baseline_stats_done baseline_stats_failed baseline_stats_schema list_baselines_pending_stats"
    want "$(can fddp_notification)" "notification_quarantine_add"
    want "$(can fddp_app)" "baseline_stats_done baseline_stats_failed baseline_stats_schema dispatch_channel dispatch_claim dispatch_enqueue dispatch_fail_unsent dispatch_lock dispatch_model dispatch_record notification_quarantine_add router_alert_channels router_alert_known router_create_dispatch stream_latest_baseline"
    for r in fddp_alert_engine fddp_registry fddp_query fddp_batch fddp_gateway; do want "$(can $r)" ""; done
    # probes, each login with its own password only
    as() { local r=$1; shift; PGUSER=$r PGPASSWORD="${r}_local_only" psql -X -q -v ON_ERROR_STOP=1 -tA "$@"; }
    refused() { if as "$1" -c "$2" >/dev/null 2>&1; then echo "$1 was allowed: $2"; exit 1; fi; }
    T=$(q "SELECT gen_random_uuid()"); U=$(q "SELECT gen_random_uuid()")
    q "INSERT INTO tenants (id, name, tier, region) VALUES ('$T', 'w30-t', 'standard', 'us-east-1'), ('$U', 'w30-u', 'standard', 'us-east-1')" >/dev/null
    cleanup() { q "DELETE FROM notification_outbox WHERE tenant_id IN ('$T','$U'); DELETE FROM notification_dispatches WHERE tenant_id IN ('$T','$U');
                   DELETE FROM alerts WHERE tenant_id IN ('$T','$U'); DELETE FROM alert_rules WHERE tenant_id IN ('$T','$U');
                   DELETE FROM notification_channels WHERE tenant_id IN ('$T','$U'); DELETE FROM baselines WHERE tenant_id IN ('$T','$U');
                   DELETE FROM model_versions WHERE tenant_id IN ('$T','$U'); DELETE FROM models WHERE tenant_id IN ('$T','$U');
                   DELETE FROM tenants WHERE id IN ('$T','$U')" >/dev/null 2>&1 || true; }
    trap cleanup EXIT
    for x in "$T t" "$U u"; do
      set -- $x
      q "INSERT INTO models (id, tenant_id, name) VALUES ('$1', '$1', 'w30');
         INSERT INTO model_versions (id, model_id, tenant_id, version_label, feature_schema, status) VALUES ('$1', '$1', '$1', 'v1', '{\"x\":\"number\"}', 'active');
         INSERT INTO alert_rules (id, model_version_id, tenant_id, feature_name, metric_type, threshold, comparison, enabled) VALUES ('$1', '$1', '$1', 'x', 'psi', 0.2, 'gt', true);
         INSERT INTO alerts (id, alert_rule_id, tenant_id, severity, status) VALUES ('$1', '$1', '$1', 'warning', 'new');
         INSERT INTO notification_channels (id, tenant_id, type, config, verified) VALUES ('$1', '$1', 'email', '{\"recipient\":\"$2@example.com\"}', true);
         INSERT INTO baselines (model_version_id, tenant_id, type, reference_pointer, computed_stats) VALUES ('$1', '$1', 'static', 's3://b/k', '{\"x\":{}}');
         INSERT INTO baselines (model_version_id, tenant_id, type, reference_pointer) VALUES ('$1', '$1', 'static', 's3://b/pending')" >/dev/null
    done
    # router: only its own tenant's alert and channels; another tenant's channel refused; no table
    want "$(as fddp_notification_router -c "SELECT router_alert_known('$T', '$T')")" t
    want "$(as fddp_notification_router -c "SELECT router_alert_known('$T', '$U')")" f
    want "$(as fddp_notification_router -c "SELECT count(*) FROM router_alert_channels('$T', '$U')")" 0
    want "$(as fddp_notification_router -c "SELECT string_agg(id || ':' || type, ' ') FROM router_alert_channels('$T', '$T')")" "$T:email"
    D1=$(q "SELECT gen_random_uuid()"); D2=$(q "SELECT gen_random_uuid()")
    refused fddp_notification_router "SELECT router_create_dispatch('$D1', '$T', '$T', gen_random_uuid(), '$U', 'email', '{}', gen_random_uuid(), '\\x01')"
    refused fddp_notification_router "SELECT router_create_dispatch('$D1', '$T', '$U', gen_random_uuid(), '$T', 'email', '{}', gen_random_uuid(), '\\x01')"
    E1=$(q "SELECT gen_random_uuid()")
    want "$(as fddp_notification_router -c "SELECT router_create_dispatch('$D1', '$T', '$T', '$E1', '$T', 'email', '{}', gen_random_uuid(), '\\x01')")" t
    want "$(as fddp_notification_router -c "SELECT router_create_dispatch('$D2', '$T', '$T', '$E1', '$T', 'email', '{}', gen_random_uuid(), '\\x01')")" f  # same event and channel
    want "$(q "SELECT count(*) FROM notification_outbox WHERE notification_id = '$D1' AND attempt_number = 1")" 1
    for s in "SELECT count(*) FROM alerts" "SELECT count(*) FROM notification_channels" "INSERT INTO notification_quarantine (source, topic, kafka_partition, kafka_offset, reason, record_value, record_sha256) VALUES ('router', 't', 0, 0, 'r', '\\x01', repeat('a', 64))"; do
      refused fddp_notification_router "BEGIN; SET LOCAL app.tenant_id = '$T'; $s; COMMIT;"
    done
    # dispatch: its tenant's dispatch only; the channel of that dispatch only, while sendable; transitions checked
    want "$(as fddp_dispatch -c "SELECT count(*) FROM dispatch_lock('$U', '$D1')")" 0
    want "$(as fddp_dispatch -c "SELECT count(*) FROM dispatch_channel('$U', '$D1')")" 0
    want "$(as fddp_dispatch -c "SELECT type || ':' || (config->>'recipient') FROM dispatch_channel('$T', '$D1')")" "email:t@example.com"
    want "$(as fddp_dispatch -c "SELECT count(*) FROM dispatch_model('$U', '$D1')")" 0                 # 0044 (Task 47): the names of its own alert's model only
    want "$(as fddp_dispatch -c "SELECT model || ':' || version FROM dispatch_model('$T', '$D1')")" "w30:v1"
    want "$(as fddp_dispatch -c "SELECT dispatch_claim('$U', '$D1', 1000)")" f
    refused fddp_dispatch "SELECT dispatch_record('$T', '$D1', 'delivered', 1, 'ok', NULL)"           # not in flight
    want "$(as fddp_dispatch -c "SELECT dispatch_claim('$T', '$D1', 60000)")" t
    want "$(as fddp_dispatch -c "SELECT dispatch_claim('$T', '$D1', 60000)")" f                        # live claim
    refused fddp_dispatch "SELECT dispatch_record('$T', '$D1', 'sent', 1, 'ok', NULL)"
    refused fddp_dispatch "SELECT dispatch_record('$T', '$D1', 'delivered', 2, 'ok', NULL)"           # wrong attempt
    want "$(as fddp_dispatch -c "SELECT dispatch_record('$T', '$D1', 'pending', 1, 'http_500', 1000) > now()")" t
    refused fddp_dispatch "SELECT dispatch_enqueue('$U', '$D1', gen_random_uuid(), 2, '\\x01', now())"
    as fddp_dispatch -c "SELECT dispatch_enqueue('$T', '$D1', gen_random_uuid(), 2, '\\x01', now())" >/dev/null
    want "$(as fddp_dispatch -c "SELECT dispatch_claim('$T', '$D1', 60000)")" t
    want "$(as fddp_dispatch -c "SELECT dispatch_record('$T', '$D1', 'delivered', 2, 'http_2xx', NULL) IS NULL")" t
    want "$(q "SELECT status || ':' || attempts || ':' || (delivered_at IS NOT NULL) FROM notification_dispatches WHERE id = '$D1'")" "delivered:2:true"
    want "$(as fddp_dispatch -c "SELECT count(*) FROM dispatch_channel('$T', '$D1')")" 0               # final: no channel any more
    want "$(as fddp_dispatch -c "SELECT count(*) FROM dispatch_model('$T', '$D1')")" 0                 # and no name
    want "$(as fddp_dispatch -c "SELECT dispatch_fail_unsent('$T', '$D1', 'x')")" f
    as fddp_dispatch -c "SELECT notification_quarantine_add('worker', 'w30.probe', 0, 1, 'probe', '\\x01', repeat('b', 64), '', '')" >/dev/null
    refused fddp_dispatch "SELECT notification_quarantine_add('relay', 'w30.probe', 0, 2, 'probe', '\\x01', repeat('c', 64), '', '')"
    for s in "SELECT count(*) FROM notification_channels" "SELECT count(*) FROM notification_dispatches" "UPDATE notification_dispatches SET status = 'pending'"; do
      refused fddp_dispatch "BEGIN; SET LOCAL app.tenant_id = '$T'; $s; COMMIT;"
    done
    # stream: the tenant's own baseline only
    want "$(as fddp_stream -c "SELECT count(*) FROM stream_latest_baseline('$T', '$U')")" 0
    want "$(as fddp_stream -c "SELECT computed_stats::text FROM stream_latest_baseline('$U', '$U')")" '{"x": {}}'
    refused fddp_stream "BEGIN; SET LOCAL app.tenant_id = '$T'; SELECT count(*) FROM baselines; COMMIT;"
    # baseline-stats: pending baselines of the given tenant only
    BU=$(q "SELECT id FROM baselines WHERE tenant_id = '$U' AND stats_status = 'pending'")
    want "$(as fddp_baseline_stats -c "SELECT baseline_stats_schema('$T', '$BU') IS NULL")" t
    want "$(as fddp_baseline_stats -c "SELECT baseline_stats_failed('$T', '$BU', 'x')")" f
    want "$(as fddp_baseline_stats -c "SELECT baseline_stats_schema('$U', '$BU')::text")" '{"x": "number"}'
    want "$(as fddp_baseline_stats -c "SELECT baseline_stats_done('$U', '$BU', '{\"x\":{}}', NULL)")" t
    want "$(as fddp_baseline_stats -c "SELECT baseline_stats_done('$U', '$BU', '{\"x\":{}}', NULL)")" f  # no longer pending
    refused fddp_baseline_stats "BEGIN; SET LOCAL app.tenant_id = '$U'; SELECT count(*) FROM baselines; COMMIT;"
    refused fddp_baseline_stats "BEGIN; SET LOCAL app.tenant_id = '$U'; UPDATE baselines SET stats_status = 'pending' WHERE false; COMMIT;"
    # audit writer: pointers through the function only (its tenant stays: pointers are append-only)
    A=$(q "INSERT INTO tenants (id, name, tier, region) VALUES (gen_random_uuid(), 'w30-audit', 'standard', 'us-east-1') RETURNING id")
    q "INSERT INTO users (tenant_id, email, role, sso_subject) VALUES ('$A', 'w30@example.com', 'admin', 'sub-w30')" >/dev/null
    EV=$(q "SELECT gen_random_uuid()")
    P="'$A', 'k', 's', '$EV', 'model.created', 'model', 'r', 'sub-w30', 'oidc', repeat('d', 64), now()"
    want "$(as fddp_audit_writer -c "SELECT audit_pointer_add($P)")" t
    want "$(as fddp_audit_writer -c "SELECT audit_pointer_add($P)")" f   # re-delivery
    want "$(q "SELECT (actor_id = (SELECT id FROM users WHERE sso_subject = 'sub-w30'))::text FROM audit_log_pointers WHERE event_id = '$EV'")" true
    as fddp_audit_writer -c "SELECT audit_sink_quarantine_add('w30.probe', 0, 3, 'probe', '\\x01', repeat('e', 64), NULL, NULL)" >/dev/null
    for s in "SELECT count(*) FROM audit_log_pointers" "SELECT count(*) FROM users" "INSERT INTO audit_sink_quarantine (topic, kafka_partition, kafka_offset, reason, record_value, record_sha256) VALUES ('w30.probe', 0, 4, 'r', '\\x01', repeat('f', 64))"; do
      refused fddp_audit_writer "BEGIN; SET LOCAL app.tenant_id = '$A'; $s; COMMIT;"
    done
    refused fddp_app "SELECT audit_pointer_add($P)"
    # fail-closed: an unsafe fddp_dispatch stops 0031 before any change
    S=w30_failclosed_$$
    q "DROP DATABASE IF EXISTS $S" >/dev/null; q "CREATE DATABASE $S" >/dev/null
    restore() { q "ALTER ROLE fddp_dispatch NOCREATEDB" >/dev/null; q "DROP DATABASE IF EXISTS $S" >/dev/null; cleanup; }
    trap restore EXIT
    for f in $(ls "$R"/packages/db-schema/migrations/*.sql | sort); do
      case "$(basename "$f")" in 0031_*) break ;; esac
      PGDATABASE=$S psql -X -q -v ON_ERROR_STOP=1 -f "$f" >/dev/null
    done
    q "ALTER ROLE fddp_dispatch CREATEDB" >/dev/null
    if PGDATABASE=$S psql -X -q -v ON_ERROR_STOP=1 -f "$R"/packages/db-schema/migrations/0031_worker_functions.sql >/tmp/w30-fc.log 2>&1; then
      echo "0031 applied despite an unsafe fddp_dispatch"; exit 1; fi
    grep -q "fddp_dispatch exists with an unsafe attribute" /tmp/w30-fc.log || { echo "unexpected error: $(tail -2 /tmp/w30-fc.log)"; exit 1; }
    want "$(PGDATABASE=$S q "SELECT count(*) FROM pg_proc WHERE proname = 'dispatch_lock'")" 0
    want "$(PGDATABASE=$S q "SELECT has_table_privilege('fddp_dispatch', 'notification_channels', 'SELECT')")" t
    echo "five worker logins: no table, column or sequence privilege; own functions only; tenant mismatch refused; fail-closed" ;;
  db-0032-alert-engine-login)  # Task 31: fddp_alert_engine has no table privilege, only its own definer functions; probes with its password
    E=fddp_alert_engine
    want "$(q "SELECT rolcanlogin AND NOT (rolsuper OR rolbypassrls OR rolcreaterole OR rolcreatedb OR rolreplication) FROM pg_roles WHERE rolname = '$E'")" t
    want "$(q "SELECT coalesce(string_agg(c.relname, ' ' ORDER BY c.relname), '') FROM pg_class c
                WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r','p','v','m','S')
                  AND CASE WHEN c.relkind = 'S' THEN has_sequence_privilege('$E', c.oid, 'USAGE, SELECT, UPDATE')
                           ELSE has_table_privilege('$E', c.oid, 'SELECT, INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER')
                                OR has_any_column_privilege('$E', c.oid, 'SELECT, INSERT, UPDATE, REFERENCES') END")" ""
    # execute matrix: every definer function in public, by who may run it
    can() { q "SELECT coalesce(string_agg(proname, ' ' ORDER BY proname), '') FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND prosecdef
                 AND proname LIKE '$2' AND has_function_privilege('$1', oid, 'EXECUTE')"; }
    F10="alert_engine_alert_escalate alert_engine_alert_evidence alert_engine_alert_new alert_engine_alert_new_critical alert_engine_alert_reminder alert_engine_audit_add alert_engine_critical_settings alert_engine_lock_open alert_engine_open_alert alert_engine_outbox_add alert_engine_quarantine_add alert_engine_rules alert_engine_state_upsert alert_engine_states"
    want "$(can $E 'alert\_engine\_%')" "$F10"
    want "$(can $E 'concept\_%')" "concept_queue_claim concept_queue_finish"
    want "$(can fddp_app 'alert\_engine\_%')" "$F10"
    for r in fddp_alert_relay fddp_alert_rules fddp_notification fddp_notification_router fddp_dispatch fddp_stream fddp_audit_writer fddp_registry fddp_batch fddp_gateway; do
      want "$(can $r 'alert\_engine\_%')" ""
    done
    # probes with the engine's own password only
    as() { PGUSER=$E PGPASSWORD="${E}_local_only" psql -X -q -v ON_ERROR_STOP=1 -tA "$@"; }
    refused() { if as -c "$1" >/dev/null 2>&1; then echo "$E was allowed: $1"; exit 1; fi; }
    T=$(q "SELECT gen_random_uuid()"); U=$(q "SELECT gen_random_uuid()")
    q "INSERT INTO tenants (id, name, tier, region) VALUES ('$T', 'a31-t', 'standard', 'us-east-1'), ('$U', 'a31-u', 'standard', 'us-east-1')" >/dev/null
    cleanup() { q "DELETE FROM audit_outbox WHERE tenant_id IN ('$T','$U'); DELETE FROM alert_event_outbox WHERE tenant_id IN ('$T','$U');
                   DELETE FROM alert_rule_evaluations WHERE tenant_id IN ('$T','$U'); DELETE FROM alerts WHERE tenant_id IN ('$T','$U');
                   DELETE FROM alert_rules WHERE tenant_id IN ('$T','$U'); DELETE FROM model_versions WHERE tenant_id IN ('$T','$U');
                   DELETE FROM models WHERE tenant_id IN ('$T','$U'); DELETE FROM tenants WHERE id IN ('$T','$U')" >/dev/null 2>&1 || true; }
    trap cleanup EXIT
    for x in $T $U; do
      q "INSERT INTO models (id, tenant_id, name) VALUES ('$x', '$x', 'a31');
         INSERT INTO model_versions (id, model_id, tenant_id, version_label, feature_schema, status) VALUES ('$x', '$x', '$x', 'v1', '{\"x\":\"number\"}', 'active');
         INSERT INTO alert_rules (id, model_version_id, tenant_id, feature_name, metric_type, threshold, comparison, enabled) VALUES ('$x', '$x', '$x', 'x', 'psi', 0.2, 'gt', true)" >/dev/null
    done
    # direct access refused, whatever app.tenant_id says
    for s in "SELECT count(*) FROM alert_rules" "SELECT count(*) FROM alerts" "SELECT count(*) FROM alert_rule_evaluations" "SELECT count(*) FROM model_versions" \
             "SELECT topic FROM alert_engine_quarantine" "SELECT id FROM alert_rules FOR NO KEY UPDATE" \
             "INSERT INTO alerts (alert_rule_id, tenant_id, severity, status) VALUES ('$T', '$T', 'warning', 'new')" \
             "INSERT INTO alert_event_outbox (event_id, tenant_id, alert_id, kind, payload) VALUES (gen_random_uuid(), '$T', gen_random_uuid(), 'new', '\\x0a')" \
             "INSERT INTO audit_outbox (event_id, tenant_id, action, resource_type, resource_id, actor_subject, actor_type, summary, payload, payload_sha256) VALUES (gen_random_uuid(), '$T', 'alert.created', 'alert', 'x', 'alert-engine', 'system', 'x', '{}', repeat('a', 64))"; do
      refused "BEGIN; SET LOCAL app.tenant_id = '$T'; $s; COMMIT;"
    done
    # rules: the event tenant must own them
    want "$(as -c "SELECT count(*) FROM alert_engine_rules('$U', '$T', ARRAY['x'], ARRAY['psi'])")" 0
    want "$(as -c "SELECT count(*) FROM alert_engine_rules('$U', '$U', ARRAY['x'], ARRAY['psi'])")" 1
    # writes carry the rule's tenant even under another tenant's app.tenant_id
    AL=$(as -c "BEGIN; SET LOCAL app.tenant_id = '$T'; SELECT alert_engine_alert_new('$U', now(), now(), 0.3, now() + interval '1 hour'); COMMIT;" | grep -E '^[0-9a-f-]{36}$')
    as -c "SELECT alert_engine_state_upsert('$U', now(), 0.3, true, 1, false)" >/dev/null
    as -c "SELECT alert_engine_outbox_add(gen_random_uuid(), '$AL', 'new', '\\x0a')" >/dev/null
    want "$(q "SELECT (SELECT tenant_id FROM alerts WHERE id = '$AL') || '|' || (SELECT tenant_id FROM alert_rule_evaluations WHERE alert_rule_id = '$U') || '|' || (SELECT tenant_id FROM alert_event_outbox WHERE alert_id = '$AL')")" "$U|$U|$U"
    refused "SELECT alert_engine_alert_new('$U', now(), now(), 0.3, now())"            # one open alert per rule (23505)
    refused "SELECT alert_engine_alert_new(gen_random_uuid(), now(), now(), 0.3, now())"  # missing rule (23503)
    # audit: the engine's two actions, about the tenant's alert, matching digest; actor fixed
    PL="convert_to('{\"id\":\"$AL\"}', 'UTF8')"
    want "$(as -c "SELECT alert_engine_audit_add(gen_random_uuid(), '$U', 'alert.created', '$AL', 'Alert raised by the alert engine', $PL, encode(sha256($PL), 'hex'), '')" >/dev/null && echo ok)" ok
    refused "SELECT alert_engine_audit_add(gen_random_uuid(), '$T', 'alert.created', '$AL', 's', $PL, encode(sha256($PL), 'hex'), '')"
    refused "SELECT alert_engine_audit_add(gen_random_uuid(), '$U', 'model.created', '$AL', 's', $PL, encode(sha256($PL), 'hex'), '')"
    refused "SELECT alert_engine_audit_add(gen_random_uuid(), '$U', 'alert.created', '$AL', 's', $PL, repeat('0', 64), '')"
    want "$(q "SELECT actor_subject || '|' || actor_type || '|' || tenant_id FROM audit_outbox WHERE resource_type = 'alert' AND resource_id = '$AL'")" "alert-engine|system|$U"
    # evidence and reminders only on an open alert
    as -c "SELECT alert_engine_alert_evidence('$AL', now(), now(), 0.4, false)" >/dev/null
    q "UPDATE alerts SET status = 'resolved', resolved_at = now() WHERE id = '$AL'" >/dev/null
    refused "SELECT alert_engine_alert_evidence('$AL', now(), now(), 0.4, false)"
    refused "SELECT alert_engine_alert_reminder('$AL', now(), now(), 0.4, now(), true)"
    # quarantine: idempotent, no read-back
    for i in 1 2; do as -c "SELECT alert_engine_quarantine_add('a31.probe', 0, 9, 'probe', '\\x01', repeat('c', 64), NULL, NULL)" >/dev/null; done
    want "$(q "SELECT count(*) FROM alert_engine_quarantine WHERE topic = 'a31.probe'")" 1
    # fail-closed: an unsafe fddp_alert_engine stops 0032 before any change
    S=a31_failclosed_$$
    q "DROP DATABASE IF EXISTS $S" >/dev/null; q "CREATE DATABASE $S" >/dev/null
    restore() { q "ALTER ROLE fddp_alert_engine NOCREATEDB" >/dev/null; q "DROP DATABASE IF EXISTS $S" >/dev/null; cleanup; }
    trap restore EXIT
    for f in $(ls "$R"/packages/db-schema/migrations/*.sql | sort); do
      case "$(basename "$f")" in 0032_*) break ;; esac
      PGDATABASE=$S psql -X -q -v ON_ERROR_STOP=1 -f "$f" >/dev/null
    done
    q "ALTER ROLE fddp_alert_engine CREATEDB" >/dev/null
    if PGDATABASE=$S psql -X -q -v ON_ERROR_STOP=1 -f "$R"/packages/db-schema/migrations/0032_alert_engine_functions.sql >/tmp/a31-fc.log 2>&1; then
      echo "0032 applied despite an unsafe fddp_alert_engine"; exit 1; fi
    grep -q "fddp_alert_engine exists with an unsafe attribute" /tmp/a31-fc.log || { echo "unexpected error: $(tail -2 /tmp/a31-fc.log)"; exit 1; }
    want "$(PGDATABASE=$S q "SELECT count(*) FROM pg_proc WHERE proname = 'alert_engine_rules'")" 0
    want "$(PGDATABASE=$S q "SELECT has_table_privilege('fddp_alert_engine', 'alerts', 'SELECT')")" t
    echo "fddp_alert_engine: no table, column or sequence privilege; its functions (ten of 0032, four of 0039, and the concept queue's two) only; tenant from the stored rule or alert; audit only its own records; open alerts only; fail-closed" ;;
  db-0033-alerts-api)  # Task 33: fddp_alert_rules reads alerts and updates only status and resolved_at; fail-closed
    AR=fddp_alert_rules
    want "$(q "SELECT has_table_privilege('$AR', 'alerts', 'SELECT')")" t
    want "$(q "SELECT has_table_privilege('$AR', 'alerts', 'INSERT') OR has_table_privilege('$AR', 'alerts', 'UPDATE') OR has_table_privilege('$AR', 'alerts', 'DELETE') OR has_table_privilege('$AR', 'alerts', 'TRUNCATE')")" f
    want "$(q "SELECT string_agg(attname, ',' ORDER BY attname) FROM pg_attribute WHERE attrelid = 'alerts'::regclass AND attnum > 0 AND NOT attisdropped AND has_column_privilege('$AR', 'alerts', attname, 'UPDATE')")" resolved_at,status
    want "$(q "SELECT count(*) FROM pg_indexes WHERE tablename = 'alerts' AND indexname = 'idx_alerts_tenant_triggered'")" 1
    # no other login gained anything on alerts
    want "$(q "SELECT coalesce(string_agg(r, ' ' ORDER BY r), '') FROM unnest(ARRAY['fddp_registry','fddp_ingestion','fddp_baseline','fddp_query','fddp_alert_engine','fddp_dispatch','fddp_stream','fddp_batch']) r WHERE has_table_privilege(r, 'alerts', 'SELECT') OR has_any_column_privilege(r, 'alerts', 'UPDATE')")" ""
    # probes with its own password: no insert, no other column, no delete; app.tenant_id alone shows nothing
    as() { PGUSER=$AR PGPASSWORD="${AR}_local_only" psql -X -q -v ON_ERROR_STOP=1 -tA "$@"; }
    T=$(q "INSERT INTO tenants (id, name, tier, region) VALUES (gen_random_uuid(), 'a33-probe', 'standard', 'us-east-1') RETURNING id")
    M=$(q "INSERT INTO models (tenant_id, name) VALUES ('$T', 'a33') RETURNING id")
    V=$(q "INSERT INTO model_versions (model_id, tenant_id, version_label, feature_schema, status) VALUES ('$M', '$T', 'v1', '{\"x\":\"number\"}', 'active') RETURNING id")
    RU=$(q "INSERT INTO alert_rules (model_version_id, tenant_id, feature_name, metric_type, threshold, comparison) VALUES ('$V', '$T', 'x', 'psi', 0.2, 'gt') RETURNING id")
    AL=$(q "INSERT INTO alerts (alert_rule_id, tenant_id, severity, status) VALUES ('$RU', '$T', 'warning', 'new') RETURNING id")
    cleanup33() { q "DELETE FROM alerts WHERE tenant_id = '$T'; DELETE FROM alert_rules WHERE tenant_id = '$T'; DELETE FROM model_versions WHERE tenant_id = '$T'; DELETE FROM models WHERE tenant_id = '$T'; DELETE FROM tenants WHERE id = '$T'" >/dev/null 2>&1 || true; }
    trap cleanup33 EXIT
    refused() { if as -c "$1" >/dev/null 2>&1; then echo "$AR was allowed: $1"; exit 1; fi; }
    refused "INSERT INTO alerts (alert_rule_id, tenant_id, severity, status) VALUES ('$RU', '$T', 'warning', 'new')"
    refused "UPDATE alerts SET severity = 'critical' WHERE id = '$AL'"
    refused "UPDATE alerts SET breach_count = 9 WHERE id = '$AL'"
    refused "DELETE FROM alerts WHERE id = '$AL'"
    want "$(as -c "BEGIN" -c "SET LOCAL app.tenant_id = '$T'" -c "SELECT count(*) FROM alerts WHERE id = '$AL'" -c "COMMIT" | grep -E '^[0-9]+$')" 0
    want "$(q "SELECT status FROM alerts WHERE id = '$AL'")" new
    # fail-closed: an unsafe fddp_alert_rules stops 0033 before any change
    S=a33_failclosed_$$
    q "DROP DATABASE IF EXISTS $S" >/dev/null; q "CREATE DATABASE $S" >/dev/null
    restore33() { q "ALTER ROLE $AR NOCREATEDB" >/dev/null; q "DROP DATABASE IF EXISTS $S" >/dev/null; cleanup33; }
    trap restore33 EXIT
    for f in $(ls "$R"/packages/db-schema/migrations/*.sql | sort); do
      case "$(basename "$f")" in 0033_*) break ;; esac
      PGDATABASE=$S psql -X -q -v ON_ERROR_STOP=1 -f "$f" >/dev/null
    done
    q "ALTER ROLE $AR CREATEDB" >/dev/null
    if PGDATABASE=$S psql -X -q -v ON_ERROR_STOP=1 -f "$R"/packages/db-schema/migrations/0033_alerts_api.sql >/tmp/a33-fc.log 2>&1; then
      echo "0033 applied despite an unsafe $AR"; exit 1; fi
    grep -q "fddp_alert_rules exists with an unsafe attribute" /tmp/a33-fc.log || { echo "unexpected error: $(tail -2 /tmp/a33-fc.log)"; exit 1; }
    want "$(PGDATABASE=$S q "SELECT has_table_privilege('$AR', 'alerts', 'SELECT')")" f
    echo "fddp_alert_rules: SELECT on alerts, UPDATE of status and resolved_at only; no insert, delete or other column; app.tenant_id alone shows nothing; fail-closed" ;;
  db-0034-users)  # Task 34: fddp_rbac: tenants read, users read/insert/delete and role update only, audit insert; rbac_sign_in for it only; fail-closed
    RB=fddp_rbac
    want "$(q "SELECT rolcanlogin AND NOT (rolsuper OR rolbypassrls OR rolcreaterole OR rolcreatedb OR rolreplication) FROM pg_roles WHERE rolname='$RB'")" t
    want "$(q "SELECT count(*) FROM pg_auth_members m JOIN pg_roles r ON r.oid = m.member WHERE r.rolname='$RB'")" 0
    want "$(q "SELECT count(*) FROM pg_class c JOIN pg_roles r ON r.oid = c.relowner WHERE r.rolname='$RB'")" 0
    got=$(q "SELECT string_agg(c.relname||':'||p, ' ' ORDER BY c.relname, p) FROM pg_class c,
               unnest(ARRAY['DELETE','INSERT','REFERENCES','SELECT','TRIGGER','TRUNCATE','UPDATE']) p
              WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r','p','v') AND has_table_privilege('$RB', c.oid, p)")
    # r58 (Task 35, 0035): plus api_keys SELECT/INSERT (and the column grants checked in db-0035-api-keys)
    want "$got" "api_keys:INSERT api_keys:SELECT audit_outbox:INSERT tenants:SELECT users:DELETE users:INSERT users:SELECT"
    want "$(q "SELECT string_agg(attname, ',' ORDER BY attname) FROM pg_attribute WHERE attrelid = 'users'::regclass AND attnum > 0 AND NOT attisdropped AND has_column_privilege('$RB', 'users', attname, 'UPDATE')")" role
    want "$(q "SELECT has_any_column_privilege('$RB', 'tenants', 'INSERT')")" f
    want "$(q "SELECT count(*) FROM information_schema.columns WHERE table_name = 'users' AND column_name = 'last_sign_in_at'")" 1
    # the definer function: fddp_rbac only, not PUBLIC, no older login
    want "$(q "SELECT prosecdef FROM pg_proc WHERE proname = 'rbac_sign_in'")" t
    want "$(q "SELECT has_function_privilege('public', 'rbac_sign_in(text, text, boolean, text)', 'EXECUTE')")" f
    want "$(q "SELECT coalesce(string_agg(r, ' ' ORDER BY r), '') FROM unnest(string_to_array('$ROLES24 fddp_gateway fddp_batch fddp_backfill fddp_app', ' ')) r WHERE has_function_privilege(r, 'rbac_sign_in(text, text, boolean, text)', 'EXECUTE')")" ""
    # no other request-path login gained anything on users
    want "$(q "SELECT coalesce(string_agg(r, ' ' ORDER BY r), '') FROM unnest(string_to_array('$ROLES24 fddp_gateway', ' ')) r WHERE has_table_privilege(r, 'users', 'SELECT') OR has_any_column_privilege(r, 'users', 'INSERT, UPDATE')")" ""
    # probes with its own password: without the gateway's assertion nothing is visible or writable
    as() { PGUSER=$RB PGPASSWORD="${RB}_local_only" psql -X -q -v ON_ERROR_STOP=1 -tA "$@"; }
    T=$(q "INSERT INTO tenants (id, name, tier, region) VALUES (gen_random_uuid(), 'u34-probe', 'standard', 'us-east-1') RETURNING id")
    U=$(q "INSERT INTO users (tenant_id, email, role) VALUES ('$T', 'probe-$$@example.test', 'viewer') RETURNING id")
    SUB="u34-probe-$$"
    cleanup34() { q "DELETE FROM users WHERE tenant_id = '$T' OR sso_subject = '$SUB'; DELETE FROM tenants WHERE id = '$T' OR name = 'u34 workspace $$'" >/dev/null 2>&1 || true; }
    trap cleanup34 EXIT
    want "$(as -c "BEGIN" -c "SET LOCAL app.tenant_id = '$T'" -c "SELECT count(*) FROM users" -c "COMMIT" | grep -E '^[0-9]+$')" 0
    refused() { if as -c "$1" >/dev/null 2>&1; then echo "$RB was allowed: $1"; exit 1; fi; }
    refused "BEGIN; SET LOCAL app.tenant_id = '$T'; INSERT INTO users (tenant_id, email, role) VALUES ('$T', 'x-$$@example.test', 'owner'); COMMIT"
    refused "UPDATE users SET email = 'x@example.test' WHERE id = '$U'"
    refused "UPDATE users SET sso_subject = 'x' WHERE id = '$U'"
    refused "INSERT INTO tenants (name, tier, region) VALUES ('x', 'free', 'eu')"
    refused "SELECT * FROM models"
    # sign-in: unverified refused (28000); a new person gets a workspace as owner; again the same; an invite is linked first
    if as -c "SELECT * FROM rbac_sign_in('$SUB', 'p-$$@example.test', false, 'x')" >/tmp/u34.log 2>&1; then echo "unverified sign-in allowed"; exit 1; fi
    grep -q "e-mail not verified" /tmp/u34.log || { echo "unexpected error: $(tail -1 /tmp/u34.log)"; exit 1; }
    r1=$(as -c "SELECT tenant_id::text || ' ' || role || ' ' || created FROM rbac_sign_in('$SUB', 'p-$$@example.test', true, 'u34 workspace $$')")
    # r54: a boolean concatenated into text is written true/false (run #54 expected t/f)
    want "$(cut -d' ' -f2- <<<"$r1")" "owner true"
    want "$(q "SELECT name FROM tenants WHERE id = '$(cut -d' ' -f1 <<<"$r1")'")" "u34 workspace $$"
    r2=$(as -c "SELECT tenant_id::text || ' ' || role || ' ' || created FROM rbac_sign_in('$SUB', 'p-$$@example.test', true, 'x')")
    want "$r2" "$(cut -d' ' -f1 <<<"$r1") owner false"
    r3=$(as -c "SELECT tenant_id::text || ' ' || role || ' ' || created FROM rbac_sign_in('$SUB', 'PROBE-$$@example.test', true, 'x')")
    want "$r3" "$T viewer false"
    want "$(q "SELECT sso_subject FROM users WHERE id = '$U'")" "$SUB"
    # fail-closed: an unsafe fddp_rbac stops 0034 before any change
    S=u34_failclosed_$$
    q "DROP DATABASE IF EXISTS $S" >/dev/null; q "CREATE DATABASE $S" >/dev/null
    restore34() { q "ALTER ROLE $RB NOCREATEDB" >/dev/null; q "DROP DATABASE IF EXISTS $S" >/dev/null; cleanup34; }
    trap restore34 EXIT
    for f in $(ls "$R"/packages/db-schema/migrations/*.sql | sort); do
      case "$(basename "$f")" in 0034_*) break ;; esac
      PGDATABASE=$S psql -X -q -v ON_ERROR_STOP=1 -f "$f" >/dev/null
    done
    q "ALTER ROLE $RB CREATEDB" >/dev/null
    if PGDATABASE=$S psql -X -q -v ON_ERROR_STOP=1 -f "$R"/packages/db-schema/migrations/0034_rbac_service_users.sql >/tmp/u34-fc.log 2>&1; then
      echo "0034 applied despite an unsafe $RB"; exit 1; fi
    grep -q "fddp_rbac exists with an unsafe attribute" /tmp/u34-fc.log || { echo "unexpected error: $(tail -2 /tmp/u34-fc.log)"; exit 1; }
    want "$(PGDATABASE=$S q "SELECT count(*) FROM pg_proc WHERE proname = 'rbac_sign_in'")" 0
    echo "fddp_rbac: tenants read, users read/insert/delete and role update, audit insert; nothing without an assertion; rbac_sign_in for it only (unverified refused, new workspace, invite linked); fail-closed" ;;
  db-0035-api-keys)  # Task 35: fddp_rbac changes a tenant's name and retention only, reads/creates api_keys and sets revoked_at only; fail-closed
    RB=fddp_rbac
    want "$(q "SELECT string_agg(attname, ',' ORDER BY attname) FROM pg_attribute WHERE attrelid = 'tenants'::regclass AND attnum > 0 AND NOT attisdropped AND has_column_privilege('$RB', 'tenants', attname, 'UPDATE')")" name,retention_policy
    want "$(q "SELECT string_agg(attname, ',' ORDER BY attname) FROM pg_attribute WHERE attrelid = 'api_keys'::regclass AND attnum > 0 AND NOT attisdropped AND has_column_privilege('$RB', 'api_keys', attname, 'UPDATE')")" revoked_at
    want "$(q "SELECT has_table_privilege('$RB', 'api_keys', 'DELETE') OR has_table_privilege('$RB', 'api_keys', 'TRUNCATE')")" f
    want "$(q "SELECT count(*) FROM pg_policy WHERE polrelid = 'api_keys'::regclass AND polname = 'tenant_assertion_rbac' AND NOT polpermissive")" 1
    # no other request-path login gained anything on api_keys (the gateway reads keys only through the lookup function)
    want "$(q "SELECT coalesce(string_agg(r, ' ' ORDER BY r), '') FROM unnest(string_to_array('$ROLES24 fddp_gateway', ' ')) r WHERE has_table_privilege(r, 'api_keys', 'SELECT') OR has_any_column_privilege(r, 'api_keys', 'INSERT, UPDATE')")" ""
    as() { PGUSER=$RB PGPASSWORD="${RB}_local_only" psql -X -q -v ON_ERROR_STOP=1 -tA "$@"; }
    T=$(q "INSERT INTO tenants (id, name, tier, region) VALUES (gen_random_uuid(), 'k35-probe', 'standard', 'us-east-1') RETURNING id")
    K=$(q "INSERT INTO api_keys (tenant_id, hashed_key, scopes) VALUES ('$T', 'k35-probe-$$', '{ingest}') RETURNING id")
    cleanup35() { q "DELETE FROM api_keys WHERE tenant_id = '$T'; DELETE FROM tenants WHERE id = '$T'" >/dev/null 2>&1 || true; }
    trap cleanup35 EXIT
    refused() { if as -c "$1" >/dev/null 2>&1; then echo "$RB was allowed: $1"; exit 1; fi; }
    refused "UPDATE tenants SET tier = 'enterprise' WHERE id = '$T'"
    refused "UPDATE tenants SET status = 'suspended' WHERE id = '$T'"
    refused "UPDATE api_keys SET scopes = '{query:read}' WHERE id = '$K'"
    refused "UPDATE api_keys SET hashed_key = 'x' WHERE id = '$K'"
    refused "DELETE FROM api_keys WHERE id = '$K'"
    # without the gateway's assertion, app.tenant_id alone shows no key and changes nothing
    want "$(as -c "BEGIN" -c "SET LOCAL app.tenant_id = '$T'" -c "SELECT count(*) FROM api_keys" -c "COMMIT" | grep -E '^[0-9]+$')" 0
    as -c "BEGIN" -c "SET LOCAL app.tenant_id = '$T'" -c "UPDATE api_keys SET revoked_at = now() WHERE id = '$K'" -c "COMMIT" >/dev/null
    want "$(q "SELECT revoked_at IS NULL FROM api_keys WHERE id = '$K'")" t
    # fail-closed: an unsafe fddp_rbac stops 0035 before any change
    S=k35_failclosed_$$
    q "DROP DATABASE IF EXISTS $S" >/dev/null; q "CREATE DATABASE $S" >/dev/null
    restore35() { q "ALTER ROLE $RB NOCREATEDB" >/dev/null; q "DROP DATABASE IF EXISTS $S" >/dev/null; cleanup35; }
    trap restore35 EXIT
    for f in $(ls "$R"/packages/db-schema/migrations/*.sql | sort); do
      case "$(basename "$f")" in 0035_*) break ;; esac
      PGDATABASE=$S psql -X -q -v ON_ERROR_STOP=1 -f "$f" >/dev/null
    done
    q "ALTER ROLE $RB CREATEDB" >/dev/null
    if PGDATABASE=$S psql -X -q -v ON_ERROR_STOP=1 -f "$R"/packages/db-schema/migrations/0035_tenant_settings_api_keys.sql >/tmp/k35-fc.log 2>&1; then
      echo "0035 applied despite an unsafe $RB"; exit 1; fi
    grep -q "fddp_rbac exists with an unsafe attribute" /tmp/k35-fc.log || { echo "unexpected error: $(tail -2 /tmp/k35-fc.log)"; exit 1; }
    want "$(PGDATABASE=$S q "SELECT has_table_privilege('$RB', 'api_keys', 'SELECT')")" f
    echo "fddp_rbac: tenants name/retention only, api_keys read/insert and revoked_at only, nothing without an assertion; fail-closed" ;;
  db-0036-audit-log)  # Task 36: fddp_audit_reader reads pointers and its exports only; fddp_audit_exporter has definer functions only; fail-closed
    RD=fddp_audit_reader; EX=fddp_audit_exporter
    for r in $RD $EX; do
      want "$(q "SELECT rolcanlogin AND NOT (rolsuper OR rolbypassrls OR rolcreaterole OR rolcreatedb OR rolreplication) FROM pg_roles WHERE rolname='$r'")" t
    done
    got=$(q "SELECT string_agg(c.relname||':'||p, ' ' ORDER BY c.relname, p) FROM pg_class c,
               unnest(ARRAY['DELETE','INSERT','REFERENCES','SELECT','TRIGGER','TRUNCATE','UPDATE']) p
              WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r','p','v') AND has_table_privilege('$RD', c.oid, p)")
    want "$got" "audit_exports:INSERT audit_exports:SELECT audit_log_pointers:SELECT audit_outbox:INSERT tenants:SELECT"
    want "$(q "SELECT count(*) FROM pg_class c WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r','p','v') AND has_table_privilege('$EX', c.oid, 'SELECT, INSERT, UPDATE, DELETE')")" 0
    want "$(q "SELECT string_agg(proname, ' ' ORDER BY proname) FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND prosecdef AND proname LIKE 'audit\\_export\\_%' AND has_function_privilege('$EX', oid, 'EXECUTE')")" "audit_export_claim audit_export_expired audit_export_fail audit_export_finish audit_export_mark_expired audit_export_rows"
    want "$(q "SELECT count(*) FROM pg_proc WHERE proname LIKE 'audit\\_export\\_%' AND (has_function_privilege('$RD', oid, 'EXECUTE') OR has_function_privilege('public', oid, 'EXECUTE'))")" 0
    want "$(q "SELECT relrowsecurity FROM pg_class WHERE oid = 'audit_exports'::regclass")" t
    want "$(q "SELECT count(*) FROM pg_policy WHERE polname = 'tenant_assertion_audit_reader' AND NOT polpermissive")" 4
    # probes: the reader without the gateway's assertion sees no pointer; the exporter reads no table directly
    T=$(q "INSERT INTO tenants (id, name, tier, region) VALUES (gen_random_uuid(), 'x36-probe-$$', 'standard', 'us-east-1') RETURNING id")
    O=$(q "INSERT INTO tenants (id, name, tier, region) VALUES (gen_random_uuid(), 'x36-other-$$', 'standard', 'us-east-1') RETURNING id")
    for tt in $T $T $O; do
      q "INSERT INTO audit_log_pointers (tenant_id, event_ref, summary, event_id, action, resource_type, resource_id, actor_subject, actor_type, payload_sha256, occurred_at)
         VALUES ('$tt', 'audit/$tt/x', 'probe', gen_random_uuid(), 'tenant.updated', 'tenant', '$tt', 'probe', 'system', repeat('a', 64), now())" >/dev/null
    done
    rd() { PGUSER=$RD PGPASSWORD="${RD}_local_only" psql -X -q -v ON_ERROR_STOP=1 -tA "$@"; }
    ex() { PGUSER=$EX PGPASSWORD="${EX}_local_only" psql -X -q -v ON_ERROR_STOP=1 -tA "$@"; }
    want "$(rd -c "BEGIN" -c "SET LOCAL app.tenant_id = '$T'" -c "SELECT count(*) FROM audit_log_pointers" -c "COMMIT" | grep -E '^[0-9]+$')" 0
    if ex -c "SELECT count(*) FROM audit_log_pointers" >/dev/null 2>&1; then echo "$EX read audit_log_pointers"; exit 1; fi
    if ex -c "SELECT count(*) FROM audit_exports" >/dev/null 2>&1; then echo "$EX read audit_exports"; exit 1; fi
    if rd -c "UPDATE audit_exports SET status = 'completed'" >/dev/null 2>&1; then echo "$RD updated audit_exports"; exit 1; fi
    # the worker's functions on a job of T: only T's rows, then completed; expiry
    q "UPDATE audit_exports SET status = 'failed' WHERE status IN ('pending', 'running')" >/dev/null
    J=$(q "INSERT INTO audit_exports (tenant_id, requested_by, filters) VALUES ('$T', 'probe', '{}') RETURNING id")
    want "$(ex -c "SELECT id::text || ' ' || tenant_id::text FROM audit_export_claim()")" "$J $T"
    want "$(ex -c "SELECT count(*) FROM audit_export_rows('$J', NULL, NULL, 1000)")" 2
    want "$(ex -c "SELECT count(*) FROM audit_export_rows('$J', NULL, NULL, 1000) WHERE tenant_id <> '$T'")" 0
    want "$(ex -c "SELECT audit_export_finish('$J', 2, 'exports/$T/$J.jsonl')")" t
    want "$(q "SELECT status || ' ' || row_count || ' ' || (expires_at > now() + interval '6 days') FROM audit_exports WHERE id = '$J'")" "completed 2 true"
    want "$(ex -c "SELECT count(*) FROM audit_export_rows('$J', NULL, NULL, 1000)")" 0
    want "$(ex -c "SELECT count(*) FROM audit_export_expired(100) WHERE id = '$J'")" 0
    q "UPDATE audit_exports SET expires_at = now() - interval '1 second' WHERE id = '$J'" >/dev/null
    want "$(ex -c "SELECT object_key FROM audit_export_expired(100) WHERE id = '$J'")" "exports/$T/$J.jsonl"
    want "$(ex -c "SELECT audit_export_mark_expired('$J')")" t
    want "$(q "SELECT status || ':' || coalesce(object_key, '') FROM audit_exports WHERE id = '$J'")" "expired:"
    # fail-closed: an unsafe fddp_audit_reader stops 0036 before any change
    S=x36_failclosed_$$
    q "DROP DATABASE IF EXISTS $S" >/dev/null; q "CREATE DATABASE $S" >/dev/null
    restore36() { q "ALTER ROLE $RD NOCREATEDB" >/dev/null; q "DROP DATABASE IF EXISTS $S" >/dev/null; }
    trap restore36 EXIT
    for f in $(ls "$R"/packages/db-schema/migrations/*.sql | sort); do
      case "$(basename "$f")" in 0036_*) break ;; esac
      PGDATABASE=$S psql -X -q -v ON_ERROR_STOP=1 -f "$f" >/dev/null
    done
    q "ALTER ROLE $RD CREATEDB" >/dev/null
    if PGDATABASE=$S psql -X -q -v ON_ERROR_STOP=1 -f "$R"/packages/db-schema/migrations/0036_audit_log_api.sql >/tmp/x36-fc.log 2>&1; then
      echo "0036 applied despite an unsafe $RD"; exit 1; fi
    grep -q "fddp_audit_reader exists with an unsafe attribute" /tmp/x36-fc.log || { echo "unexpected error: $(tail -2 /tmp/x36-fc.log)"; exit 1; }
    want "$(PGDATABASE=$S q "SELECT to_regclass('public.audit_exports') IS NULL")" t
    echo "fddp_audit_reader: pointers and its exports only, nothing without an assertion; fddp_audit_exporter: definer functions only, one job's tenant only; expiry; fail-closed" ;;
  db-0037-usage)  # Task 37: fddp_usage reads usage_counters and tenants only; fddp_usage_meter has definer functions only; counted once; fail-closed
    RD=fddp_usage; MT=fddp_usage_meter
    for r in $RD $MT; do
      want "$(q "SELECT rolcanlogin AND NOT (rolsuper OR rolbypassrls OR rolcreaterole OR rolcreatedb OR rolreplication) FROM pg_roles WHERE rolname='$r'")" t
    done
    got=$(q "SELECT string_agg(c.relname||':'||p, ' ' ORDER BY c.relname, p) FROM pg_class c,
               unnest(ARRAY['DELETE','INSERT','REFERENCES','SELECT','TRIGGER','TRUNCATE','UPDATE']) p
              WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r','p','v') AND has_table_privilege('$RD', c.oid, p)")
    want "$got" "tenants:SELECT usage_counters:SELECT"
    want "$(q "SELECT count(*) FROM pg_class c WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r','p','v') AND has_table_privilege('$MT', c.oid, 'SELECT, INSERT, UPDATE, DELETE')")" 0
    want "$(q "SELECT string_agg(proname, ' ' ORDER BY proname) FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND prosecdef AND proname LIKE 'usage\\_%' AND has_function_privilege('$MT', oid, 'EXECUTE')")" "usage_meter_offset usage_meter_record usage_storage_record usage_storage_tenants"
    want "$(q "SELECT count(*) FROM pg_proc WHERE proname LIKE 'usage\\_%' AND (has_function_privilege('$RD', oid, 'EXECUTE') OR has_function_privilege('public', oid, 'EXECUTE'))")" 0
    want "$(q "SELECT relrowsecurity FROM pg_class WHERE oid = 'usage_meter_offsets'::regclass")" t
    want "$(q "SELECT count(*) FROM pg_policy WHERE polname = 'tenant_assertion_usage' AND NOT polpermissive")" 2
    # probes: a batch counts once, with its offset; the API login sees nothing without the gateway's assertion
    T=$(q "INSERT INTO tenants (id, name, tier, region) VALUES (gen_random_uuid(), 'u37-probe-$$', 'standard', 'us-east-1') RETURNING id")
    q "DELETE FROM usage_meter_offsets WHERE topic = 'u37-probe'" >/dev/null
    mt() { PGUSER=$MT PGPASSWORD="${MT}_local_only" psql -X -q -v ON_ERROR_STOP=1 -tA -c "$1"; }
    rec="SELECT coalesce(usage_meter_record('u37-probe', 0, 0, 5, '[{\"tenant_id\":\"$T\",\"period\":\"2026-01\",\"predictions\":5}]')::text, 'stale')"
    want "$(mt "$rec")" 0
    want "$(mt "$rec")" stale
    want "$(mt "SELECT usage_meter_offset('u37-probe', 0)")" 5
    want "$(mt "SELECT usage_storage_record('$T', 77)")" t
    want "$(q "SELECT sum(predictions_ingested) || ' ' || sum(storage_bytes) FROM usage_counters WHERE tenant_id = '$T'")" "5 77"
    if mt "SELECT count(*) FROM usage_counters" >/dev/null 2>&1; then echo "$MT read usage_counters"; exit 1; fi
    rd() { PGUSER=$RD PGPASSWORD="${RD}_local_only" psql -X -q -v ON_ERROR_STOP=1 -tA "$@"; }
    want "$(rd -c "BEGIN" -c "SET LOCAL app.tenant_id = '$T'" -c "SELECT count(*) FROM usage_counters" -c "COMMIT" | grep -E '^[0-9]+$')" 0
    if rd -c "UPDATE usage_counters SET storage_bytes = 0" >/dev/null 2>&1; then echo "$RD updated usage_counters"; exit 1; fi
    q "DELETE FROM usage_meter_offsets WHERE topic = 'u37-probe'" >/dev/null
    # fail-closed: an unsafe fddp_usage_meter stops 0037 before any change
    S=u37_failclosed_$$
    q "DROP DATABASE IF EXISTS $S" >/dev/null; q "CREATE DATABASE $S" >/dev/null
    restore37() { q "ALTER ROLE $MT NOCREATEDB" >/dev/null; q "DROP DATABASE IF EXISTS $S" >/dev/null; }
    trap restore37 EXIT
    for f in $(ls "$R"/packages/db-schema/migrations/*.sql | sort); do
      case "$(basename "$f")" in 0037_*) break ;; esac
      PGDATABASE=$S psql -X -q -v ON_ERROR_STOP=1 -f "$f" >/dev/null
    done
    q "ALTER ROLE $MT CREATEDB" >/dev/null
    if PGDATABASE=$S psql -X -q -v ON_ERROR_STOP=1 -f "$R"/packages/db-schema/migrations/0037_usage_metering.sql >/tmp/u37-fc.log 2>&1; then
      echo "0037 applied despite an unsafe $MT"; exit 1; fi
    grep -q "fddp_usage_meter exists with an unsafe attribute" /tmp/u37-fc.log || { echo "unexpected error: $(tail -2 /tmp/u37-fc.log)"; exit 1; }
    want "$(PGDATABASE=$S q "SELECT to_regclass('public.usage_meter_offsets') IS NULL")" t
    echo "fddp_usage: usage and tenants read-only, nothing without an assertion; fddp_usage_meter: definer functions only, a batch counts once; fail-closed" ;;
  db-0043-health)  # Task 42: fddp_health has two definer functions and no table; fail-closed
    HW=fddp_health
    want "$(q "SELECT rolcanlogin AND NOT (rolsuper OR rolbypassrls OR rolcreaterole OR rolcreatedb OR rolreplication) FROM pg_roles WHERE rolname='$HW'")" t
    want "$(q "SELECT count(*) FROM pg_class c WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r','p','v') AND has_any_column_privilege('$HW', c.oid, 'SELECT, INSERT, UPDATE, REFERENCES')")" 0
    want "$(q "SELECT string_agg(proname, ' ' ORDER BY proname) FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND prosecdef AND has_function_privilege('$HW', oid, 'EXECUTE')")" "health_waiting_jobs health_workspaces"
    want "$(q "SELECT count(*) FROM pg_proc WHERE proname LIKE 'health\\_%' AND has_function_privilege('public', oid, 'EXECUTE')")" 0
    T=$(q "INSERT INTO tenants (id, name, tier, region) VALUES (gen_random_uuid(), 'c42-probe-$$', 'standard', 'us-east-1') RETURNING id")
    S=c42_failclosed_$$
    cleanup43() { q "ALTER ROLE $HW NOCREATEDB" >/dev/null 2>&1 || true; q "DROP DATABASE IF EXISTS $S" >/dev/null 2>&1 || true
      q "DELETE FROM tenants WHERE id = '$T'" >/dev/null 2>&1 || true; }
    trap cleanup43 EXIT
    hw() { PGUSER=$HW PGPASSWORD="${HW}_local_only" psql -X -q -v ON_ERROR_STOP=1 -tA -c "$1"; }
    if hw "SELECT count(*) FROM tenants" >/dev/null 2>&1; then echo "$HW read tenants"; exit 1; fi
    want "$(hw "SELECT name FROM health_workspaces() WHERE id = '$T'")" "c42-probe-$$"
    want "$(hw "SELECT string_agg(kind, ' ' ORDER BY kind) FROM health_waiting_jobs() WHERE oldest_seconds >= 0")" "activity_export alert alert_email baseline drift_export repair reprocess upload"
    # fail-closed: an unsafe fddp_health stops 0043 before any change
    q "CREATE DATABASE $S" >/dev/null
    for f in $(ls "$R"/packages/db-schema/migrations/*.sql | sort); do
      case "$(basename "$f")" in 0043_*) break ;; esac
      PGDATABASE=$S psql -X -q -v ON_ERROR_STOP=1 -f "$f" >/dev/null
    done
    q "ALTER ROLE $HW CREATEDB" >/dev/null
    if PGDATABASE=$S psql -X -q -v ON_ERROR_STOP=1 -f "$R"/packages/db-schema/migrations/0043_platform_health.sql >/tmp/c42-fc.log 2>&1; then
      echo "0043 applied despite an unsafe $HW"; exit 1; fi
    grep -q "fddp_health exists with an unsafe attribute" /tmp/c42-fc.log || { echo "unexpected error: $(tail -2 /tmp/c42-fc.log)"; exit 1; }
    want "$(PGDATABASE=$S q "SELECT count(*) FROM pg_proc WHERE proname = 'health_waiting_jobs'")" 0
    echo "fddp_health: two functions that read totals, no table; fail-closed" ;;
  db-0042-model-repair)  # Task 43: the setting and the repairs: fddp_registry asks and decides only; fddp_repair has definer functions only; off means off; attempts fence; files expire; fail-closed
    RW=fddp_repair
    want "$(q "SELECT rolcanlogin AND NOT (rolsuper OR rolbypassrls OR rolcreaterole OR rolcreatedb OR rolreplication) FROM pg_roles WHERE rolname='$RW'")" t
    want "$(q "SELECT count(*) FROM pg_class c WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r','p','v') AND has_any_column_privilege('$RW', c.oid, 'SELECT, INSERT, UPDATE, REFERENCES')")" 0
    want "$(q "SELECT string_agg(proname, ' ' ORDER BY proname) FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND prosecdef AND has_function_privilege('$RW', oid, 'EXECUTE')")" "repair_claim repair_fail repair_finish repair_heartbeat repair_inputs repair_purge"
    want "$(q "SELECT count(*) FROM pg_proc WHERE proname LIKE 'repair\\_%' AND (has_function_privilege('fddp_registry', oid, 'EXECUTE') OR has_function_privilege('public', oid, 'EXECUTE'))")" 0
    cols42() { q "SELECT coalesce(string_agg(attname, ',' ORDER BY attname), '') FROM pg_attribute WHERE attrelid = '$1'::regclass AND attnum > 0 AND NOT attisdropped AND has_column_privilege('fddp_registry', '$1', attname, '$2')"; }
    want "$(cols42 repair_jobs INSERT)" costs,from_day,model_id,model_version_id,target,tenant_id,to_day
    want "$(cols42 repair_jobs UPDATE)" chosen,created_version_id,decided_at,decision
    want "$(cols42 repair_model_files INSERT)$(cols42 repair_model_files UPDATE)" ""
    want "$(cols42 training_settings UPDATE)" enabled,updated_at
    for t in training_settings repair_jobs repair_model_files; do
      want "$(q "SELECT has_table_privilege('fddp_registry', '$t', 'DELETE') OR has_table_privilege('fddp_registry', '$t', 'TRUNCATE')")" f
      want "$(q "SELECT relrowsecurity FROM pg_class WHERE oid = '$t'::regclass")" t
      want "$(q "SELECT count(*) FROM pg_policy WHERE polrelid = '$t'::regclass AND polname = 'tenant_assertion' AND NOT polpermissive")" 1
    done
    T=$(q "INSERT INTO tenants (id, name, tier, region, retention_policy) VALUES (gen_random_uuid(), 'c43-probe-$$', 'standard', 'us-east-1', '{\"version\": 1, \"raw_archive_days\": 90}') RETURNING id")
    M=$(q "INSERT INTO models (tenant_id, name) VALUES ('$T', 'c43') RETURNING id")
    MV=$(q "INSERT INTO model_versions (model_id, tenant_id, version_label, feature_schema, status) VALUES ('$M', '$T', 'v1', '{\"x\":\"number\"}', 'active') RETURNING id")
    S=c43_failclosed_$$
    cleanup42() { q "ALTER ROLE $RW NOCREATEDB" >/dev/null 2>&1 || true; q "DROP DATABASE IF EXISTS $S" >/dev/null 2>&1 || true
      q "DELETE FROM repair_model_files WHERE tenant_id = '$T'; DELETE FROM repair_jobs WHERE tenant_id = '$T'; DELETE FROM training_settings WHERE tenant_id = '$T'; DELETE FROM model_versions WHERE tenant_id = '$T'; DELETE FROM models WHERE tenant_id = '$T'; DELETE FROM tenants WHERE id = '$T'" >/dev/null 2>&1 || true; }
    trap cleanup42 EXIT
    job() { q "INSERT INTO repair_jobs (tenant_id, model_id, model_version_id, from_day, to_day, target) VALUES ('$T', '$M', '$MV', ${1:-current_date - 9}, ${2:-current_date}, 'y') RETURNING id"; }
    rw() { PGUSER=$RW PGPASSWORD="${RW}_local_only" psql -X -q -v ON_ERROR_STOP=1 -tA -c "$1"; }
    state() { q "SELECT status || ' ' || coalesce(error_code, '-') FROM repair_jobs WHERE id = '$1'"; }
    files() { q "SELECT count(*) FROM repair_model_files WHERE job_id = '$1'"; }
    if job "current_date" "current_date - 1" >/dev/null 2>&1; then echo "accepted: days that end before they start"; exit 1; fi
    if job "current_date - 366" >/dev/null 2>&1; then echo "accepted: more than 366 days"; exit 1; fi
    for t in repair_jobs repair_model_files training_settings; do
      if rw "SELECT count(*) FROM $t" >/dev/null 2>&1; then echo "$RW read $t"; exit 1; fi
      want "$(PGUSER=fddp_registry PGPASSWORD=fddp_registry_local_only psql -X -q -v ON_ERROR_STOP=1 -tA -c "BEGIN" -c "SET LOCAL app.tenant_id = '$T'" -c "SELECT count(*) FROM $t" -c "COMMIT" | grep -E '^[0-9]+$')" 0
    done
    q "UPDATE repair_jobs SET status = 'failed', error_code = 'probe', finished_at = now() WHERE status IN ('pending', 'running')" >/dev/null
    # no row in training_settings means no: a waiting repair is refused, never started
    J=$(job); want "$(rw "SELECT count(*) FROM repair_claim(900)")" 0; want "$(state "$J")" "failed training_off"
    q "INSERT INTO training_settings (tenant_id, enabled) VALUES ('$T', true)" >/dev/null
    J=$(job); K=$(job)
    q "UPDATE tenants SET status = 'suspended' WHERE id = '$T'" >/dev/null; want "$(rw "SELECT count(*) FROM repair_claim(900)")" 0
    q "UPDATE tenants SET status = 'active' WHERE id = '$T'" >/dev/null
    want "$(rw "SELECT id::text || ' ' || tenant_id::text || ' ' || model_version_id::text || ' ' || attempt FROM repair_claim(900)")" "$J $T $MV 1"
    want "$(rw "SELECT count(*) FROM repair_claim(900)")" 0  # one at a time per tenant
    want "$(rw "SELECT feature_schema || ' ' || raw_archive_days FROM (SELECT feature_schema::text, raw_archive_days FROM repair_inputs('$J', 1)) i")" '{"x": "number"} 90'
    q "UPDATE repair_jobs SET heartbeat_at = now() - interval '16 minutes' WHERE id = '$J'" >/dev/null
    want "$(rw "SELECT attempt FROM repair_claim(900) WHERE id = '$J'")" 2
    want "$(rw "SELECT repair_heartbeat('$J', 1) OR repair_finish('$J', 1, '{}', 'x') OR repair_fail('$J', 1, 'late')")" f
    want "$(rw "SELECT count(*) FROM repair_inputs('$J', 1)")" 0
    want "$(rw "SELECT repair_heartbeat('$J', 2) AND repair_finish('$J', 2, '{\"best\": \"new_model\"}', 'x')")" t
    want "$(state "$J") $(files "$J")" "completed - 1"
    want "$(q "SELECT file_expires_at BETWEEN now() + interval '29 days' AND now() + interval '31 days' FROM repair_jobs WHERE id = '$J'")" t
    rw "SELECT repair_purge()" >/dev/null; want "$(files "$J")" 1
    q "UPDATE repair_jobs SET decision = 'rejected', decided_at = now() WHERE id = '$J'" >/dev/null
    rw "SELECT repair_purge()" >/dev/null; want "$(files "$J")" 0
    # turned off while a repair runs: it stops at its next sign of life, and nothing of it is kept
    want "$(rw "SELECT id FROM repair_claim(900)")" "$K"
    q "UPDATE training_settings SET enabled = false WHERE tenant_id = '$T'" >/dev/null
    want "$(rw "SELECT repair_finish('$K', 1, '{}', 'x')")" f; want "$(state "$K") $(files "$K")" "failed training_off 0"
    q "UPDATE training_settings SET enabled = true WHERE tenant_id = '$T'" >/dev/null
    J=$(job); q "UPDATE repair_jobs SET status = 'running', attempt = 3, started_at = now(), heartbeat_at = now() - interval '16 minutes' WHERE id = '$J'" >/dev/null
    want "$(rw "SELECT count(*) FROM repair_claim(900)")" 0; want "$(state "$J")" "failed worker_lost"
    # fail-closed: an unsafe fddp_repair stops 0042 before any change
    q "CREATE DATABASE $S" >/dev/null
    for f in $(ls "$R"/packages/db-schema/migrations/*.sql | sort); do
      case "$(basename "$f")" in 0042_*) break ;; esac
      PGDATABASE=$S psql -X -q -v ON_ERROR_STOP=1 -f "$f" >/dev/null
    done
    q "ALTER ROLE $RW CREATEDB" >/dev/null
    if PGDATABASE=$S psql -X -q -v ON_ERROR_STOP=1 -f "$R"/packages/db-schema/migrations/0042_model_repair.sql >/tmp/c43-fc.log 2>&1; then
      echo "0042 applied despite an unsafe $RW"; exit 1; fi
    grep -q "fddp_repair exists with an unsafe attribute" /tmp/c43-fc.log || { echo "unexpected error: $(tail -2 /tmp/c43-fc.log)"; exit 1; }
    want "$(PGDATABASE=$S q "SELECT to_regclass('public.repair_jobs') IS NULL")" t
    echo "fddp_registry: asks and decides, nothing without an assertion; fddp_repair: definer functions only; off means off; a lost attempt cannot finish; files expire; fail-closed" ;;
  db-0041-drift-exports)  # Task 39C: fddp_query creates and reads its exports only; fddp_drift_exporter has definer functions only; attempts fence; expiry; fail-closed
    EX=fddp_drift_exporter
    want "$(q "SELECT rolcanlogin AND NOT (rolsuper OR rolbypassrls OR rolcreaterole OR rolcreatedb OR rolreplication) FROM pg_roles WHERE rolname='$EX'")" t
    want "$(q "SELECT count(*) FROM pg_class c WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r','p','v') AND has_any_column_privilege('$EX', c.oid, 'SELECT, INSERT, UPDATE, REFERENCES')")" 0
    want "$(q "SELECT string_agg(proname, ' ' ORDER BY proname) FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND prosecdef AND proname LIKE 'drift\\_export\\_%' AND has_function_privilege('$EX', oid, 'EXECUTE')")" "drift_export_claim drift_export_expired drift_export_fail drift_export_finish drift_export_mark_expired"
    want "$(q "SELECT count(*) FROM pg_proc WHERE proname LIKE 'drift\\_export\\_%' AND (has_function_privilege('fddp_query', oid, 'EXECUTE') OR has_function_privilege('public', oid, 'EXECUTE'))")" 0
    want "$(q "SELECT string_agg(attname, ',' ORDER BY attname) FROM pg_attribute WHERE attrelid = 'drift_exports'::regclass AND attnum > 0 AND NOT attisdropped AND has_column_privilege('fddp_query', 'drift_exports', attname, 'INSERT')")" "feature_names,from_day,metric_types,model_version_id,requested_by,resolution,tenant_id,to_day"
    want "$(q "SELECT has_any_column_privilege('fddp_query', 'drift_exports', 'UPDATE') OR has_table_privilege('fddp_query', 'drift_exports', 'DELETE')")" f
    want "$(q "SELECT relrowsecurity FROM pg_class WHERE oid = 'drift_exports'::regclass")" t
    want "$(q "SELECT count(*) FROM pg_policy WHERE polrelid = 'drift_exports'::regclass AND polname = 'tenant_assertion' AND NOT polpermissive")" 1
    T=$(q "INSERT INTO tenants (id, name, tier, region) VALUES (gen_random_uuid(), 'c39-probe-$$', 'standard', 'us-east-1') RETURNING id")
    M=$(q "INSERT INTO models (tenant_id, name) VALUES ('$T', 'c39') RETURNING id")
    MV=$(q "INSERT INTO model_versions (model_id, tenant_id, version_label, feature_schema, status) VALUES ('$M', '$T', 'v1', '{\"x\":\"number\"}', 'active') RETURNING id")
    S=c39_failclosed_$$
    cleanup41() { q "ALTER ROLE $EX NOCREATEDB" >/dev/null 2>&1 || true; q "DROP DATABASE IF EXISTS $S" >/dev/null 2>&1 || true
      q "DELETE FROM drift_exports WHERE tenant_id = '$T'; DELETE FROM model_versions WHERE tenant_id = '$T'; DELETE FROM models WHERE tenant_id = '$T'; DELETE FROM tenants WHERE id = '$T'" >/dev/null 2>&1 || true; }
    trap cleanup41 EXIT
    job() { q "INSERT INTO drift_exports (tenant_id, model_version_id, requested_by, resolution, from_day, to_day) VALUES ('$T', '$MV', 'probe', '$1', $2) RETURNING id"; }
    for bad41 in "5m|current_date, current_date" "1d|current_date, current_date - 1" "1d|current_date - 366, current_date"; do
      if job "${bad41%%|*}" "${bad41#*|}" >/dev/null 2>&1; then echo "accepted: $bad41"; exit 1; fi
    done
    ex() { PGUSER=$EX PGPASSWORD="${EX}_local_only" psql -X -q -v ON_ERROR_STOP=1 -tA -c "$1"; }
    if ex "SELECT count(*) FROM drift_exports" >/dev/null 2>&1; then echo "$EX read drift_exports"; exit 1; fi
    q "UPDATE drift_exports SET status = 'failed', error_code = 'probe', finished_at = now() WHERE status IN ('pending', 'running')" >/dev/null
    J=$(job 1d "current_date - 365, current_date")
    want "$(PGUSER=fddp_query PGPASSWORD=fddp_query_local_only psql -X -q -v ON_ERROR_STOP=1 -tA -c "BEGIN" -c "SET LOCAL app.tenant_id = '$T'" -c "SELECT count(*) FROM drift_exports" -c "COMMIT" | grep -E '^[0-9]+$')" 0
    q "UPDATE tenants SET status = 'suspended' WHERE id = '$T'" >/dev/null
    want "$(ex "SELECT count(*) FROM drift_export_claim(600)")" 0
    q "UPDATE tenants SET status = 'active' WHERE id = '$T'" >/dev/null
    want "$(ex "SELECT id::text || ' ' || tenant_id::text || ' ' || model_version_id::text || ' ' || attempt FROM drift_export_claim(600)")" "$J $T $MV 1"
    want "$(ex "SELECT count(*) FROM drift_export_claim(600)")" 0
    q "UPDATE drift_exports SET started_at = now() - interval '11 minutes' WHERE id = '$J'" >/dev/null
    want "$(ex "SELECT attempt FROM drift_export_claim(600)")" 2
    want "$(ex "SELECT drift_export_finish('$J', 1, 5, 'late') OR drift_export_fail('$J', 1, 'late')")" f
    want "$(ex "SELECT drift_export_finish('$J', 2, 5, 'drift/$T/$J-2.csv')")" t
    want "$(q "SELECT status || ' ' || row_count || ' ' || (expires_at > now() + interval '6 days') FROM drift_exports WHERE id = '$J'")" "completed 5 true"
    want "$(ex "SELECT drift_export_mark_expired('$J')")" f
    q "UPDATE drift_exports SET expires_at = now() - interval '1 second' WHERE id = '$J'" >/dev/null
    want "$(ex "SELECT object_key FROM drift_export_expired(100) WHERE id = '$J'")" "drift/$T/$J-2.csv"
    want "$(ex "SELECT drift_export_mark_expired('$J')")" t
    want "$(q "SELECT status || ':' || coalesce(object_key, '') FROM drift_exports WHERE id = '$J'")" "expired:"
    J=$(job 1h "current_date, current_date")
    q "UPDATE drift_exports SET status = 'running', attempt = 5, started_at = now() - interval '11 minutes' WHERE id = '$J'" >/dev/null
    want "$(ex "SELECT count(*) FROM drift_export_claim(600)")" 0
    want "$(q "SELECT status || ' ' || error_code FROM drift_exports WHERE id = '$J'")" "failed worker_lost"
    # fail-closed: an unsafe fddp_drift_exporter stops 0041 before any change
    q "CREATE DATABASE $S" >/dev/null
    for f in $(ls "$R"/packages/db-schema/migrations/*.sql | sort); do
      case "$(basename "$f")" in 0041_*) break ;; esac
      PGDATABASE=$S psql -X -q -v ON_ERROR_STOP=1 -f "$f" >/dev/null
    done
    q "ALTER ROLE $EX CREATEDB" >/dev/null
    if PGDATABASE=$S psql -X -q -v ON_ERROR_STOP=1 -f "$R"/packages/db-schema/migrations/0041_drift_exports.sql >/tmp/c39-fc.log 2>&1; then
      echo "0041 applied despite an unsafe $EX"; exit 1; fi
    grep -q "fddp_drift_exporter exists with an unsafe attribute" /tmp/c39-fc.log || { echo "unexpected error: $(tail -2 /tmp/c39-fc.log)"; exit 1; }
    want "$(PGDATABASE=$S q "SELECT to_regclass('public.drift_exports') IS NULL")" t
    echo "fddp_query: creates and reads its exports, nothing without an assertion; fddp_drift_exporter: definer functions only; a lost attempt cannot finish; expiry; fail-closed" ;;
  ts-0010-metrics-export)  # Task 39C: fddp_metrics_exporter has one function: one tenant, one version, one resolution, in pages
    tq() { PGPORT=5433 PGDATABASE=fddp_metrics q "$1"; }
    EX=fddp_metrics_exporter
    want "$(tq "SELECT rolcanlogin AND NOT (rolsuper OR rolbypassrls OR rolcreaterole OR rolcreatedb OR rolreplication) FROM pg_roles WHERE rolname='$EX'")" t
    want "$(tq "SELECT count(*) FROM pg_class c WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r','p','v') AND has_any_column_privilege('$EX', c.oid, 'SELECT, INSERT, UPDATE, REFERENCES')")" 0
    want "$(tq "SELECT has_function_privilege('public', p.oid, 'EXECUTE') OR has_function_privilege('fddp_metrics_reader', p.oid, 'EXECUTE') OR NOT has_function_privilege('$EX', p.oid, 'EXECUTE') FROM pg_proc p WHERE proname = 'metrics_export_rows'")" f
    T=$(tq "SELECT gen_random_uuid()"); O=$(tq "SELECT gen_random_uuid()"); V=$(tq "SELECT gen_random_uuid()")
    cleanup10() { tq "DELETE FROM drift_metrics_rollups WHERE model_version_id = '$V'" >/dev/null; }
    trap cleanup10 EXIT
    D="date_trunc('day', now(), 'UTC') - interval '5 days'"
    tq "INSERT INTO drift_metrics_rollups (tenant_id, model_version_id, feature_name, metric_type, resolution, window_start, window_end, value, sample_count)
        SELECT t::uuid, '$V', f, 'psi', '1d', d, d + interval '1 day', 1, 1 FROM unnest(ARRAY['$T','$O']) t, unnest(ARRAY['b','B','a']) f,
               generate_series($D - interval '1 day', $D + interval '2 days', interval '1 day') d" >/dev/null
    inX() { PGPORT=5433 PGDATABASE=fddp_metrics PGUSER=$EX PGPASSWORD="${EX}_local_only" psql -X -q -v ON_ERROR_STOP=1 -tA -c "BEGIN" -c "SELECT set_config('app.tenant_id', '$T', true)" -c "$1" -c "COMMIT" | sed -n 2p; }
    rowsof() { echo "metrics_export_rows('$1','$V','1d',$D,$D + interval '2 days',$2)"; }
    want "$(inX "SELECT string_agg(feature_name, '' ORDER BY n) FROM (SELECT *, row_number() OVER () n FROM $(rowsof "$T" "NULL,NULL,NULL,NULL,NULL,100")) r")" "BabBab"
    want "$(inX "SELECT string_agg(feature_name, '' ORDER BY n) FROM (SELECT *, row_number() OVER () n FROM $(rowsof "$T" "NULL,NULL,$D,'a','psi',2")) r")" "bB"
    want "$(inX "SELECT count(*) FROM $(rowsof "$T" "ARRAY['a'],ARRAY['psi'],NULL,NULL,NULL,100")")" 2
    want "$(inX "SELECT count(*) FROM $(rowsof "$T" "NULL,ARRAY['ks'],NULL,NULL,NULL,100")")" 0
    if inX "SELECT count(*) FROM $(rowsof "$O" "NULL,NULL,NULL,NULL,NULL,100")" 2>/dev/null | grep -q .; then echo "another tenant's rows were read"; exit 1; fi
    if inX "SELECT count(*) FROM metrics_export_rows('$T','$V','5m',$D,$D + interval '1 day',NULL,NULL,NULL,NULL,NULL,100)" 2>/dev/null | grep -q .; then echo "5m accepted"; exit 1; fi
    if inX "SELECT count(*) FROM drift_metrics_rollups" 2>/dev/null | grep -q .; then echo "$EX read the table"; exit 1; fi
    echo "fddp_metrics_exporter: one function, the transaction's tenant only; pages without gaps or repeats, bytewise order" ;;
  db-0040-rolling-baselines)  # Task 39B: a window's CHECKs; due forward only and never today; done/failed act on the due window only; one login per function; refused before 0031
    T=$(q "INSERT INTO tenants (id, name, tier, region) VALUES (gen_random_uuid(), 'r40-probe-$$', 'standard', 'us-east-1') RETURNING id")
    M=$(q "INSERT INTO models (tenant_id, name) VALUES ('$T', 'r40') RETURNING id")
    MV=$(q "INSERT INTO model_versions (model_id, tenant_id, version_label, feature_schema, status) VALUES ('$M', '$T', 'v1', '{\"x\":\"number\"}', 'active') RETURNING id")
    S=r40_failclosed_$$
    cleanup40() { q "DROP DATABASE IF EXISTS $S" >/dev/null 2>&1 || true
      q "DELETE FROM concept_evaluation_queue WHERE tenant_id = '$T'; DELETE FROM baselines WHERE tenant_id = '$T'; DELETE FROM model_versions WHERE tenant_id = '$T'; DELETE FROM models WHERE tenant_id = '$T'; DELETE FROM tenants WHERE id = '$T'" >/dev/null 2>&1 || true; }
    trap cleanup40 EXIT
    base() { q "INSERT INTO baselines (model_version_id, tenant_id, type, reference_pointer, rolling_days) VALUES ('$MV', '$T', '$1', $2, $3) RETURNING id"; }
    for bad40 in "rolling NULL 6" "rolling NULL 91" "static 's3://b/k' 30"; do
      # shellcheck disable=SC2086
      if base $bad40 >/dev/null 2>&1; then echo "accepted: $bad40"; exit 1; fi
    done
    ST=$(base static "'s3://b/k'" NULL); B=$(base rolling NULL 7)
    if q "UPDATE baselines SET window_to = current_date WHERE id = '$B'" >/dev/null 2>&1; then echo "half a window stored"; exit 1; fi
    if q "UPDATE baselines SET refresh_day = current_date WHERE id = '$ST'" >/dev/null 2>&1; then echo "a static baseline made due"; exit 1; fi
    ago() { q "SELECT (now() AT TIME ZONE 'UTC')::date - $1"; }
    as() { PGUSER=$1 PGPASSWORD="${1}_local_only" psql -X -q -v ON_ERROR_STOP=1 -tA -c "$2"; }
    BT=fddp_batch; WK=fddp_baseline_stats; ONE='{"x": 1}'
    row() { q "SELECT concat_ws(' ', stats_status, coalesce(window_from::text, '-'), coalesce(window_to::text, '-'), coalesce(refresh_day::text, '-'), coalesce(stats_error, '-'), coalesce(refresh_error, '-'), coalesce(computed_stats->>'x', '-')) FROM baselines WHERE id = '$B'"; }
    mine() { as $WK "SELECT window_from || ' ' || window_to FROM rolling_baselines_pending(100) WHERE id = '$B'"; }
    # a new baseline: the days up to yesterday; the first failure fails it; the next night tries again
    want "$(mine)" "$(ago 7) $(ago 1)"
    want "$(as $WK "SELECT rolling_baseline_schema('$T', '$B')::text")" '{"x": "number"}'
    want "$(as $WK "SELECT rolling_baseline_failed('$T', '$B', '$(ago 1)', 'no data')")" t
    want "$(row)" "failed - - - no data - -"
    want "$(mine)" ""
    as $BT "SELECT rolling_baselines_due('$(ago 2)')" >/dev/null
    want "$(row)" "pending - - $(ago 2) - - -"
    want "$(mine)" "$(ago 8) $(ago 2)"
    # stored only for the window that is due, by the baseline's own tenant
    want "$(as $WK "SELECT rolling_baseline_done('$T', '$B', '$(ago 3)', 7, '$ONE', NULL)")" f
    want "$(as $WK "SELECT rolling_baseline_done(gen_random_uuid(), '$B', '$(ago 2)', 7, '$ONE', NULL)")" f
    want "$(as $WK "SELECT rolling_baseline_done('$T', '$B', '$(ago 2)', 5, '$ONE', NULL)")" t
    want "$(row)" "ready $(ago 8) $(ago 2) - - - 1"
    # forward only, never the day in progress; the statistics in use stay while due and after a failure
    as $BT "SELECT rolling_baselines_due('$(ago 2)')" >/dev/null; as $BT "SELECT rolling_baselines_due('$(ago 5)')" >/dev/null
    want "$(as $BT "SELECT rolling_baselines_due('$(ago 0)')")" 0
    want "$(mine)" ""
    as $BT "SELECT rolling_baselines_due('$(ago 1)')" >/dev/null
    want "$(row)" "ready $(ago 8) $(ago 2) $(ago 1) - - 1"
    want "$(as $WK "SELECT rolling_baseline_failed('$T', '$B', '$(ago 1)', 'no data')")" t
    want "$(row)" "ready $(ago 8) $(ago 2) - - no data 1"
    as $BT "SELECT rolling_baselines_due('$(ago 1)')" >/dev/null
    want "$(as $WK "SELECT rolling_baseline_done('$T', '$B', '$(ago 1)', 7, '{\"x\": 2}', NULL)")" t
    want "$(row)" "ready $(ago 7) $(ago 1) - - - 2"
    # rolling and static baselines do not mix; a suspended tenant is left alone
    want "$(as $WK "SELECT count(*) FROM list_baselines_pending_stats(100) WHERE id = '$B'")" 0
    want "$(as $WK "SELECT rolling_baseline_done('$T', '$ST', '$(ago 1)', 7, '$ONE', NULL)")" f
    q "UPDATE baselines SET window_from = window_from - 1, window_to = window_to - 1 WHERE id = '$B'; UPDATE tenants SET status = 'suspended' WHERE id = '$T'" >/dev/null
    as $BT "SELECT rolling_baselines_due('$(ago 1)')" >/dev/null
    want "$(q "SELECT refresh_day IS NULL FROM baselines WHERE id = '$B'")" t
    q "UPDATE tenants SET status = 'active' WHERE id = '$T'" >/dev/null
    # one login per function
    want "$(q "SELECT string_agg(p.proname || ':' || r.rolname, ' ' ORDER BY p.proname, r.rolname) FROM pg_proc p, pg_roles r WHERE p.proname LIKE 'rolling\\_baseline%' AND r.rolname LIKE 'fddp\\_%' AND NOT r.rolsuper AND has_function_privilege(r.rolname, p.oid, 'EXECUTE')")" \
      "rolling_baseline_done:$WK rolling_baseline_failed:$WK rolling_baseline_schema:$WK rolling_baselines_due:$BT rolling_baselines_pending:$WK"
    # concept_enqueue takes the regression metrics, and still nothing unknown
    want "$(as $BT "SELECT concept_enqueue('$T', '$MV', 'price', '$(ago 1)', '{\"mae\": 1.5, \"rmse\": 2, \"bias\": -0.5, \"cusum_mae\": 0, \"cusum_rmse\": 0}')")" t
    if as $BT "SELECT concept_enqueue('$T', '$MV', 'price', '$(ago 1)', '{\"cusum_bias\": 1}')" >/dev/null 2>&1; then echo "cusum_bias enqueued"; exit 1; fi
    # fail-closed: without 0031 nothing is applied
    q "DROP DATABASE IF EXISTS $S" >/dev/null; q "CREATE DATABASE $S" >/dev/null
    for f in $(ls "$R"/packages/db-schema/migrations/*.sql | sort); do
      case "$(basename "$f")" in 0031_*) break ;; esac
      PGDATABASE=$S psql -X -q -v ON_ERROR_STOP=1 -f "$f" >/dev/null
    done
    if PGDATABASE=$S psql -X -q -v ON_ERROR_STOP=1 -f "$R"/packages/db-schema/migrations/0040_rolling_baselines.sql >/tmp/r40-fc.log 2>&1; then
      echo "0040 applied without 0031"; exit 1; fi
    grep -q "apply 0031 first" /tmp/r40-fc.log || { echo "unexpected error: $(tail -2 /tmp/r40-fc.log)"; exit 1; }
    want "$(PGDATABASE=$S q "SELECT count(*) FROM information_schema.columns WHERE table_name = 'baselines' AND column_name = 'rolling_days'")" 0
    echo "rolling baselines: 7-90 days; due forward only, never today; stored only for the due window; a failed refresh keeps the statistics; one login per function; refused before 0031" ;;
  ts-0009-regression)  # Task 39B: the concept functions take mae, rmse, bias and their CUSUMs; everything else as before
    tq() { PGPORT=5433 PGDATABASE=fddp_metrics q "$1"; }
    T=$(tq "SELECT gen_random_uuid()"); V=$(tq "SELECT gen_random_uuid()")
    cleanup9() { tq "DELETE FROM drift_metrics_rollups WHERE model_version_id = '$V'" >/dev/null; }
    trap cleanup9 EXIT
    D="date_trunc('day', now(), 'UTC') - interval '1 day'"
    inT() { PGPORT=5433 PGDATABASE=fddp_metrics PGUSER=fddp_metrics_batch PGPASSWORD=fddp_metrics_batch_local_only psql -X -q -v ON_ERROR_STOP=1 -tA -c "BEGIN" -c "SELECT set_config('app.tenant_id', '$T', true)" -c "$1" -c "COMMIT"; }
    inT "SELECT metrics_concept_replace('$T','$V','price',$D,'metrics',ARRAY['mae','rmse','bias','label_count'],ARRAY[8,8.5,-2,40]::float8[],ARRAY[40,40,40,40]::bigint[])" >/dev/null
    inT "SELECT metrics_concept_replace('$T','$V','price',$D,'cusum',ARRAY['cusum_mae','cusum_rmse'],ARRAY[1,2]::float8[],ARRAY[0,0]::bigint[])" >/dev/null
    want "$(tq "SELECT string_agg(metric_type || ':' || value, ' ' ORDER BY metric_type) FROM drift_metrics_rollups WHERE model_version_id = '$V'")" "bias:-2 cusum_mae:1 cusum_rmse:2 label_count:40 mae:8 rmse:8.5"
    inT "SELECT metrics_concept_replace('$T','$V','price',$D,'metrics',ARRAY['label_count'],ARRAY[3]::float8[],ARRAY[3]::bigint[])" >/dev/null
    want "$(tq "SELECT string_agg(metric_type || ':' || value, ' ' ORDER BY metric_type) FROM drift_metrics_rollups WHERE model_version_id = '$V'")" "cusum_mae:1 cusum_rmse:2 label_count:3"
    want "$(inT "SELECT count(*) FROM metrics_concept_series('$T','$V','price','rmse',$D - interval '89 days',$D)" | sed -n 2p)" 0
    for bad9 in "'metrics',ARRAY['cusum_mae']" "'cusum',ARRAY['mae']" "'cusum',ARRAY['cusum_bias']" "'metrics',ARRAY['mape']"; do
      if inT "SELECT metrics_concept_replace('$T','$V','price',$D,$bad9,ARRAY[1]::float8[],ARRAY[1]::bigint[])" >/dev/null 2>&1; then echo "accepted: $bad9"; exit 1; fi
    done
    echo "regression metrics stored and replaced exactly; a kind takes only its own names; no CUSUM of bias" ;;
  db-0039-escalation)  # Task 39A: the two rule settings and their CHECKs; escalate once and only an open warning; the engine's functions only; refused before 0032
    E=fddp_alert_engine
    T=$(q "INSERT INTO tenants (id, name, tier, region) VALUES (gen_random_uuid(), 'a39-probe-$$', 'standard', 'us-east-1') RETURNING id")
    M=$(q "INSERT INTO models (tenant_id, name) VALUES ('$T', 'a39') RETURNING id")
    MV=$(q "INSERT INTO model_versions (model_id, tenant_id, version_label, feature_schema, status) VALUES ('$M', '$T', 'v1', '{\"x\":\"number\"}', 'active') RETURNING id")
    S=a39_failclosed_$$
    cleanup39() { q "DROP DATABASE IF EXISTS $S" >/dev/null 2>&1 || true
      q "DELETE FROM audit_outbox WHERE tenant_id = '$T'; DELETE FROM alert_event_outbox WHERE tenant_id = '$T'; DELETE FROM alerts WHERE tenant_id = '$T'; DELETE FROM alert_rules WHERE tenant_id = '$T'; DELETE FROM model_versions WHERE tenant_id = '$T'; DELETE FROM models WHERE tenant_id = '$T'; DELETE FROM tenants WHERE id = '$T'" >/dev/null 2>&1 || true; }
    trap cleanup39 EXIT
    # rule <comparison> <critical_threshold> <critical_after>, threshold 0.5
    rule() { q "INSERT INTO alert_rules (model_version_id, tenant_id, feature_name, metric_type, threshold, comparison, critical_threshold, critical_after) VALUES ('$MV', '$T', 'x', 'psi', 0.5, '$1', $2, $3) RETURNING id"; }
    for ok39 in "gt 0.6 NULL" "gte 0.6 2" "lt 0.4 10000" "lte NULL 3" "gt NULL NULL"; do
      # shellcheck disable=SC2086
      rule $ok39 >/dev/null || { echo "refused: $ok39"; exit 1; }
    done
    for bad39 in "gt 0.5 NULL" "gt 0.4 NULL" "gte 0.4 NULL" "lt 0.6 NULL" "lte 0.5 NULL" "gt 'NaN' NULL" "gt 'Infinity' NULL" "lt '-Infinity' NULL" "gt NULL 1" "gt NULL 10001"; do
      # shellcheck disable=SC2086
      if rule $bad39 >/dev/null 2>&1; then echo "accepted: $bad39"; exit 1; fi
    done
    RU=$(rule gt 0.6 2)
    if q "UPDATE alert_rules SET threshold = 0.7 WHERE id = '$RU'" >/dev/null 2>&1; then echo "threshold moved past critical_threshold"; exit 1; fi
    # the engine's login: settings, a new critical alert, one escalation, never on a critical or closed alert
    as() { PGUSER=$E PGPASSWORD="${E}_local_only" psql -X -q -v ON_ERROR_STOP=1 -tA "$@"; }
    refused() { if as -c "$1" >/dev/null 2>&1; then echo "$E was allowed: $1"; exit 1; fi; }
    want "$(as -c "SELECT alert_rule_id || ' ' || critical_threshold || ' ' || critical_after FROM alert_engine_critical_settings(ARRAY['$RU']::uuid[])")" "$RU 0.6 2"
    AL=$(as -c "SELECT alert_engine_alert_new('$RU', now(), now(), 0.55, now())")
    q "UPDATE alerts SET status = 'acknowledged' WHERE id = '$AL'" >/dev/null
    want "$(as -c "SELECT id || ' ' || status || ' ' || severity FROM alert_engine_open_alert('$RU')")" "$AL acknowledged warning"
    as -c "SELECT alert_engine_alert_escalate('$AL', now(), now(), 0.7, now() + interval '1 hour', false)" >/dev/null
    want "$(q "SELECT severity || ' ' || status || ' ' || breach_count || ' ' || (suppressed_until > now()) FROM alerts WHERE id = '$AL'")" "critical escalated 2 true"
    refused "SELECT alert_engine_alert_escalate('$AL', now(), now(), 0.7, now(), false)"
    as -c "SELECT alert_engine_outbox_add(gen_random_uuid(), '$AL', 'escalated', '\\x0a')" >/dev/null
    refused "SELECT alert_engine_outbox_add(gen_random_uuid(), '$AL', 'other', '\\x0a')"
    PL="convert_to('{\"before\":{},\"after\":{}}', 'UTF8')"
    as -c "SELECT alert_engine_audit_add(gen_random_uuid(), '$T', 'alert.escalated', '$AL', 's', $PL, encode(sha256($PL), 'hex'), '')" >/dev/null
    q "UPDATE alerts SET status = 'resolved', severity = 'warning', resolved_at = now() WHERE id = '$AL'" >/dev/null
    refused "SELECT alert_engine_alert_escalate('$AL', now(), now(), 0.7, now(), false)"
    AL2=$(as -c "SELECT alert_engine_alert_new_critical('$RU', now(), now(), 0.7, now())")
    want "$(q "SELECT severity || ' ' || status FROM alerts WHERE id = '$AL2'")" "critical new"
    # nobody else runs the new functions
    want "$(q "SELECT count(*) FROM pg_proc p, pg_roles r WHERE p.proname IN ('alert_engine_critical_settings','alert_engine_open_alert','alert_engine_alert_new_critical','alert_engine_alert_escalate') AND r.rolname LIKE 'fddp\\_%' AND NOT r.rolsuper AND r.rolname NOT IN ('$E', 'fddp_app') AND has_function_privilege(r.rolname, p.oid, 'EXECUTE')")" 0
    # fail-closed: without 0032 nothing is applied
    q "DROP DATABASE IF EXISTS $S" >/dev/null; q "CREATE DATABASE $S" >/dev/null
    for f in $(ls "$R"/packages/db-schema/migrations/*.sql | sort); do
      case "$(basename "$f")" in 0032_*) break ;; esac
      PGDATABASE=$S psql -X -q -v ON_ERROR_STOP=1 -f "$f" >/dev/null
    done
    if PGDATABASE=$S psql -X -q -v ON_ERROR_STOP=1 -f "$R"/packages/db-schema/migrations/0039_alert_escalation.sql >/tmp/a39-fc.log 2>&1; then
      echo "0039 applied without 0032"; exit 1; fi
    grep -q "apply 0032 first" /tmp/a39-fc.log || { echo "unexpected error: $(tail -2 /tmp/a39-fc.log)"; exit 1; }
    want "$(PGDATABASE=$S q "SELECT count(*) FROM information_schema.columns WHERE table_name = 'alert_rules' AND column_name LIKE 'critical%'")" 0
    echo "alert_rules: critical settings beyond the threshold only; fddp_alert_engine escalates an open warning once, nothing else; no other login; refused before 0032" ;;
  db-0038-batch-upload)  # Task 38: fddp_ingestion registers files and reads its tenant's jobs; fddp_batch_upload has definer functions only; attempts fence each other; fail-closed
    AP=fddp_ingestion; WK=fddp_batch_upload
    want "$(q "SELECT rolcanlogin AND NOT (rolsuper OR rolbypassrls OR rolcreaterole OR rolcreatedb OR rolreplication) FROM pg_roles WHERE rolname='$WK'")" t
    want "$(q "SELECT count(*) FROM pg_class c WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r','p','v') AND (has_table_privilege('$WK', c.oid, 'SELECT, INSERT, UPDATE, DELETE') OR has_any_column_privilege('$WK', c.oid, 'SELECT, INSERT, UPDATE'))")" 0
    want "$(q "SELECT string_agg(proname, ' ' ORDER BY proname) FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND prosecdef AND has_function_privilege('$WK', oid, 'EXECUTE') AND proname LIKE 'batch\\_upload\\_%'")" "batch_upload_claim batch_upload_finish batch_upload_record batch_upload_release"
    want "$(q "SELECT count(*) FROM pg_proc WHERE proname LIKE 'batch\\_upload\\_%' AND (has_function_privilege('$AP', oid, 'EXECUTE') OR has_function_privilege('public', oid, 'EXECUTE'))")" 0
    want "$(q "SELECT string_agg(attname, ' ' ORDER BY attname) FROM pg_attribute WHERE attrelid = 'batch_upload_jobs'::regclass AND attnum > 0 AND NOT attisdropped AND has_column_privilege('$AP', 'batch_upload_jobs', attname, 'INSERT')")" "etag model_id model_version_id object_key size_bytes tenant_id"
    want "$(q "SELECT relrowsecurity FROM pg_class WHERE oid = 'batch_upload_jobs'::regclass")" t
    want "$(q "SELECT string_agg(polname || ':' || polpermissive, ' ' ORDER BY polname) FROM pg_policy WHERE polrelid = 'batch_upload_jobs'::regclass")" "tenant_assertion:false tenant_isolation:true"
    # probes: a job's life, a takeover, and what each login may not do (everything of the probe is removed again)
    T=$(q "INSERT INTO tenants (id, name, tier, region) VALUES (gen_random_uuid(), 'b38-probe-$$', 'standard', 'us-east-1') RETURNING id")
    q "UPDATE batch_upload_jobs SET status = 'failed', error_code = 'test_cleanup', finished_at = now() WHERE status IN ('pending', 'running')" >/dev/null
    M=$(q "INSERT INTO models (tenant_id, name) VALUES ('$T', 'b38') RETURNING id")
    MV=$(q "INSERT INTO model_versions (model_id, tenant_id, version_label, feature_schema, status) VALUES ('$M', '$T', 'v1', '{\"x\":\"number\"}', 'active') RETURNING id")
    J=$(q "INSERT INTO batch_upload_jobs (tenant_id, model_id, model_version_id, object_key, etag, size_bytes) VALUES ('$T', '$M', '$MV', 'uploads/b38-$$', 'e', 1) RETURNING id")
    wk() { PGUSER=$WK PGPASSWORD="${WK}_local_only" psql -X -q -v ON_ERROR_STOP=1 -tA -c "$1"; }
    want "$(wk "SELECT id || ' ' || tenant_id || ' ' || attempt || ' ' || rows_done || ' ' || version_status FROM batch_upload_claim(60)")" "$J $T 1 0 active"
    want "$(wk "SELECT count(*) FROM batch_upload_claim(60)")" 0
    want "$(wk "SELECT batch_upload_record('$J', 1, 0, 3, 2, 1, '[{\"row\":3,\"field\":\"features.x\",\"message\":\"m\"}]')")" t
    want "$(wk "SELECT batch_upload_record('$J', 1, 0, 3, 2, 1, '[]')")" f
    want "$(wk "SELECT batch_upload_record('$J', 2, 3, 4, 1, 0, '[]')")" f
    want "$(wk "SELECT batch_upload_finish('$J', 1, NULL, '[]')")" t
    want "$(q "SELECT status || ' ' || rows_done || ' ' || rows_accepted || ' ' || rows_rejected || ' ' || jsonb_array_length(errors) FROM batch_upload_jobs WHERE id = '$J'")" "completed 3 2 1 1"
    if wk "SELECT count(*) FROM batch_upload_jobs" >/dev/null 2>&1; then echo "$WK read batch_upload_jobs"; exit 1; fi
    ap() { PGUSER=$AP PGPASSWORD="${AP}_local_only" psql -X -q -v ON_ERROR_STOP=1 -tA "$@"; }
    want "$(ap -c "BEGIN" -c "SET LOCAL app.tenant_id = '$T'" -c "SELECT count(*) FROM batch_upload_jobs" -c "COMMIT" | grep -E '^[0-9]+$')" 0
    if ap -c "BEGIN" -c "SET LOCAL app.tenant_id = '$T'" -c "INSERT INTO batch_upload_jobs (tenant_id, model_id, model_version_id, object_key, etag, size_bytes) VALUES ('$T', '$M', '$MV', 'uploads/b38b-$$', 'e', 1)" -c "COMMIT" >/dev/null 2>&1; then
      echo "$AP registered a file without the gateway's assertion"; exit 1; fi
    q "DELETE FROM batch_upload_jobs WHERE tenant_id = '$T'" >/dev/null
    # fail-closed: an unsafe fddp_batch_upload stops 0038 before any change
    S=b38_failclosed_$$
    q "DROP DATABASE IF EXISTS $S" >/dev/null; q "CREATE DATABASE $S" >/dev/null
    restore38() { q "ALTER ROLE $WK NOCREATEDB" >/dev/null; q "DROP DATABASE IF EXISTS $S" >/dev/null; }
    trap restore38 EXIT
    for f in $(ls "$R"/packages/db-schema/migrations/*.sql | sort); do
      case "$(basename "$f")" in 0038_*) break ;; esac
      PGDATABASE=$S psql -X -q -v ON_ERROR_STOP=1 -f "$f" >/dev/null
    done
    q "ALTER ROLE $WK CREATEDB" >/dev/null
    if PGDATABASE=$S psql -X -q -v ON_ERROR_STOP=1 -f "$R"/packages/db-schema/migrations/0038_batch_upload.sql >/tmp/b38-fc.log 2>&1; then
      echo "0038 applied despite an unsafe $WK"; exit 1; fi
    grep -q "fddp_batch_upload exists with an unsafe attribute" /tmp/b38-fc.log || { echo "unexpected error: $(tail -2 /tmp/b38-fc.log)"; exit 1; }
    want "$(PGDATABASE=$S q "SELECT to_regclass('public.batch_upload_jobs') IS NULL")" t
    echo "fddp_ingestion: registers files, reads its tenant's jobs, nothing without an assertion; fddp_batch_upload: definer functions only, attempts fence each other; fail-closed" ;;
  *) echo "unknown check: $ID"; exit 2 ;;
esac
echo "OK $ID"
