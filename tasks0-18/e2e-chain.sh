#!/usr/bin/env bash
# e2e-chain.sh <repo-dir> <work-dir> <venv-python> [<envoy-log-out>]
# r8 end-to-end proof on the real dev stack (Kafka, MinIO, Postgres, TimescaleDB, Redis):
#   1. POST predictions to the real ingestion-service (API key, `ingest` scope), through the
#      API Gateway (Task 23: pinned Envoy + the auth service, gateway-lib.sh)
#   2. the real archival-worker writes them to MinIO as Parquet
#   3. a static baseline pointing at tenant A's archive prefix is created
#      (the INSERT baseline-service performs, as its own login fddp_baseline under RLS)
#   4. baseline-stats-worker --once marks it ready (and a tenant-B baseline
#      pointing at tenant A's data failed, without reading it)
#   5. the real stream-worker writes drift_metrics rows for the model version
#   6. tenant A gets a 7-day retention policy; the archival-worker's purge
#      deletes A's old date folder, keeps A's recent data and unknown keys, and
#      never touches tenant B's old folder.
# Every check prints "OK ..." or exits non-zero with the reason. Passwords are the
# repository's *_local_only placeholders for throw-away containers.
set -euo pipefail
R="$(cd "${1:?repo}" && pwd)"; W="${2:?work dir}"; PY="${3:?venv python}"; ENVOY_LOG_OUT="${4:-}"
H="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=gateway-lib.sh
. "$H/gateway-lib.sh"
ENVOY_NAME=fddp-harness-envoy-chain
rm -rf "$W" && mkdir -p "$W/logs" && cd "$W"

