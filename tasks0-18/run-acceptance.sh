#!/usr/bin/env bash
# run-acceptance.sh <repo-dir> <out-dir>
# Runs every `job:` step the Tasks 0-18 checklists name, against the repo's own
# dev stack (`make dev-up`), and records machine-readable results for checker.py:
#   <out>/steps.tsv            step id <TAB> exit code
#   <out>/logs/<step>.log      full output of each step
#   <out>/go/<module>.json     `go test -json` per Go module
#   <out>/py/junit.xml         pytest results (drift-engine)
#   <out>/py/stats-junit.xml   pytest results (r8: workers/baseline-stats-worker)
#   <out>/ts/vitest.json       Vitest results (web-dashboard)
# The workflow uploads a sanitized copy of these (sanitize-results.py, R-77), never <out> itself.
# Based on the Task 19 package's 06_regression scripts (the recipe behind the
# 2026-11-04 run: 1,024 PASS / 0 FAIL / 0 SKIP), with the dev stack in place of
# pg_createcluster. Go tests use franz-go's in-process kfake and an S3 fake by
# design; real Kafka/MinIO are exercised only by the kits.
# Every step runs even if an earlier one failed; the step's exit code is the record.
set -uo pipefail
H="$(cd "$(dirname "$0")" && pwd)"
R="$(cd "${1:?usage: run-acceptance.sh <repo-dir> <out-dir>}" && pwd)"
O="$(mkdir -p "${2:?out-dir}" && cd "$2" && pwd)"
W="$O/work"; mkdir -p "$O/logs" "$O/go" "$O/py" "$O/ts" "$W"
: > "$O/steps.tsv"
export PYTHONDONTWRITEBYTECODE=1 PIP_DISABLE_PIP_VERSION_CHECK=1 GOFLAGS=-mod=readonly GOTOOLCHAIN=local

# ONLY_STEPS (quick test workflow only, fddp-quick-test.yml): a space-separated list of step ids; every
# other step is skipped and not recorded. Unset (the full acceptance run): every step runs, as before.
ONLY_STEPS="${ONLY_STEPS:-}"
step() {  # step <id> <command...>
  local id="$1"; shift
  if [ -n "$ONLY_STEPS" ] && [[ " $ONLY_STEPS " != *" $id "* ]]; then return 0; fi
  echo "::group::$id"
  ( set -o pipefail; "$@" ) > "$O/logs/$id.log" 2>&1
  local rc=$?
  tail -n 20 "$O/logs/$id.log"; echo "== $id exit=$rc"; echo "::endgroup::"
  printf '%s\t%s\n' "$id" "$rc" >> "$O/steps.tsv"
}

# ---- environment for the Go suites (06_regression/env.sh, dev-stack ports) ----
# Exported only by go_env(), AFTER the stack and databases are set up: docker compose
# reads POSTGRES_*/TIMESCALE_*/REDIS_* for interpolation, so exporting these before
# `make dev-up` would create the containers with the app role as superuser (run 5).
go_env() {
  export POSTGRES_HOST=localhost POSTGRES_PORT=5432 POSTGRES_DB=fddp POSTGRES_USER=fddp_app POSTGRES_PASSWORD=fddp_app_local_only
  export POSTGRES_ADMIN_USER=fddp_dev POSTGRES_ADMIN_PASSWORD=fddp_dev_local_only
  export TIMESCALE_HOST=localhost TIMESCALE_PORT=5433 TIMESCALE_DB=fddp_metrics TIMESCALE_USER=fddp_metrics_app TIMESCALE_PASSWORD=fddp_metrics_app_local_only
  export TEST_REDIS_ADDR=localhost:6379 REDIS_ADDR=localhost:6379 REDIS_PASSWORD=fddp_dev_local_only
  export TEST_POSTGRES_OWNER_DSN="postgres://fddp_dev:fddp_dev_local_only@localhost:5432/fddp?sslmode=disable"
  export TEST_POSTGRES_APP_DSN="postgres://fddp_app:fddp_app_local_only@localhost:5432/fddp?sslmode=disable"
  export QUERY_TEST_TSDB_OWNER_USER=fddp_dev QUERY_TEST_TSDB_OWNER_PASSWORD=fddp_dev_local_only QUERY_TEST_METRICS_WRITER_PASSWORD=fddp_metrics_app_local_only
  export TEST_ARCHIVE_RETENTION_PASSWORD=fddp_archive_retention_local_only  # r8: archival-worker retention integration test
}
# The stack must be created with the repository's own defaults: clear anything inherited.
unset POSTGRES_HOST POSTGRES_PORT POSTGRES_DB POSTGRES_USER POSTGRES_PASSWORD TIMESCALE_HOST TIMESCALE_PORT TIMESCALE_DB \
      TIMESCALE_USER TIMESCALE_PASSWORD REDIS_PASSWORD REDIS_PORT KAFKA_PORT MINIO_ROOT_USER MINIO_ROOT_PASSWORD MINIO_API_PORT MINIO_CONSOLE_PORT
