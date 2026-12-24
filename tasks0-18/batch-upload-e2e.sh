#!/usr/bin/env bash
# batch-upload-e2e.sh <repo-dir> <work-dir> <venv-python> <go-json-out> [<envoy-log-out>]
# Task 38 (batch upload, ADR-0028): batch upload end to end on the real dev stack.
#   1. builds the auth service, the OIDC stub, ingestion, the archival worker and the billing service;
#   2. starts ingestion (the API), a second ingestion process as the batch worker only (so it can be
#      killed), the archival worker, the billing service, the auth service and the pinned Envoy;
#   3. runs `go test -run TestBatchUploadE2E` in apps/api-gateway, APPENDING its JSON to <go-json-out>:
#      CSV and Parquet (written by pyarrow), exact counts, refusals; when the suite asks, the worker is
#      killed with SIGKILL in the middle of a 200000-row file and started again;
#   4. reads the raw archive: every good row is there, by distinct event id; the uploads are deleted;
#      Task 39E (ADR-0033): then TestModelsPageE2E, the Models page's calls by a signed-in person, with
#      the model registry, the baseline service and the baseline statistics worker;
#   5. stops everything and proves that no log holds a key, a link signature or a data value.
# Every check prints "OK ..." or exits non-zero with the reason. Keys are never printed.
set -euo pipefail
R="$(cd "${1:?repo}" && pwd)"; W="${2:?work dir}"; PY="${3:?venv python}"; OUTJSON="${4:?go json out}"; ENVOY_LOG_OUT="${5:-}"
H="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=gateway-lib.sh
. "$H/gateway-lib.sh"
rm -rf "$W" && mkdir -p "$W/logs" "$W/bin" "$W/signals" && cd "$W"
ENVOY_NAME=fddp-harness-envoy-batch-upload
SECRETS="$W/secrets.txt"
fail() { echo "FAIL: $*"; for f in logs/*.log; do echo "--- $f (tail)"; tail -n 30 "$f" | grep -v -F -f "$SECRETS" 2>/dev/null || true; done; exit 1; }
ok() { echo "OK $*"; }
q() { PGPASSWORD=fddp_dev_local_only psql -X -q -tA -v ON_ERROR_STOP=1 -h localhost -U fddp_dev -d fddp -c "$1"; }
PIDS=()
STOPPED=0
stop_envoy() {
  [ "$STOPPED" = 1 ] && return 0
  STOPPED=1
  docker stop -t 10 "$ENVOY_NAME" >/dev/null 2>&1 || true
  docker logs "$ENVOY_NAME" > logs/envoy.log 2>&1 || true
  if [ -n "$ENVOY_LOG_OUT" ]; then cp logs/envoy.log "$ENVOY_LOG_OUT" || true; fi
  docker rm -f "$ENVOY_NAME" >/dev/null 2>&1 || true
}
stop_services() {
  for p in "${PIDS[@]:-}"; do [ -n "$p" ] && kill "$p" 2>/dev/null || true; done
  [ -f worker.pid ] && kill "$(cat worker.pid)" 2>/dev/null || true
  wait 2>/dev/null || true
  PIDS=()
}
stop_all() { stop_envoy; stop_services; rm -f "$SECRETS"; }
trap stop_all EXIT
wait_for() {  # wait_for <seconds> <description> <command...>
  local deadline=$((SECONDS + $1)) what="$2"; shift 2
  until "$@" >/dev/null 2>&1; do [ $SECONDS -ge $deadline ] && fail "timed out waiting for: $what"; sleep 1; done
  ok "$what"
}
umask 077
: > "$SECRETS"
[ -n "${TEST_ASSERTION_KEY:-}" ] && printf '%s\n' "${TEST_ASSERTION_KEY#*:}" >> "$SECRETS"
BLOCK=100
"$PY" -I - signals/good.parquet <<'EOF_PY' || fail "write the Parquet file"
import sys
import pyarrow as pa, pyarrow.parquet as pq
n = 1200
x = [None if i % 100 == 99 else i / 2 for i in range(n)]  # 12 rows without the required value
pq.write_table(pa.table({"features.x": pa.array(x, pa.float64()), "prediction.score": pa.array([i % 7 for i in range(n)], pa.int32()),
                         "prediction.label": pa.array(["a", "b"] * (n // 2)).dictionary_encode()}), sys.argv[1], row_group_size=500)
EOF_PY
# archive.py <tenant>: "<events> <distinct event ids>" in the raw archive
cat > archive.py <<'EOF_PY'
import sys
import pyarrow.compute as pc, pyarrow.dataset as ds
from pyarrow import fs
S3 = fs.S3FileSystem(access_key="fddp_dev", secret_key="fddp_dev_local_only", region="us-east-1", scheme="http", endpoint_override="localhost:9000")
files = [i.path for i in S3.get_file_info(fs.FileSelector(f"fddp-raw-predictions/tenant_id={sys.argv[1]}", recursive=True, allow_not_found=True)) if i.path.endswith(".parquet")]
ids = ds.dataset(files, filesystem=S3, format="parquet", partitioning=None).to_table(columns=["event_id"])["event_id"] if files else []
print(len(ids), pc.count_distinct(ids).as_py() if files else 0)
EOF_PY
# uploads.py <tenant>...: how many uploaded files are left
cat > uploads.py <<'EOF_PY'
import sys
from pyarrow import fs
S3 = fs.S3FileSystem(access_key="fddp_dev", secret_key="fddp_dev_local_only", region="us-east-1", scheme="http", endpoint_override="localhost:9000")
print(sum(i.type == fs.FileType.File for t in sys.argv[1:]
          for i in S3.get_file_info(fs.FileSelector(f"fddp-batch-uploads/uploads/{t}", recursive=True, allow_not_found=True))))
EOF_PY

# ---- 1. build ----
gw_build "$R" "$W/bin" || fail "build the auth service and the harness tools"
for m in apps/ingestion-service apps/billing-service workers/archival-worker apps/model-registry-service apps/baseline-service; do
  (cd "$R/$m" && go build -o "$W/bin/$(basename "$m")" .) || fail "go build $m"
done
ok "built the auth service, the OIDC stub, ingestion, the archival worker, the billing service, the model registry and the baseline service"

# ---- 2. issuer, services, auth service, Envoy ----
q "UPDATE batch_upload_jobs SET status = 'failed', error_code = 'test_cleanup', finished_at = now() WHERE status IN ('pending', 'running')" >/dev/null
ISS=http://127.0.0.1:18913
"$W/bin/oidcstub" 127.0.0.1:18913 > logs/oidcstub.log 2>&1 & PIDS+=($!)
wait_for 20 "OIDC stub serving discovery" curl -sf "$ISS/.well-known/openid-configuration"
S3ENV=(S3_ENDPOINT=http://localhost:9000 S3_ACCESS_KEY_ID=fddp_dev S3_SECRET_ACCESS_KEY=fddp_dev_local_only)
env "${S3ENV[@]}" POSTGRES_HOST=localhost POSTGRES_PORT=5432 POSTGRES_DB=fddp REDIS_ADDR=localhost:6379 REDIS_PASSWORD=fddp_dev_local_only \
    PORT=18692 POSTGRES_USER=fddp_ingestion POSTGRES_PASSWORD=fddp_ingestion_local_only BATCH_UPLOAD_ENABLED=true BATCH_UPLOAD_LINK_TTL=1m \
    OIDC_ISSUER_URL="$ISS" OIDC_CLIENT_ID=fddp-batch-e2e \
    "$W/bin/ingestion-service" > logs/ingestion-service.log 2>&1 & PIDS+=($!)
# the ingestion service creates the topic, so it starts first
wait_for 60 "ingestion service listening" bash -c "[ \"\$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:18692/v1/none)\" != 000 ]"
# In an array: bash's "Killed" notice prints the command as written, so no password may stand in it (R-77).
WORKER=(POSTGRES_HOST=localhost POSTGRES_PORT=5432 POSTGRES_DB=fddp BATCH_UPLOAD_POSTGRES_PASSWORD=fddp_batch_upload_local_only)
start_worker() {  # start_worker <log>: the batch worker alone, as its own login
  env "${S3ENV[@]}" "${WORKER[@]}" INGEST_API_ENABLED=false BATCH_UPLOAD_WORKER_ENABLED=true \
      BATCH_UPLOAD_LEASE=10s BATCH_UPLOAD_BLOCK_ROWS=$BLOCK BATCH_UPLOAD_POLL_INTERVAL=500ms \
      "$W/bin/ingestion-service" > "$1" 2>&1 &
  echo $! > worker.pid
}
start_worker logs/worker-1.log
env ARCHIVE_S3_ENDPOINT=http://localhost:9000 ARCHIVE_S3_ACCESS_KEY_ID=fddp_dev ARCHIVE_S3_SECRET_ACCESS_KEY=fddp_dev_local_only \
    ARCHIVE_BUCKET=fddp-raw-predictions ARCHIVE_FLUSH_INTERVAL=2s ARCHIVE_RETENTION_ENABLED=false \
    "$W/bin/archival-worker" > logs/archival-worker.log 2>&1 & PIDS+=($!)
env POSTGRES_HOST=localhost POSTGRES_PORT=5432 POSTGRES_DB=fddp USAGE_METER_POSTGRES_PASSWORD=fddp_usage_meter_local_only \
    USAGE_METER_ENABLED=true USAGE_STORAGE_ENABLED=false USAGE_API_ENABLED=true KAFKA_BOOTSTRAP_SERVERS=localhost:9092 \
    USAGE_API_POSTGRES_PASSWORD=fddp_usage_local_only PORT=18693 OIDC_ISSUER_URL="$ISS" OIDC_CLIENT_ID=fddp-batch-e2e \
    "$W/bin/billing-service" > logs/billing-service.log 2>&1 & PIDS+=($!)
wait_for 60 "billing service listening" bash -c "[ \"\$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:18693/v1/none)\" != 000 ]"
# Task 39E: what the Models page needs besides, each as its own login.
PAGE=(POSTGRES_HOST=localhost POSTGRES_PORT=5432 POSTGRES_DB=fddp REDIS_ADDR=localhost:6379 REDIS_PASSWORD=fddp_dev_local_only OIDC_ISSUER_URL="$ISS" OIDC_CLIENT_ID=fddp-batch-e2e)
env "${PAGE[@]}" PORT=18694 POSTGRES_USER=fddp_registry POSTGRES_PASSWORD=fddp_registry_local_only \
    "$W/bin/model-registry-service" > logs/model-registry-service.log 2>&1 & PIDS+=($!)
env "${PAGE[@]}" PORT=18695 POSTGRES_USER=fddp_baseline POSTGRES_PASSWORD=fddp_baseline_local_only \
    "$W/bin/baseline-service" > logs/baseline-service.log 2>&1 & PIDS+=($!)
env ARCHIVE_S3_ENDPOINT=http://localhost:9000 ARCHIVE_S3_ACCESS_KEY_ID=fddp_dev ARCHIVE_S3_SECRET_ACCESS_KEY=fddp_dev_local_only ARCHIVE_BUCKET=fddp-raw-predictions \
    POSTGRES_USER=fddp_baseline_stats POSTGRES_PASSWORD=fddp_baseline_stats_local_only POSTGRES_SSLMODE=disable STATS_POLL_INTERVAL=1s \
    "$PY" -m baseline_stats_worker > logs/stats-worker.log 2>&1 & PIDS+=($!)
for p in 18694 18695; do
  wait_for 60 "service listening on $p" bash -c "[ \"\$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:$p/v1/none)\" != 000 ]"
done
# shellcheck disable=SC2046
env $(gw_auth_env 18691 "$ISS" fddp-batch-e2e) RATE_LIMIT_TENANT_RPS=500 RATE_LIMIT_TENANT_BURST=1000 RATE_LIMIT_KEY_RPS=200 RATE_LIMIT_KEY_BURST=400 \
    "$W/bin/api-gateway" > logs/auth-service.log 2>&1 & PIDS+=($!)
wait_for 30 "auth service healthy" curl -sf http://127.0.0.1:18691/healthz
gw_render_envoy "$R" "$PY" "$W/envoy-batch.json" 18610 18691 ingestion-service=18692 billing-service=18693 model-registry-service=18694 baseline-service=18695 || fail "render envoy config"
gw_start_envoy "$ENVOY_NAME" "$W/envoy-batch.json" || fail "envoy --mode validate / start"
ok "envoy config validated by envoy --mode validate ($ENVOY_IMAGE)"
wait_for 60 "gateway answering (401 without a credential)" bash -c "[ \"\$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:18610/v1/usage)\" = 401 ]"

# ---- 3. the suite; the worker's crash and restart when it asks ----
crash_worker() {
  local deadline=$((SECONDS + 400))
  until [ -f signals/crash ]; do [ $SECONDS -lt $deadline ] || return 1; sleep 0.1; done
  kill -9 "$(cat worker.pid)"
  touch signals/down
  until [ -f signals/restart ]; do [ $SECONDS -lt $deadline ] || return 1; sleep 0.2; done
  start_worker logs/worker-2.log
}
crash_worker & PIDS+=($!)
set +e
(cd "$R/apps/api-gateway" && env BATCH_E2E_URL=http://127.0.0.1:18610 BATCH_E2E_MINT_URL="$ISS/mint" BATCH_E2E_AUD=fddp-batch-e2e BATCH_E2E_BLOCK=$BLOCK \
   BATCH_E2E_SECRETS_OUT="$SECRETS" BATCH_E2E_DIR="$W/signals" BATCH_E2E_PAGE_ORIGIN=http://127.0.0.1:18610 \
   go test -count=1 -p 1 -json -run 'TestBatchUploadE2E|TestModelsPageE2E' ./... > "$W/batch.json")
rc=$?
set -e
cat "$W/batch.json" >> "$OUTJSON"
echo "batch-upload suite: PASS=$(grep -c '"Action":"pass","Package"[^}]*"Test"' "$W/batch.json") FAIL=$(grep -c '"Action":"fail","Package"[^}]*"Test"' "$W/batch.json") SKIP=$(grep -c '"Action":"skip","Package"[^}]*"Test"' "$W/batch.json")"
grep -hE '"Output":"    (batch_upload|models_page)_e2e_test.go' "$W/batch.json" | sed 's/.*"Output":"//; s/\\n"}$//' | grep -v -F -f "$SECRETS" | head -30 || true
[ "$(grep -c '"Action":"pass","Package"[^}]*"Test":"TestBatchUploadE2E_FilesCrashAndIsolation"' "$W/batch.json")" = 1 ] || rc=1
[ "$(grep -c '"Action":"pass","Package"[^}]*"Test":"TestModelsPageE2E_NormalDataFromAPerson"' "$W/batch.json")" = 1 ] || rc=1
[ $rc = 0 ] || fail "batch-upload end-to-end suite"
ok "batch-upload end-to-end suite passed (the worker was killed in the middle of a file)"

# ---- 4. every good row is archived; the uploaded files are gone ----
read -r A B C < signals/tenants
archived() { local n d; read -r n d < <("$PY" -I "$W/archive.py" "$1") && [ "$d" = "$2" ] && [ "$n" -ge "$2" ]; }
wait_for 90 "the archive holds A's 970 good rows" archived "$A" 970
wait_for 90 "the archive holds B's 1188 good rows" archived "$B" 1188
wait_for 120 "the archive holds C's 200000 rows, each event id once or, for one block, twice" archived "$C" 200000
[ "$("$PY" -I uploads.py "$A" "$B" "$C")" = 0 ] || fail "uploaded files were left behind"
ok "no uploaded file is left"

# ---- 5. no key, link or value in any log ----
stop_services
stop_envoy
n=$(wc -l < "$SECRETS")
[ "$n" -ge 9 ] || fail "the suite recorded only $n secrets"
logs=(logs/auth-service.log logs/ingestion-service.log logs/worker-1.log logs/worker-2.log logs/archival-worker.log logs/billing-service.log logs/model-registry-service.log logs/baseline-service.log logs/stats-worker.log logs/envoy.log logs/oidcstub.log)
for f in logs/auth-service.log logs/ingestion-service.log logs/worker-1.log logs/worker-2.log logs/billing-service.log logs/envoy.log; do [ -s "$f" ] || fail "missing log $f"; done
hits=$( (grep -c -F -f "$SECRETS" "${logs[@]}" || true) | awk -F: '{s+=$2} END {print s+0}')
[ "$hits" = 0 ] || fail "$hits log line(s) contain a key, a link signature or a data value from this run"
ok "no key, link signature or data value ($n checked) in the logs of the services, Envoy and the OIDC stub"
echo "batch upload e2e: all checks passed"