q()  { PGPASSWORD=fddp_dev_local_only psql -X -q -v ON_ERROR_STOP=1 -tA -h localhost -p 5432 -U fddp_dev -d fddp -c "$1"; }
tq() { PGPASSWORD=fddp_dev_local_only psql -X -q -v ON_ERROR_STOP=1 -tA -h localhost -p 5433 -U fddp_dev -d fddp_metrics -c "$1"; }
fail() { echo "FAIL: $*"; for f in logs/*.log; do echo "--- $f (tail)"; tail -n 30 "$f"; done; exit 1; }
ok() { echo "OK $*"; }
PIDS=()
stop_all() {
  # Stop Envoy first: it buffers the access log (64 KiB or 10 s) and flushes the rest on a
  # clean shutdown; reading a running Envoy lost the end of run #22's gateway log (r23).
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

S3ENV=(ARCHIVE_S3_ENDPOINT=http://localhost:9000 ARCHIVE_S3_ACCESS_KEY_ID=fddp_dev ARCHIVE_S3_SECRET_ACCESS_KEY=fddp_dev_local_only ARCHIVE_BUCKET=fddp-raw-predictions)

# ---- helpers in Python (pyarrow S3 for MinIO; urllib for HTTP) ----
cat > s3.py <<'EOF'
import sys
import pyarrow.parquet as pq
from pyarrow import fs
s3 = fs.S3FileSystem(access_key="fddp_dev", secret_key="fddp_dev_local_only", region="us-east-1",
                     scheme="http", endpoint_override="localhost:9000")
B = "fddp-raw-predictions"
cmd, arg = sys.argv[1], sys.argv[2]
if cmd == "keys":      # keys under a prefix, one per line
    sel = fs.FileSelector(f"{B}/{arg.rstrip('/')}", recursive=True, allow_not_found=True)
    for i in s3.get_file_info(sel):
        if i.type == fs.FileType.File:
            print(i.path[len(B) + 1:])
elif cmd == "rows":    # number of archived rows under a prefix
    sel = fs.FileSelector(f"{B}/{arg.rstrip('/')}", recursive=True, allow_not_found=True)
    print(sum(pq.read_metadata(i.path, filesystem=s3).num_rows
              for i in s3.get_file_info(sel) if i.type == fs.FileType.File and i.path.endswith(".parquet")))
elif cmd == "put":     # put <key> <source file>
    with open(sys.argv[3], "rb") as src, s3.open_output_stream(f"{B}/{arg}") as dst:
        dst.write(src.read())
EOF
cat > post.py <<'EOF'
import json, random, sys, urllib.request, urllib.error
url, key, model, version, n, seed, shift = sys.argv[1:8]
rnd = random.Random(int(seed))
for i in range(int(n)):
    ev = {"features": {"x": rnd.gauss(float(shift), 1.0), "c": rnd.choice(["a", "b", "c"]),
                       "flag": rnd.random() < 0.3, "emb": [rnd.random(), rnd.random()]},
          "prediction": {"score": rnd.random()}}
    body = json.dumps({"model_id": model, "model_version_id": version, "events": [ev]}).encode()
    req = urllib.request.Request(url, data=body, method="POST",
                                 headers={"Content-Type": "application/json", "X-Api-Key": key})
    try:
        with urllib.request.urlopen(req, timeout=15) as r:
            code = r.status
    except urllib.error.HTTPError as e:
        code = e.code
    if code != 202:
        sys.exit(f"event {i}: HTTP {code}")
print(f"posted {n}")
EOF
s3() { "$PY" -I "$W/s3.py" "$@"; }

# ---- 0. build the real binaries ----
for m in apps/ingestion-service workers/archival-worker workers/stream-worker; do
  (cd "$R/$m" && go build -o "$W/$(basename "$m")" .) || fail "go build $m"
done
ok "built ingestion-service, archival-worker, stream-worker"

# ---- 1. tenants, model versions, API key ----
A=$(q "SELECT gen_random_uuid()"); B=$(q "SELECT gen_random_uuid()")
MA=$(q "SELECT gen_random_uuid()"); VA=$(q "SELECT gen_random_uuid()")
MB=$(q "SELECT gen_random_uuid()"); VB=$(q "SELECT gen_random_uuid()")
KEY="e2e-$(head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n')"
( umask 077; printf '%s' "$KEY" > "$W/.api-key" )  # r12: for sanitize-results.py (R-77); work dir is never uploaded
HASH=$(printf '%s' "$KEY" | sha256sum | cut -d' ' -f1)
SCHEMA='{"x":"number","c":"string","flag":"boolean","emb":"number-array"}'
q "INSERT INTO tenants (id,name,tier,region) VALUES ('$A','e2e-a','free','eu'),('$B','e2e-b','free','eu');
   INSERT INTO models (id,tenant_id,name) VALUES ('$MA','$A','e2e'),('$MB','$B','e2e');
   INSERT INTO model_versions (id,model_id,tenant_id,version_label,feature_schema,status)
     VALUES ('$VA','$MA','$A','v1','$SCHEMA','active'),('$VB','$MB','$B','v1','$SCHEMA','active');
   INSERT INTO api_keys (tenant_id,hashed_key,scopes) VALUES ('$A','$HASH','{ingest}')" >/dev/null
ok "tenants A=$A B=$B"

# ---- 2. ingest (real ingestion-service) ----
# Task 22 (migration 0024): every service runs as its own login.
env POSTGRES_USER=fddp_ingestion POSTGRES_PASSWORD=fddp_ingestion_local_only REDIS_PASSWORD=fddp_dev_local_only PORT=18080 \
  "$W/ingestion-service" > logs/ingestion.log 2>&1 & PIDS+=($!)
DIRECT=http://localhost:18080/v1/predictions
wait_for 60 "ingestion-service listening" bash -c "curl -s -o /dev/null -w '%{http_code}' -X POST $DIRECT | grep -qv '^000$'"
# Task 23: the public call goes through the gateway (Envoy :18100 -> auth service -> ingestion).
gw_build "$R" "$W/gw" || fail "build auth service / oidc stub"
"$W/gw/oidcstub" 127.0.0.1:18990 > logs/oidcstub.log 2>&1 & PIDS+=($!)
wait_for 20 "OIDC stub serving discovery" curl -sf http://127.0.0.1:18990/.well-known/openid-configuration
# shellcheck disable=SC2046
env $(gw_auth_env 18190 http://127.0.0.1:18990 fddp-chain) RATE_LIMIT_TENANT_RPS=1000 RATE_LIMIT_TENANT_BURST=2000 \
    RATE_LIMIT_KEY_RPS=1000 RATE_LIMIT_KEY_BURST=2000 "$W/gw/api-gateway" > logs/auth-service.log 2>&1 & PIDS+=($!)
wait_for 30 "gateway auth service healthy" curl -sf http://127.0.0.1:18190/healthz
gw_render_envoy "$R" "$PY" "$W/envoy-chain.json" 18100 18190 ingestion-service=18080 || fail "render envoy config"
gw_start_envoy "$ENVOY_NAME" "$W/envoy-chain.json" || fail "envoy --mode validate / start"
URL=http://127.0.0.1:18100/v1/predictions
wait_for 60 "gateway answering (401 without a credential)" bash -c "[ \"\$(curl -s -o /dev/null -w '%{http_code}' -X POST $URL)\" = 401 ]"
"$PY" -I post.py "$URL" "$KEY" "$MA" "$VA" 200 1 0.0 || fail "posting baseline events"
ok "200 baseline events accepted through the gateway (202)"

# ---- 3. archive (real archival-worker → MinIO) ----
env "${S3ENV[@]}" ARCHIVE_FLUSH_INTERVAL=2s ARCHIVE_RETENTION_ENABLED=false \
  "$W/archival-worker" > logs/archival-1.log 2>&1 & ARCH=$!; PIDS+=($ARCH)
wait_for 120 "200 rows of tenant A archived in MinIO" bash -c "[ \"\$($PY -I $W/s3.py rows tenant_id=$A/)\" -ge 200 ]"
kill "$ARCH"; wait "$ARCH" 2>/dev/null || true
TODAY=$(date -u +%F)
s3 keys "tenant_id=$A/" | grep -q "^tenant_id=$A/date=$TODAY/predictions.raw-p" || fail "archive layout"
ok "archive layout tenant_id=<A>/date=$TODAY/"

# ---- 4. baselines + stats worker ----
# Task 25 (0026): fddp_baseline is cut over, so the transaction first presents a tenant assertion
# (minted with the run's key, as the gateway would sign it).
appq() { local tok; tok=$("$PY" -I "$H/assertions.py" mint "$1" fddp_baseline) || return 1
         PGPASSWORD=fddp_baseline_local_only psql -X -q -v ON_ERROR_STOP=1 -tA -h localhost -U fddp_baseline -d fddp \
           -c "BEGIN" -c "SELECT fddp_auth.begin_tenant('$tok')" -c "SELECT set_config('app.tenant_id','$1',true)" -c "$2" -c "COMMIT" | sed -n 3p; }
BA=$(appq "$A" "INSERT INTO baselines (model_version_id,tenant_id,type,reference_pointer,computed_stats) VALUES ('$VA','$A','static','s3://fddp-raw-predictions/tenant_id=$A/',NULL) RETURNING id")
BX=$(appq "$B" "INSERT INTO baselines (model_version_id,tenant_id,type,reference_pointer,computed_stats) VALUES ('$VB','$B','static','s3://fddp-raw-predictions/tenant_id=$A/',NULL) RETURNING id")
[ "$(q "SELECT stats_status FROM baselines WHERE id='$BA'")" = pending ] || fail "new baseline not pending"
ok "baselines created pending (A=$BA, B→A's data=$BX)"
# One --once pass handles at most STATS_BATCH_SIZE (20) pending baselines, oldest first, and earlier
# steps' tests leave pending baselines in this database: run passes until A and B are processed (r49).
: > logs/stats.log
for pass in $(seq 1 10); do
  env "${S3ENV[@]}" POSTGRES_USER=fddp_baseline_stats POSTGRES_PASSWORD=fddp_baseline_stats_local_only POSTGRES_SSLMODE=disable \
    "$PY" -m baseline_stats_worker --once >> logs/stats.log 2>&1 || fail "baseline_stats_worker --once exit $? (pass $pass)"
  [ "$(q "SELECT count(*) FROM baselines WHERE id IN ('$BA','$BX') AND stats_status = 'pending'")" = 0 ] && break
done
echo "stats worker passes: $pass"
[ "$(q "SELECT stats_status FROM baselines WHERE id='$BA'")" = ready ] || fail "baseline A not ready"
[ "$(q "SELECT string_agg(k, ',' ORDER BY k) FROM baselines, jsonb_object_keys(computed_stats->'features') k WHERE id='$BA'")" = "c,flag,x" ] || fail "computed_stats features"
[ "$(q "SELECT computed_stats->>'format_version' FROM baselines WHERE id='$BA'")" = 1 ] || fail "format_version"
[ "$(q "SELECT stats_skipped->>'emb' FROM baselines WHERE id='$BA'")" = "unsupported type: number-array" ] || fail "stats_skipped"
[ "$(q "SELECT jsonb_array_length(computed_stats->'features'->'x'->'counts') FROM baselines WHERE id='$BA'")" = 12 ] || fail "x: 10 decile bins + 2 outer bins"
[ "$(q "SELECT (SELECT sum(v::int) FROM jsonb_array_elements_text(computed_stats->'features'->'x'->'counts') v) FROM baselines WHERE id='$BA'")" = 200 ] || fail "x counts total"
ok "baseline A ready: features c,flag,x; emb skipped; x has 10 decile bins over 200 rows"
[ "$(q "SELECT stats_status||'|'||stats_error FROM baselines WHERE id='$BX'")" = "failed|reference_pointer is outside the baseline tenant's archive prefix" ] || fail "cross-tenant baseline not failed"
ok "tenant B's baseline pointing at tenant A's archive: failed, nothing read"

# ---- 5. stream worker → drift_metrics ----
"$PY" -I post.py "$URL" "$KEY" "$MA" "$VA" 200 2 3.0 || fail "posting window events"
ok "200 drifted window events accepted"
env POSTGRES_USER=fddp_stream POSTGRES_PASSWORD=fddp_stream_local_only TIMESCALE_PASSWORD=fddp_metrics_app_local_only \
    BRIDGE_PYTHON="$PY" BRIDGE_SCRIPT="$R/workers/stream-worker/bridge/drift_bridge.py" WINDOW_GRACE_PERIOD=5s \
  "$W/stream-worker" > logs/stream.log 2>&1 & PIDS+=($!)
# 5-minute windows close at window_end + grace (wall clock): allow up to 7 minutes.
wait_for 420 "drift_metrics rows for tenant A's model version" \
  bash -c "[ \"\$(PGPASSWORD=fddp_dev_local_only psql -X -tA -h localhost -p 5433 -U fddp_dev -d fddp_metrics -c \"SELECT count(*) FROM drift_metrics WHERE tenant_id='$A' AND model_version_id='$VA' AND computed_by='stream'\")\" -gt 0 ]"
tq "SELECT feature_name||':'||metric_type||'='||round(value::numeric,4) FROM drift_metrics WHERE tenant_id='$A' AND model_version_id='$VA' ORDER BY 1"
[ "$(tq "SELECT count(DISTINCT feature_name) FROM drift_metrics WHERE tenant_id='$A' AND model_version_id='$VA' AND feature_name IN ('x','c','flag')")" = 3 ] || fail "metrics for x, c and flag"
ok "drift_metrics written for x, c and flag"
grep -q no_baseline logs/stream.log && grep "no_baseline" logs/stream.log | grep -q "$VA" && fail "stream worker skipped A's windows as no_baseline"

# ---- 6. retention purge (real archival-worker, real MinIO, real policy) ----
RECENT=$(s3 keys "tenant_id=$A/" | head -1)
printf 'old' > old.bin
s3 put "tenant_id=$A/date=2020-01-01/predictions.raw-p00000-00000000000000000000-00000000000000000000.parquet" old.bin
s3 put "tenant_id=$A/notes-2020-01-01.parquet" old.bin
s3 put "tenant_id=$B/date=2020-01-01/predictions.raw-p00000-00000000000000000000-00000000000000000000.parquet" old.bin
q "UPDATE tenants SET retention_policy='{\"version\": 1, \"raw_archive_days\": 7}' WHERE id='$A'" >/dev/null
env "${S3ENV[@]}" ARCHIVE_RETENTION_INTERVAL=1h POSTGRES_USER=fddp_archive_retention POSTGRES_PASSWORD=fddp_archive_retention_local_only \
  "$W/archival-worker" > logs/archival-2.log 2>&1 & ARCH=$!; PIDS+=($ARCH)
wait_for 90 "retention purge ran" grep -q "retention: tenants=" logs/archival-2.log
kill "$ARCH"; wait "$ARCH" 2>/dev/null || true
grep "retention: tenants=" logs/archival-2.log
AK=$(s3 keys "tenant_id=$A/"); BK=$(s3 keys "tenant_id=$B/")
echo "$AK" | grep -q "date=2020-01-01" && fail "tenant A's old folder was not deleted"
echo "$AK" | grep -qx "$RECENT" || fail "tenant A's recent data was deleted"
echo "$AK" | grep -q "notes-2020-01-01.parquet" || fail "an unknown key was deleted"
echo "$BK" | grep -q "date=2020-01-01" || fail "TENANT B'S OLD FOLDER WAS DELETED (no policy for B)"
ok "retention: A's 2020-01-01 folder deleted; A's $TODAY data, A's unknown key and B's 2020-01-01 folder kept"
echo "e2e chain: all checks passed"