PG() { PGPASSWORD=fddp_dev_local_only psql -X -q -v ON_ERROR_STOP=1 -h localhost -U fddp_dev "$@"; }
# Task 41: the demo's seeder and Task 42: the load test are the Go modules outside those directories.
go_modules() { (cd "$R" && find apps workers packages sdks tools/local-dev-stack/demo tools/load-test -maxdepth 2 -name go.mod 2>/dev/null | xargs -n1 dirname | sort); }
module_env() {  # per-module overrides, as in 06_regression
  case "$1" in
    packages/auth-middleware)
      export TEST_REDIS_ADDR=localhost:6479 REDIS_ADDR=localhost:6479 REDIS_PASSWORD=
      export TEST_POSTGRES_OWNER_DSN="postgres://fddp_dev:fddp_dev_local_only@localhost:5432/fddp_go_test?sslmode=disable"
      export TEST_POSTGRES_APP_DSN="postgres://fddp_app:fddp_app_local_only@localhost:5432/fddp_go_test?sslmode=disable" ;;
    apps/query-service) export TIMESCALE_USER=fddp_metrics_reader TIMESCALE_PASSWORD=fddp_metrics_reader_local_only
      export POSTGRES_SERVICE_USER=fddp_query POSTGRES_SERVICE_PASSWORD=fddp_query_local_only
      # Task 39C (0041, timeseries/0010): the export worker's own two logins.
      export TEST_EXPORT_POSTGRES_USER=fddp_drift_exporter TEST_EXPORT_POSTGRES_PASSWORD=fddp_drift_exporter_local_only \
        TEST_EXPORT_TIMESCALE_USER=fddp_metrics_exporter TEST_EXPORT_TIMESCALE_PASSWORD=fddp_metrics_exporter_local_only ;;
    # Task 22 (migration 0024): the code under test logs in as the service's own
    # login. Suites that seed fixtures through the app pool keep POSTGRES_USER=fddp_app
    # (legacy login, unchanged) and get the service login as POSTGRES_SERVICE_*;
    # suites that seed as the owner simply run as the service login.
    apps/model-registry-service) export POSTGRES_SERVICE_USER=fddp_registry POSTGRES_SERVICE_PASSWORD=fddp_registry_local_only ;;
    # Task 38 (0038): plus the batch worker's own login.
    apps/ingestion-service) export POSTGRES_SERVICE_USER=fddp_ingestion POSTGRES_SERVICE_PASSWORD=fddp_ingestion_local_only \
      TEST_BATCH_POSTGRES_USER=fddp_batch_upload TEST_BATCH_POSTGRES_PASSWORD=fddp_batch_upload_local_only ;;
    apps/baseline-service) export POSTGRES_SERVICE_USER=fddp_baseline POSTGRES_SERVICE_PASSWORD=fddp_baseline_local_only ;;
    apps/alert-rule-service) export POSTGRES_SERVICE_USER=fddp_alert_rules POSTGRES_SERVICE_PASSWORD=fddp_alert_rules_local_only ;;
    # Task 34 (0034): the RBAC service's own login.
    apps/rbac-service) export POSTGRES_SERVICE_USER=fddp_rbac POSTGRES_SERVICE_PASSWORD=fddp_rbac_local_only ;;
    # Task 37 (0037): the usage API's and the meter's own logins.
    apps/billing-service) export POSTGRES_SERVICE_USER=fddp_usage POSTGRES_SERVICE_PASSWORD=fddp_usage_local_only \
      TEST_METER_POSTGRES_USER=fddp_usage_meter TEST_METER_POSTGRES_PASSWORD=fddp_usage_meter_local_only ;;
    workers/stream-worker) export POSTGRES_SERVICE_USER=fddp_stream POSTGRES_SERVICE_PASSWORD=fddp_stream_local_only TIMESCALE_OWNER_PASSWORD=fddp_dev_local_only ;;
    # Task 25 (0026): the router runs as its own login; the end-to-end test's dispatch worker as fddp_dispatch.
    apps/notification-service) export POSTGRES_USER=fddp_notification POSTGRES_PASSWORD=fddp_notification_local_only \
      NOTIFICATION_ROUTER_POSTGRES_USER=fddp_notification_router NOTIFICATION_ROUTER_POSTGRES_PASSWORD=fddp_notification_router_local_only \
      TEST_DISPATCH_POSTGRES_USER=fddp_dispatch TEST_DISPATCH_POSTGRES_PASSWORD=fddp_dispatch_local_only ;;
    workers/alert-engine) export POSTGRES_USER=fddp_alert_engine POSTGRES_PASSWORD=fddp_alert_engine_local_only ;;
    workers/notification-dispatch-worker) export POSTGRES_USER=fddp_dispatch POSTGRES_PASSWORD=fddp_dispatch_local_only ;;
  esac
}

