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
    want "$(q "SELECT has_column_privilege('fddp_baseline_stats','baselines','computed_stats','UPDATE') AND NOT has_column_privilege('fddp_baseline_stats','baselines','reference_pointer','UPDATE') AND NOT has_column_privilege('fddp_baseline_stats','baselines','tenant_id','UPDATE')")" t
    want "$(q "SELECT count(*) FROM pg_proc WHERE proname IN ('list_baselines_pending_stats','list_retention_policies') AND prosecdef")" 2 ;;
  ts-migrate)
    (cd "$R" && TIMESCALE_HOST=localhost TIMESCALE_PORT=5433 TIMESCALE_USER=fddp_dev TIMESCALE_PASSWORD=fddp_dev_local_only TIMESCALE_DB=fddp_metrics bash packages/db-schema/timeseries/migrate.sh)
    want "$(PGPORT=5433 PGDATABASE=fddp_metrics q "SELECT count(*) FROM timescaledb_information.hypertables WHERE hypertable_name='drift_metrics'")" 1 ;;
  *) echo "unknown check: $ID"; exit 2 ;;
esac
echo "OK $ID"