# ---- 1. dev stack (Task 3) ----
stack_up() {
  (cd "$R" && make dev-up) || return 1
  local deadline=$((SECONDS + 300)) c s all
  while :; do
    all=1
    for c in fddp-postgres fddp-timescaledb fddp-kafka fddp-redis fddp-minio; do
      s=$(docker inspect -f '{{.State.Health.Status}}' "$c" 2>/dev/null || echo missing)
      [ "$s" = healthy ] || all=0
    done
    [ $all = 1 ] && break
    [ $SECONDS -ge $deadline ] && { docker ps -a; return 1; }
    sleep 5
  done
  (cd "$R" && make dev-status)
}
step dev-stack-healthy stack_up
# r5: MinIO is built from the pinned official source; the running server must report that release.
minio_version() {
  docker image inspect fddp-local/minio:RELEASE.2024-07-16T23-46-41Z --format 'image {{.Id}}' &&
  docker exec fddp-minio minio --version | tee /dev/stderr | grep -q 'RELEASE.2024-07-16T23-46-41Z' &&
  grep -q '3535197f993dea840dcb96302ba4d883dc619097' "$R/tools/local-dev-stack/minio/Dockerfile"
}
step dev-stack-minio-version minio_version
# A host client must be able to use Kafka through the published port (README "Verifying the services").
step dev-stack-kafka-from-host timeout 60 docker run --rm --network host apache/kafka:3.7.0 \
  /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --list

# Test-harness settings, recorded as deviations (not part of the stack under test):
# max_connections 300 as in 06_regression; a second, password-less Redis on 6479
# for packages/auth-middleware; database fddp_go_test for auth-middleware.
harness_setup() {
  PG -d fddp -c "ALTER SYSTEM SET max_connections = 300" &&
  PGPASSWORD=fddp_dev_local_only psql -X -q -h localhost -p 5433 -U fddp_dev -d fddp_metrics -c "ALTER SYSTEM SET max_connections = 300" &&
  docker restart fddp-postgres fddp-timescaledb &&
  for i in $(seq 1 60); do PG -d fddp -c 'SELECT 1' >/dev/null 2>&1 && PGPASSWORD=fddp_dev_local_only psql -X -q -h localhost -p 5433 -U fddp_dev -d fddp_metrics -c 'SELECT 1' >/dev/null 2>&1 && break; sleep 2; done &&
  PG -d fddp -c "CREATE DATABASE fddp_go_test OWNER fddp_dev" &&
  docker run -d --name fddp-harness-redis -p 6479:6379 redis:7-alpine &&
  for i in $(seq 1 30); do docker exec fddp-harness-redis redis-cli ping 2>/dev/null | grep -q PONG && break; sleep 1; done
}
step harness-setup harness_setup

# ---- 2. databases (Tasks 5, 6, 16) ----
for c in db-migrate-all db-migrate-rerun db-11-tables db-tenant-id-columns db-rls-enabled-11 db-app-role db-rls-isolation db-tenant-status db-tenant-retention          db-0022-stats-columns db-0022-retention-format db-0022-roles ts-migrate; do
  step "$c" bash "$H/db-checks.sh" "$c" "$R"
done
role_passwords() {  # as 06_regression/setup-disposable-db.sh
  (cd "$R" && POSTGRES_USER=fddp_dev POSTGRES_PASSWORD=fddp_dev_local_only POSTGRES_DB=fddp_go_test bash packages/db-schema/migrate.sh | tail -1) &&
  PG -d fddp -c "ALTER ROLE fddp_app PASSWORD 'fddp_app_local_only'" -c "ALTER ROLE fddp_audit_relay PASSWORD 'fddp_audit_relay_local_only'" \
     -c "ALTER ROLE fddp_audit_writer PASSWORD 'fddp_audit_writer_local_only'" -c "ALTER ROLE fddp_alert_relay PASSWORD 'fddp_alert_relay_local_only'"      -c "ALTER ROLE fddp_baseline_stats PASSWORD 'fddp_baseline_stats_local_only'" -c "ALTER ROLE fddp_archive_retention PASSWORD 'fddp_archive_retention_local_only'" &&
  PGPASSWORD=fddp_dev_local_only psql -X -q -h localhost -p 5433 -U fddp_dev -d fddp_metrics \
     -c "ALTER ROLE fddp_metrics_app PASSWORD 'fddp_metrics_app_local_only'" -c "ALTER ROLE fddp_metrics_reader PASSWORD 'fddp_metrics_reader_local_only'" &&
  # Task 22 (migration 0024): the nine service logins (role passwords are cluster-wide).
  # Task 23 (migration 0025): the gateway's auth service login.
  # Task 25 (migration 0026): the notification router's own login.
  # Task 26 (migration 0027 / timeseries 0006): the batch worker's two logins.
  # Task 28 (migration 0029 / timeseries 0008): the backfill pool's two logins.
  # Task 30 (migration 0031): notify-e2e runs the notification relay as its own login.
  # Task 34 (migration 0034): the RBAC service's login. Task 36 (0036): the audit API and export worker. Task 37 (0037): the usage API and meter. Task 38 (0038): the batch-upload worker. Task 39C (0041, timeseries/0010): the export worker. Task 43 (0042): the repair worker. Task 42 (0043): the health check.
  for r in fddp_notification_relay fddp_registry fddp_ingestion fddp_baseline fddp_query fddp_alert_rules fddp_notification fddp_alert_engine fddp_dispatch fddp_stream fddp_gateway fddp_notification_router fddp_batch fddp_backfill fddp_rbac fddp_audit_reader fddp_audit_exporter fddp_usage fddp_usage_meter fddp_batch_upload fddp_drift_exporter fddp_repair fddp_health; do
    PG -d fddp -c "ALTER ROLE $r PASSWORD '${r}_local_only'" || return 1
  done &&
  PGPASSWORD=fddp_dev_local_only psql -X -q -h localhost -p 5433 -U fddp_dev -d fddp_metrics \
     -c "ALTER ROLE fddp_metrics_batch PASSWORD 'fddp_metrics_batch_local_only'" \
     -c "ALTER ROLE fddp_metrics_backfill PASSWORD 'fddp_metrics_backfill_local_only'" \
     -c "ALTER ROLE fddp_metrics_exporter PASSWORD 'fddp_metrics_exporter_local_only'"
}
step harness-roles role_passwords
# Task 22 checks that need the role passwords (and, for ts-0004, the TSDB migrations).
for c in db-0024-roles db-0024-grant-matrix db-0024-login-probes db-0024-fail-closed ts-0004-writer db-0025-gateway-role db-0027-batch-role ts-0006-batch db-0028-performance-spec ts-0007-concept db-0029-backfill ts-0008-reprocess db-0030-concept-queue db-0031-worker-logins db-0032-alert-engine-login db-0033-alerts-api db-0034-users db-0035-api-keys db-0036-audit-log db-0037-usage db-0038-batch-upload db-0039-escalation db-0040-rolling-baselines ts-0009-regression db-0041-drift-exports ts-0010-metrics-export db-0042-model-repair db-0043-health; do
  step "$c" bash "$H/db-checks.sh" "$c" "$R"
done
# Task 25 (migrations 0026, timeseries/0005, ADR-0015): one assertion key per run, loaded into both
# databases (and fddp_go_test) as the operator would, given to the gateway (gateway-lib.sh) and to the
# Go suites (TEST_ASSERTION_KEY: test code mints assertions with it). Its value is a sanitizer value
# and never printed.
ASSERTION_KEY_FILE="$W/.assertion-key"
rm -f "$ASSERTION_KEY_FILE"
python3 -I "$H/assertions.py" newkey "$ASSERTION_KEY_FILE"
export TEST_ASSERTION_KEY="$(cat "$ASSERTION_KEY_FILE")"
step harness-assertion-key python3 -I "$H/assertions.py" load "$ASSERTION_KEY_FILE"
go_env  # from here on: the Go suites' environment (06_regression/env.sh, dev-stack ports)

# ---- 3. Python venv (drift engine, validators) ----
venv_setup() {
  rm -rf "$W/de-copy" "$W/bsw-copy" "$W/bw-copy" && cp -a "$R/packages/drift-engine" "$W/de-copy" &&
  cp -a "$R/workers/baseline-stats-worker" "$W/bsw-copy" && cp -a "$R/workers/batch-worker" "$W/bw-copy" &&
  python3 -m venv "$W/venv" && "$W/venv/bin/pip" install -q "$W/de-copy[test]" openapi-spec-validator pyyaml ruff &&
  "$W/venv/bin/pip" install -q "$W/bsw-copy[test]" &&  # r8; drift engine already installed above
  "$W/venv/bin/pip" install -q "$W/bw-copy[test,repair]"  # Task 26: the batch worker (temporalio from PyPI); Task 43: its training tools
}
step harness-venv venv_setup
export STREAM_WORKER_TEST_PYTHON="$W/venv/bin/python" PATH="$W/venv/bin:$PATH"

# ---- 3b. Task 25: tenant assertions on both real databases (T2 per login, every refusal, the reader) ----
step db-assertions python3 -I "$H/assertions.py" check "$R" "$ASSERTION_KEY_FILE"

# ---- 4. Go suites (every module; Tasks 8-20) ----
go_all() {
  local m n rc=0 v b t
  for m in $(go_modules); do
    n=$(echo "$m" | tr / _)
    ( cd "$R/$m" && module_env "$m"
      go vet ./... > "$O/logs/go-vet-$n.log" 2>&1; v=$?
      go build -o /dev/null ./... > "$O/logs/go-build-$n.log" 2>&1; b=$?
      go test -count=1 -p 1 -json ./... > "$O/go/$m.json" 2> "$O/logs/go-test-$n.stderr"; t=$?
      echo "$m vet=$v build=$b test=$t PASS=$(grep -c '"Action":"pass","Package"[^}]*"Test"' "$O/go/$m.json") FAIL=$(grep -c '"Action":"fail","Package"[^}]*"Test"' "$O/go/$m.json") SKIP=$(grep -c '"Action":"skip","Package"[^}]*"Test"' "$O/go/$m.json")"
      [ $v = 0 ] && [ $b = 0 ] && [ $t = 0 ] ) || rc=1
  done
  return $rc
}
mkdir -p "$O/go/apps" "$O/go/workers" "$O/go/packages" "$O/go/sdks" "$O/go/tools/local-dev-stack/demo"
step go-all-modules go_all

go_hygiene() {
  local rc=0 m f
  f=$(cd "$R" && gofmt -l $(find . -name '*.go' -not -path '*/gen/*' -not -path '*/node_modules/*'))
  [ -z "$f" ] && echo "gofmt: clean" || { echo "gofmt: needs formatting:"; echo "$f"; rc=1; }
  for m in $(go_modules); do
    ( cd "$R/$m" && go build -mod=readonly -o /dev/null ./... ) && echo "build -mod=readonly OK $m" || { echo "build FAIL $m"; rc=1; }
    ( cd "$R/$m" && module_env "$m" && go test -race -count=1 -p 1 ./... > "$O/logs/race-$(echo "$m" | tr / _).log" 2>&1 ) \
      && echo "race OK $m" || { echo "race FAIL $m"; rc=1; }
  done
  return $rc
}
step go-hygiene go_hygiene

# ---- 5. other CI workflows (Task 2) ----
step yaml-lint "$W/venv/bin/python" -I -c "
import sys,glob,yaml
R=sys.argv[1]
fs=sorted(set(f for f in glob.glob(R+'/**/*.y*ml',recursive=True)+glob.glob(R+'/.github/workflows/*.yml') if 'node_modules' not in f))
for f in fs: list(yaml.safe_load_all(open(f,encoding='utf-8')))
print('YAML parse OK:', len(fs), 'files')" "$R"
schema_contracts() {
  (cd "$R" && openapi-spec-validator packages/schema-contracts/openapi/openapi.yaml) &&
  (cd "$R" && for f in packages/schema-contracts/events/v1/*.proto; do protoc --proto_path=packages/schema-contracts -o /dev/null "$f" || exit 1; done && echo "protos OK")
}
step schema-contracts schema_contracts
step docs-lint bash -c "cd '$R' && npx --yes markdownlint-cli2@0.13.0 '**/*.md' '#node_modules'"
step docs-links "$W/venv/bin/python" -I "$H/check_links.py" "$R"
python_projects() {
  (cd "$R/packages/drift-engine" && ruff check --no-cache . && "$W/venv/bin/python" -m pytest -q -p no:cacheprovider --junitxml="$O/py/junit.xml") || return 1
  # r8: the baseline statistics worker; its DB tests use TEST_POSTGRES_OWNER_DSN (go_env).
  (cd "$R/workers/baseline-stats-worker" && ruff check --no-cache . && "$W/venv/bin/python" -m pytest -q -p no:cacheprovider --junitxml="$O/py/stats-junit.xml") || return 1
  # Task 26: the batch worker (its workflows run against Temporal in batch-e2e).
  (cd "$R/workers/batch-worker" && ruff check --no-cache . && "$W/venv/bin/python" -m pytest -q -p no:cacheprovider --junitxml="$O/py/batch-junit.xml") || return 1
  # Task 46: the Python library; it has no dependency, so its tests run from its source.
  (cd "$R/sdks/python-sdk" && ruff check --no-cache . && "$W/venv/bin/python" -m pytest -q -p no:cacheprovider --junitxml="$O/py/sdk-junit.xml") || return 1
}
step python-projects python_projects
node_sdk() {  # node-sdk.yml skips while sdks/node-sdk has no package.json
  if [ -f "$R/sdks/node-sdk/package.json" ]; then echo "node-sdk has code: not handled"; return 1; fi
  echo "sdks/node-sdk: no package.json yet (node-sdk.yml skips it the same way)"
}
step node-sdk node_sdk

# ---- 6. generated code and structure (Tasks 1, 4, 18, audit) ----
regen() {
  rm -rf "$W/gen" && mkdir -p "$W/gen" && cp -a "$R" "$W/gen/work" && local G="$W/gen/work" g
  for g in $(cd "$G" && find . -path '*/gen/generate.sh' | sort); do
    (cd "$G/$(dirname "$(dirname "$g")")" && bash gen/generate.sh) || { echo "generate failed: $g"; return 1; }
  done
  diff -rq -x node_modules -x dist "$R" "$G" && echo "regenerated Go bindings byte-identical"
}
step proto-regen-identical regen
stray_gomod() {  # the structure check must still reject an unauthorized go.mod (AC-43)
  rm -rf "$W/stray" && cp -a "$R" "$W/stray" && printf 'module stray\n\ngo 1.22\n' > "$W/stray/tools/go.mod" &&
  if (cd "$W/stray" && bash tools/verify-structure.sh); then echo "stray go.mod NOT detected"; return 1; else echo "stray go.mod detected (expected)"; fi
}
step structure-stray-gomod stray_gomod

# ---- 7. dashboard (Task 17), in a copy ----
dashboard() {
  # A full copy: generate:api reads ../../packages/schema-contracts relative to the app.
  rm -rf "$W/dash" && cp -a "$R" "$W/dash" || return 1
  local D="$W/dash/apps/web-dashboard"
  (cd "$D" && npm ci --no-audit --no-fund) || return 1
  (cd "$D" && npm run generate:api) || return 1
  diff -r "$R/apps/web-dashboard/src/api/generated" "$D/src/api/generated" && echo "generated client identical to committed" || return 1
  (cd "$D" && npm run typecheck) || return 1
  (cd "$D" && npx vitest run --reporter=default --reporter=json --outputFile="$O/ts/vitest.json") || return 1
  (cd "$D" && npm run build) || return 1
  if grep -rl -e "dev-token-input" -e "DEVELOPMENT ONLY" "$D/dist" >/dev/null; then echo "DEVELOPMENT TOKEN UI FOUND in dist"; return 1; fi
  echo "no development token UI in dist"
}
step web-dashboard dashboard

# ---- 7b. r8 end-to-end chain on the real dev stack (Kafka, MinIO, Postgres, TimescaleDB) ----
step e2e-baseline-chain bash "$H/e2e-chain.sh" "$R" "$W/e2e" "$W/venv/bin/python" "$O/logs/e2e-baseline-chain-envoy.log"

# ---- 7c. Task 23: the API Gateway (pinned Envoy + auth service + the six services) ----
step gateway-e2e bash "$H/gateway-e2e.sh" "$R" "$W/gateway" "$W/venv/bin/python" "$O/go/apps/api-gateway.json" "$O/logs/gateway-e2e-envoy.log"

# ---- 7d. Task 24: browser login (pinned Keycloak + Envoy + auth service + the dashboard build) ----
step login-e2e bash "$H/login-e2e.sh" "$R" "$W/login" "$W/venv/bin/python" "$O/go/apps/api-gateway.json" "$O/logs/login-e2e-envoy.log" "$W/dash/apps/web-dashboard/dist"

# ---- 7e. Task 26: nightly batch reconciliation (pinned Temporal dev server + the batch worker) ----
step batch-e2e bash "$H/batch-e2e.sh" "$R" "$W/batch" "$W/venv/bin/python"

# ---- 7f. Task 27: ground truth and concept drift (pinned Temporal dev server + both archive modes) ----
step concept-e2e bash "$H/concept-e2e.sh" "$R" "$W/concept" "$W/venv/bin/python"

# ---- 7g. Task 28: backfill and reprocessing (pinned Temporal dev server + the backfill pool) ----
step backfill-e2e bash "$H/backfill-e2e.sh" "$R" "$W/backfill" "$W/venv/bin/python"

# ---- 7h. Task 29: alerting on concept drift (pinned Temporal dev server + batch worker + alert engine) ----
step concept-alert-e2e bash "$H/concept-alert-e2e.sh" "$R" "$W/concept-alert" "$W/venv/bin/python"

# ---- 7i. Task 30: narrowed worker logins (alert engine → router → dispatch worker → TLS webhook; audit relay → sink) ----
step notify-e2e bash "$H/notify-e2e.sh" "$R" "$W/notify" "$W/venv/bin/python"

# ---- 7j. Task 33: the alerts inbox end to end (engine → notification → gateway → acknowledge/resolve) ----
step alerts-e2e bash "$H/alerts-e2e.sh" "$R" "$W/alerts" "$W/venv/bin/python" "$O/logs/alerts-e2e-envoy.log"

# ---- 7k. Task 34: accounts end to end (Keycloak sign-up → gateway → RBAC service → Keycloak attributes) ----
step accounts-e2e bash "$H/accounts-e2e.sh" "$R" "$W/accounts" "$W/venv/bin/python" "$O/go/apps/api-gateway.json" "$O/logs/accounts-e2e-envoy.log"

# ---- 7l. Task 35: workspace settings and API keys end to end (gateway → RBAC service; keys on ingestion) ----
step apikeys-e2e bash "$H/apikeys-e2e.sh" "$R" "$W/apikeys" "$W/venv/bin/python" "$O/go/apps/api-gateway.json" "$O/logs/apikeys-e2e-envoy.log"

# ---- 7m. Task 36: the audit log end to end (gateway → RBAC changes → relay/Kafka/sink → API; export worker → MinIO) ----
step auditlog-e2e bash "$H/auditlog-e2e.sh" "$R" "$W/auditlog" "$W/venv/bin/python" "$O/go/apps/api-gateway.json" "$O/logs/auditlog-e2e-envoy.log"

# ---- 7n. Task 37: usage end to end (gateway → ingestion → Kafka → meter, killed and restarted; archive → storage) ----
step usage-e2e bash "$H/usage-e2e.sh" "$R" "$W/usage" "$W/venv/bin/python" "$O/go/apps/api-gateway.json" "$O/logs/usage-e2e-envoy.log"

# ---- 7o. Task 38: batch upload end to end (gateway → MinIO → worker, killed and restarted → Kafka → archive, usage) ----
step batch-upload-e2e bash "$H/batch-upload-e2e.sh" "$R" "$W/batch-upload" "$W/venv/bin/python" "$O/go/apps/api-gateway.json" "$O/logs/batch-upload-e2e-envoy.log"

# ---- 7p. Task 39A: critical alerts end to end (rules through the gateway → engine, killed and restarted → notifications) ----
step escalation-e2e bash "$H/escalation-e2e.sh" "$R" "$W/escalation" "$W/venv/bin/python" "$O/logs/escalation-e2e-envoy.log"

# ---- 7q. Task 39B: rolling baselines and regression metrics end to end (gateway → archive → nightly batch → stats worker, killed and restarted; labels → metrics → alerts) ----
step rolling-regression-e2e bash "$H/rolling-regression-e2e.sh" "$R" "$W/rolling" "$W/venv/bin/python" "$O/logs/rolling-regression-e2e-envoy.log"

# ---- 7r. Task 39C: drift results export end to end (gateway → job → worker, killed and restarted → MinIO → CSV) ----
step drift-export-e2e bash "$H/drift-export-e2e.sh" "$R" "$W/driftexport" "$W/venv/bin/python" "$O/go/apps/api-gateway.json" "$O/logs/drift-export-e2e-envoy.log"

# ---- 8. dev stack down (Task 3), last ----
stack_down() {
  docker rm -f fddp-harness-redis >/dev/null 2>&1 || true
  (cd "$R" && make dev-down) || return 1
  local v n=0
  for v in postgres-data timescaledb-data kafka-data redis-data minio-data; do
    docker volume inspect "fddp-local-dev_$v" >/dev/null 2>&1 && n=$((n + 1)) || echo "missing volume fddp-local-dev_$v"
  done
  [ "$(docker ps -q --filter name=fddp- | wc -l)" = 0 ] || { echo "containers still running"; return 1; }
  [ $n = 5 ] && echo "stack stopped; 5 data volumes kept"
}
step dev-stack-down-keeps-volumes stack_down

echo "steps:"; cat "$O/steps.tsv"
