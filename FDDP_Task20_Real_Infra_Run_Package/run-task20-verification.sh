#!/usr/bin/env bash
#
# run-task20-verification.sh — FDDP Task 20 real-infrastructure verification
# launcher for Linux, macOS and CI (NS-81 to NS-86; Task 19 AE-55 for NS-86;
# optional AE-79). Windows: run-task20-verification.ps1 (same steps).
#
#   bash run-task20-verification.sh preflight   read-only checks; changes nothing
#   bash run-task20-verification.sh build       builds the runner image; pulls the service images
#   bash run-task20-verification.sh run-a       fresh stack fddp-ae20 -> Task 19 kit (AE-65..AE-68 -> AE-55) -> down -v
#   bash run-task20-verification.sh run-b       fresh stack fddp-ns20 -> NS kit (NS-81..NS-85, S-1..S-6) + NS-86 -> down -v
#   bash run-task20-verification.sh all         preflight, build, run-a, run-b (the normal way)
#   bash run-task20-verification.sh status      what exists now
#   bash run-task20-verification.sh down        removes ONLY this package's containers, networks and volumes
#   bash run-task20-verification.sh clean       down + the runner image + work/
#
# Options (environment): YES=1 (no "type YES" prompts; for CI), INCLUDE_AE79=1
# (also run the optional audit kit in Run A), AE55_FROM=<dir> (for run-b alone:
# a container-out folder of an earlier real Run A or Task 19 package run),
# FDDP_NS20_MAILPIT_DIGEST=sha256:<...> (refuse any other Mailpit image),
# RUN_TIMEOUT_MINUTES (90 per run).
#
# Exit code: 0 = NS-86 PASS (run-b/all) or AE-55 PASS (run-a); 1 = a FAIL;
# 2 = NOT RUN; 3 = the launcher stopped before or during setup.
#
# Safety: only the disposable compose projects fddp-ae20 and fddp-ns20 are
# created or removed; their network is internal and publishes no host port;
# passwords are generated per run, passed to containers by NAME only (-e
# NAME) and never printed or stored. Never point this at shared or
# production infrastructure: it has no parameter for one.
set -euo pipefail
umask 022

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
STEP="${1:-all}"
YES="${YES:-0}"
INCLUDE_AE79="${INCLUDE_AE79:-0}"
RUN_TIMEOUT_MINUTES="${RUN_TIMEOUT_MINUTES:-90}"

RUNNER_IMAGE=fddp-task20-runner:1
RUNNER_NAME=fddp-task20-runner
RUNNER_LABEL=fddp-task20=runner
PROJ_A=fddp-ae20
PROJ_B=fddp-ns20
MIN_COMPOSE=2.24.4
CHECKPOINT=inputs/feature-drift-platform-task20-a2-applied-pending-verification.zip
COMPOSE_ENTRY=feature-drift-platform/tools/local-dev-stack/docker-compose.yml
COMPOSE_SHA=522dd01f71caef4aead8f6006a96e879df6b75661ead2152650ddfd66b5c1a19
MINIO_DF_ENTRY=feature-drift-platform/tools/local-dev-stack/minio/Dockerfile
MINIO_DF_SHA=1a809b6ecaf84a1bd1d35632935fc9e28f97651e10e632466b8f8b9ab217b033
WORK="$ROOT/work"
BASE="$WORK/compose-base/docker-compose.yml"
RUNS="$ROOT/results/runs"
MAILPIT_IMAGE=axllent/mailpit:v1.31.3
declare -A EXPECTED=(
  [inputs/feature-drift-platform-task20-a2-applied-pending-verification.zip]=e5acee57a3eb811830dec3455f80c46248771567abf276d10ca069534b4cbd5a
  [inputs/alert-engine-real-infra-verification-kit.zip]=5834299fdea28d3a09321c7e3b5a699ae8d71ed44e83ceab4bcef50ed63b381d
  [inputs/audit-real-infra-verification-kit.zip]=ab4ccd296824839c2a7633989130bc28849d246035f8de2b02af7c412447abcc
)
# compose service -> container, image (the base file fixes the container names)
declare -A CNAME=([postgres]=fddp-postgres [timescaledb]=fddp-timescaledb [kafka]=fddp-kafka [redis]=fddp-redis [minio]=fddp-minio [mailpit]=fddp-mailpit)
declare -A CIMAGE=([postgres]=postgres:16-alpine [timescaledb]=timescale/timescaledb:2.15.2-pg16 [kafka]=apache/kafka:3.7.0
  [redis]=redis:7-alpine [minio]=fddp-local/minio:RELEASE.2024-07-16T23-46-41Z [mailpit]=$MAILPIT_IMAGE)
SECRETS_A=(FDDP_NS20_PG_ADMIN_PASSWORD FDDP_NS20_TS_ADMIN_PASSWORD FDDP_NS20_APP_PASSWORD FDDP_NS20_METRICS_APP_PASSWORD
  FDDP_NS20_ALERT_RELAY_PASSWORD FDDP_NS20_AUDIT_RELAY_PASSWORD FDDP_NS20_AUDIT_WRITER_PASSWORD FDDP_NS20_MINIO_ROOT_PASSWORD)
SECRETS_B=(FDDP_NS20_PG_ADMIN_PASSWORD FDDP_NS20_APP_PASSWORD FDDP_NS20_ALERT_RELAY_PASSWORD FDDP_NS20_NOTIFICATION_RELAY_PASSWORD)

CMDLOG=()
RUNDIR=""
say() { printf '%s\n' "$*"; }
ok() { printf '  [OK]    %s\n' "$*"; }
warn() { printf '  [WARN]  %s\n' "$*"; }
info() { printf '          %s\n' "$*"; }
section() { printf '\n=== %s\n' "$*"; }
stop() { printf '  [STOP]  %s\n' "$*" >&2; exit 3; }
d() { CMDLOG+=("docker $*"); docker "$@"; }        # logged docker call (arguments never hold a secret)
dq() { docker "$@" 2>/dev/null; }                    # quiet inspection

confirm() {
  say ""; say "  About to perform:"; local l; for l in "$@"; do say "    $l"; done
  if [ "$YES" = 1 ]; then info "(YES=1: not asking)"; return; fi
  [ -t 0 ] || stop "not a terminal: re-run with YES=1 to confirm non-interactively"
  local a; read -r -p "  Type YES to continue: " a; [ "$a" = YES ] || stop "cancelled (nothing was changed by this step)"
}

sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi; }

ver_ge() { # <have> <need>
  [ "$(printf '%s\n%s\n' "$2" "$1" | sort -t. -k1,1n -k2,2n -k3,3n | head -1)" = "$2" ]
}

integrity() {
  [ -f "$ROOT/SHA256SUMS.txt" ] || stop "SHA256SUMS.txt is missing: re-extract the package ZIP"
  local bad=0 n=0 h f
  while read -r h f; do
    [[ "$h" =~ ^[0-9a-f]{64}$ ]] || continue
    n=$((n + 1))
    if [ ! -f "$ROOT/$f" ]; then say "  missing: $f"; bad=1; elif [ "$(sha "$ROOT/$f")" != "$h" ]; then say "  changed: $f"; bad=1; fi
  done < "$ROOT/SHA256SUMS.txt"
  for f in "${!EXPECTED[@]}"; do
    [ "$(sha "$ROOT/$f")" = "${EXPECTED[$f]}" ] || { say "  WRONG SHA-256: $f"; bad=1; }
  done
  [ "$bad" = 0 ] || stop "the package does not match SHA256SUMS.txt (re-extract the original ZIP; do not edit or convert line endings)"
  ok "package intact: $n files match SHA256SUMS.txt; the three input archives have their pinned SHA-256"
}

extract_compose() { # the compose file and (r5) the MinIO build context next to it, both pinned
  local df; df="$(dirname "$BASE")/minio/Dockerfile"
  if [ -f "$BASE" ] && [ "$(sha "$BASE")" = "$COMPOSE_SHA" ] && [ -f "$df" ] && [ "$(sha "$df")" = "$MINIO_DF_SHA" ]; then return; fi
  mkdir -p "$(dirname "$df")"
  command -v unzip >/dev/null 2>&1 || stop "unzip is required on the host (to read the compose file from the checkpoint ZIP)"
  unzip -p "$ROOT/$CHECKPOINT" "$COMPOSE_ENTRY" > "$BASE"
  [ "$(sha "$BASE")" = "$COMPOSE_SHA" ] || stop "the compose file extracted from the checkpoint does not have the pinned SHA-256"
  unzip -p "$ROOT/$CHECKPOINT" "$MINIO_DF_ENTRY" > "$df"
  [ "$(sha "$df")" = "$MINIO_DF_SHA" ] || stop "the MinIO Dockerfile extracted from the checkpoint does not have the pinned SHA-256"
}

rnd() { LC_ALL=C tr -dc 'A-Za-z0-9' < /dev/urandom | head -c 28 || true; }
gen_secrets() { local n; for n in "$@"; do export "$n=$(rnd)"; done; ok "generated ${#@} per-run passwords (values not shown; held only by this process)"; }

compose_env() { # run a compose command with interpolation values of THIS run only
  local proj=$1; shift
  env -u POSTGRES_PORT -u TIMESCALE_PORT -u KAFKA_PORT -u REDIS_PORT -u MINIO_API_PORT -u MINIO_CONSOLE_PORT \
      -u COMPOSE_FILE -u COMPOSE_PROJECT_NAME -u COMPOSE_PROFILES -u COMPOSE_ENV_FILES \
      POSTGRES_USER=fddp_dev POSTGRES_DB=fddp POSTGRES_PASSWORD="${FDDP_NS20_PG_ADMIN_PASSWORD:-unset-preflight-only}" \
      TIMESCALE_USER=fddp_dev TIMESCALE_DB=fddp_metrics TIMESCALE_PASSWORD="${FDDP_NS20_TS_ADMIN_PASSWORD:-unset-preflight-only}" \
      MINIO_ROOT_USER=fddp_dev MINIO_ROOT_PASSWORD="${FDDP_NS20_MINIO_ROOT_PASSWORD:-unset-preflight-only}" \
      REDIS_PASSWORD="${FDDP_NS20_REDIS_PASSWORD:-unset-preflight-only}" \
      docker compose -p "$proj" -f "$BASE" -f "$ROOT/compose/$(override "$proj")" "$@"
}
override() { if [ "$1" = "$PROJ_A" ]; then echo ae20-isolated.override.yml; else echo ns20-isolated.override.yml; fi; }

check_merged_config() { # <project>: no published port, internal default network
  local cfg
  cfg="$(compose_env "$1" config 2>/dev/null)" || stop "docker compose config failed for $1"
  # The merged configuration holds passwords: it is inspected here and never printed or saved.
  if grep -qE '^[[:space:]]+published:' <<<"$cfg"; then cfg=""; stop "the merged configuration of $1 would publish a host port"; fi
  if ! awk '/^networks:/{n=1} n && /internal: true/{f=1} END{exit !f}' <<<"$cfg"; then cfg=""; stop "the merged configuration of $1 does not make the network internal"; fi
  cfg=""
  ok "$1: merged compose configuration publishes no host port; the default network is internal"
}

container_project() { dq inspect --type container -f '{{index .Config.Labels "com.docker.compose.project"}}' "$1" || true; }

preflight() {
  section "Preflight (checks only; nothing is changed)"
  integrity
  command -v docker >/dev/null 2>&1 || stop "docker is not on PATH"
  if [ -n "${DOCKER_HOST:-}" ] && [[ ! "$DOCKER_HOST" =~ ^unix:// ]]; then stop "DOCKER_HOST points to a non-local engine; this package runs only against a local engine"; fi
  local ep; ep="$(dq context inspect --format '{{.Endpoints.docker.Host}}' || true)"
  [[ "$ep" =~ ^(unix|npipe):// ]] || stop "the current Docker context is not a local engine (endpoint '$ep')"
  ok "Docker context endpoint is local: $ep"
  local inf; inf="$(dq info --format '{{.OSType}}|{{.ServerVersion}}|{{.MemTotal}}|{{.NCPU}}')" || stop "Docker is not running (docker info failed)"
  IFS='|' read -r os sv mem cpu <<<"$inf"
  [ "$os" = linux ] || stop "Docker is not in Linux-containers mode"
  ver_ge "${sv%%[-+]*}" 24.0.0 || stop "Docker Engine $sv is older than 24"
  ok "Docker Engine $sv, $cpu CPUs, $((mem / 1024 / 1024 / 1024)) GB memory"
  [ $((mem / 1024 / 1024 / 1024)) -ge 7 ] || warn "less than 8 GB of memory for Docker: Kafka plus the builds may be slow or fail"
  local cv; cv="$(dq compose version --short | sed 's/^v//; s/[-+].*//')" || stop "'docker compose' is not available"
  ver_ge "$cv" "$MIN_COMPOSE" || stop "Docker Compose $cv is too old (need >= $MIN_COMPOSE for !reset)"
  ok "Docker Compose $cv (>= $MIN_COMPOSE)"
  local free; free="$(df -Pk "$ROOT" | awk 'NR==2{print int($4/1024/1024)}')"
  [ "${free:-0}" -ge 2 ] || stop "less than 2 GB free next to the package (results and logs need space)"
  info "free disk next to the package: ${free} GB (Docker itself needs ~15 GB for images and builds)"
  local svc c p
  for svc in "${!CNAME[@]}"; do
    c="${CNAME[$svc]}"
    if dq inspect --type container "$c" >/dev/null; then
      p="$(container_project "$c")"
      stop "a container named $c already exists (compose project '${p:-none}'). This package never touches it: remove it yourself, or run 'down' if it is from $PROJ_A/$PROJ_B, or use another machine."
    fi
  done
  if dq inspect --type container "$RUNNER_NAME" >/dev/null; then stop "a container named $RUNNER_NAME exists: run 'down' first"; fi
  for p in "$PROJ_A" "$PROJ_B"; do
    [ -z "$(dq volume ls -q --filter "label=com.docker.compose.project=$p")" ] || stop "volumes of $p already exist: run 'down' first (the runs need FRESH stacks)"
    [ -z "$(dq network ls -q --filter "label=com.docker.compose.project=$p")" ] || stop "a network of $p already exists: run 'down' first"
  done
  ok "no fddp-* containers and no $PROJ_A / $PROJ_B volumes or networks exist"
  extract_compose
  ok "compose file extracted from the checkpoint (SHA-256 ${COMPOSE_SHA:0:12}...)"
  check_merged_config "$PROJ_A"
  check_merged_config "$PROJ_B"
  if dq manifest inspect "${CIMAGE[kafka]}" >/dev/null; then ok "registry reachable (apache/kafka:3.7.0 manifest)"; else warn "could not inspect a registry manifest: 'build' needs Docker Hub access"; fi
  ok "preflight passed"
}

build() {
  section "Build: runner image $RUNNER_IMAGE and the service images"
  integrity
  confirm "docker build -f runner/Dockerfile -t $RUNNER_IMAGE --label $RUNNER_LABEL <package folder>" \
          "  (pulls golang:1.24.7-bookworm and python:3.12.11-slim-bookworm; Debian packages, numpy/scipy, Go modules)" \
          "docker pull ${CIMAGE[postgres]} ${CIMAGE[timescaledb]} ${CIMAGE[kafka]} $MAILPIT_IMAGE" \
          "$([ "$INCLUDE_AE79" = 1 ] && echo "docker build -t ${CIMAGE[minio]} work/compose-base/minio   (MinIO from its official source, pinned commit; a few minutes)")"
  mkdir -p "$WORK"
  d build -f "$ROOT/runner/Dockerfile" -t "$RUNNER_IMAGE" --label "$RUNNER_LABEL" "$ROOT" 2>&1 | tee "$WORK/build.log"
  [ "${PIPESTATUS[0]}" = 0 ] || stop "docker build failed (work/build.log)"
  local img; for img in "${CIMAGE[postgres]}" "${CIMAGE[timescaledb]}" "${CIMAGE[kafka]}" "$MAILPIT_IMAGE"; do d pull -q "$img" >/dev/null || stop "docker pull $img failed"; done
  if [ "$INCLUDE_AE79" = 1 ]; then  # r5: minio/minio is no longer distributed; build the same release from source
    extract_compose
    d build -t "${CIMAGE[minio]}" "$(dirname "$BASE")/minio" > "$WORK/minio-build.log" 2>&1 || stop "building MinIO from source failed (work/minio-build.log)"
  fi
  mailpit_digest_check
  ok "built $RUNNER_IMAGE; service images present"
}

mailpit_digest_check() {
  local dg; dg="$(dq image inspect --format '{{json .RepoDigests}}' "$MAILPIT_IMAGE" || true)"
  info "Mailpit $MAILPIT_IMAGE RepoDigests: ${dg:-unknown}"
  if [ -n "${FDDP_NS20_MAILPIT_DIGEST:-}" ]; then
    [[ "$dg" == *"$FDDP_NS20_MAILPIT_DIGEST"* ]] || stop "the Mailpit image digest is not the pinned FDDP_NS20_MAILPIT_DIGEST"
    ok "Mailpit image digest matches FDDP_NS20_MAILPIT_DIGEST"
  fi
}

versions() { # <project> <services...> -> versions.txt lines (no secrets)
  local proj=$1; shift
  local net="${proj}_default" svc c
  echo "# Collected on the host by run-task20-verification.sh at $(date -u +%FT%TZ) UTC"
  echo "project $proj"
  echo "docker engine $(dq version --format '{{.Server.Version}} {{.Server.Os}}/{{.Server.Arch}}')"
  echo "docker compose $(dq compose version --short)"
  for svc in "$@"; do
    c="${CNAME[$svc]}"
    echo "container $c image=$(dq inspect -f '{{.Config.Image}}' "$c") ip=$(dq inspect -f "{{(index .NetworkSettings.Networks \"$net\").IPAddress}}" "$c") imageId=$(dq inspect -f '{{.Image}}' "$c") project=$(container_project "$c")"
    echo "image ${CIMAGE[$svc]} repoDigests=$(dq image inspect --format '{{json .RepoDigests}}' "${CIMAGE[$svc]}")"
  done
  echo "kafka (inside fddp-kafka): $(dq exec fddp-kafka /opt/kafka/bin/kafka-topics.sh --version | tail -1)"
  echo "fddp-postgres: $(dq exec fddp-postgres postgres --version)"
  echo "network $net internal=$(dq network inspect -f '{{.Internal}}' "$net")"
}

kafka_topics() { dq exec fddp-kafka /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --list | grep -E '^[A-Za-z0-9._-]+$' || true; }

down_project() { # <project>: removes ONLY that project's containers, network and volumes
  local p=$1
  case "$p" in "$PROJ_A" | "$PROJ_B") ;; *) stop "refusing to remove project '$p'" ;; esac
  extract_compose
  compose_env "$p" down -v --remove-orphans >/dev/null 2>&1 || warn "compose down -v for $p reported an error"
  CMDLOG+=("docker compose -p $p -f work/compose-base/docker-compose.yml -f compose/$(override "$p") down -v --remove-orphans")
}

remove_runner() {
  if dq inspect --type container "$RUNNER_NAME" >/dev/null; then
    [ "$(dq inspect -f '{{index .Config.Labels "fddp-task20"}}' "$RUNNER_NAME")" = runner ] || stop "$RUNNER_NAME exists and was not created by this package"
    d rm -f "$RUNNER_NAME" >/dev/null
  fi
}

serve_signals() { # <allow-minio 0|1> <project>
  local f id req rc action target
  for f in $(dq exec "$RUNNER_NAME" sh -c 'ls -1 /ns20/signals 2>/dev/null' | grep -E '^[0-9]+-[0-9]+\.req$' || true); do
    id="${f%.req}"
    req="$(dq exec "$RUNNER_NAME" cat "/ns20/signals/$f" | head -1 || true)"
    rc=64
    if [[ "$req" =~ ^(stop|start)\ (kafka|minio)$ ]] && { [ "${BASH_REMATCH[2]}" = kafka ] || [ "$1" = 1 ]; }; then
      action="${BASH_REMATCH[1]}"; target="fddp-${BASH_REMATCH[2]}"
      if [ "$(container_project "$target")" = "$2" ]; then
        say "  >> runner requested: $action $target"
        if d "$action" "$target" >/dev/null; then rc=0; else rc=$?; fi
        [ "$action" = stop ] && [ "$rc" = 0 ] && STOPPED="$target"
        [ "$action" = start ] && [ "$rc" = 0 ] && STOPPED=""
      fi
    else
      warn "refused a runner request that is not on the allowlist: '$req'"
    fi
    echo "$(date -u +%FT%TZ) request $id '$req' -> exit $rc" >> "$RUNDIR/$3/service-control-host.log"
    dq exec "$RUNNER_NAME" sh -c "mv /ns20/signals/$id.req /ns20/signals/$id.taken && printf %s $rc > /ns20/signals/$id.done" || true
  done
}

redact_host() { # belt and braces: replace every per-run secret value in the run folder
  local n v f
  for n in "${SECRETS_A[@]}" "${SECRETS_B[@]}"; do
    v="${!n:-}"; [ "${#v}" -ge 8 ] || continue
    { grep -rlF -- "$v" "$RUNDIR" 2>/dev/null || true; } | while read -r f; do sed -i.bak "s/$v/[REDACTED:$n]/g" "$f" && rm -f "$f.bak"; done
  done
  return 0
}

run_runner() { # <run-a|run-b> <project> <services...>
  local run=$1 proj=$2; shift 2
  local out="$RUNDIR/$run" names=() n rc=""
  mkdir -p "$out"
  if [ "$run" = run-a ]; then names=("${SECRETS_A[@]}"); else names=("${SECRETS_B[@]}"); fi
  versions "$proj" "$@" > "$out/versions.txt"
  echo "# topics before the run: $(kafka_topics | tr '\n' ' ')" >> "$out/versions.txt"
  local args=(create --name "$RUNNER_NAME" --label "$RUNNER_LABEL" --network "${proj}_default" --cap-drop ALL --security-opt no-new-privileges
    --tmpfs "/ns20/priv:rw,nosuid,nodev,size=256m,uid=10001,gid=10001,mode=0700" -e "FDDP_NS20_INCLUDE_AE79=$INCLUDE_AE79")
  for n in "${names[@]}"; do args+=(-e "$n"); done          # names only: docker reads the values from this process
  [ "$run" = run-b ] && args+=(--mount "type=volume,src=${proj}_mailpit-tls,dst=/ns20/mailpit-tls")
  args+=("$RUNNER_IMAGE" "$run")
  remove_runner
  d "${args[@]}" >/dev/null || stop "docker create of the runner failed"
  d cp "$out/versions.txt" "$RUNNER_NAME:/ns20/in/versions.txt" >/dev/null || stop "docker cp versions.txt failed"
  if [ "$run" = run-b ] && [ -n "${AE55_SRC:-}" ] && [ -f "$AE55_SRC/summary.json" ]; then
    d cp "$AE55_SRC/." "$RUNNER_NAME:/ns20/in/run-a" >/dev/null || stop "docker cp of the Run A evidence failed"
    info "Run A evidence for NS-86 copied from ${AE55_SRC#"$ROOT"/}"
  fi
  d start "$RUNNER_NAME" >/dev/null || stop "docker start of the runner failed"
  section "$run: the kit is running inside $RUNNER_NAME (10-30 minutes; do not interrupt)"
  local printed=0 deadline=$(( $(date +%s) + RUN_TIMEOUT_MINUTES * 60 )) total
  STOPPED=""
  while true; do
    total="$(dq logs "$RUNNER_NAME" 2>&1 | wc -l)"
    if [ "$total" -gt "$printed" ]; then dq logs "$RUNNER_NAME" 2>&1 | tail -n +$((printed + 1)) | head -n $((total - printed)) | sed 's/^/  | /'; printed=$total; fi
    [ "$(dq inspect -f '{{.State.Running}}' "$RUNNER_NAME")" = true ] || break
    serve_signals "$([ "$run" = run-a ] && echo "$INCLUDE_AE79" || echo 0)" "$proj" "$run"
    if [ "$(date +%s)" -gt "$deadline" ]; then warn "the run exceeded $RUN_TIMEOUT_MINUTES minutes: stopping the runner"; d stop "$RUNNER_NAME" >/dev/null; break; fi
    sleep 2
  done
  [ -n "$STOPPED" ] && { warn "restarting $STOPPED, which the run left stopped"; d start "$STOPPED" >/dev/null || true; }
  rc="$(dq inspect -f '{{.State.ExitCode}}' "$RUNNER_NAME" || echo 3)"
  dq logs "$RUNNER_NAME" > "$out/console.log" 2>&1 || true
  d cp "$RUNNER_NAME:/ns20/out/." "$out/container-out" >/dev/null 2>&1 || warn "could not copy the runner output"
  remove_runner
  RUNNER_RC=$rc
}

on_interrupt() {
  trap - INT TERM
  warn "interrupted: removing the runner and the stack(s) of this package"
  [ -n "$STOPPED" ] && { d start "$STOPPED" >/dev/null 2>&1 || true; }
  remove_runner || true
  down_project "$PROJ_A" || true; down_project "$PROJ_B" || true
  ACTIVE_PROJ=""
  info "removed what this package created; check with: bash run-task20-verification.sh status"
  exit 3
}

# Any other abnormal exit (a [STOP] or an unexpected error) while one of this
# package's stacks is up: remove that stack and the runner (they hold no
# evidence yet; evidence is copied out before a normal teardown), and say so.
on_exit() {
  local rc=$?
  [ -n "${ACTIVE_PROJ:-}" ] || return 0
  warn "the launcher stopped (exit $rc) while $ACTIVE_PROJ was up: removing the runner and $ACTIVE_PROJ (down -v)"
  remove_runner || true
  down_project "$ACTIVE_PROJ" || true
  info "nothing else was touched; if anything remains, run: bash run-task20-verification.sh down"
  [ -n "${RUNDIR:-}" ] && info "partial results (if any): ${RUNDIR#"$ROOT"/}"
  return 0
}

new_rundir() {
  [ -n "$RUNDIR" ] && return
  RUNDIR="$RUNS/$(date -u +%Y%m%dT%H%M%SZ)"
  mkdir -p "$RUNDIR"
}

run_a() {
  section "Run A: Task 19 AE-65..AE-68 (AE-55) on a fresh stack $PROJ_A"
  preflight
  dq image inspect "$RUNNER_IMAGE" >/dev/null || stop "the runner image does not exist: run 'build' first"
  new_rundir
  gen_secrets "${SECRETS_A[@]}" FDDP_NS20_REDIS_PASSWORD
  local svcs=(postgres timescaledb kafka); [ "$INCLUDE_AE79" = 1 ] && svcs+=(minio)
  confirm "docker compose -p $PROJ_A -f work/compose-base/docker-compose.yml -f compose/ae20-isolated.override.yml up -d --wait ${svcs[*]}" \
          "  internal network, no host ports, per-run passwords" \
          "docker create/start $RUNNER_NAME (run-a) on ${PROJ_A}_default; answer its stop/start kafka requests (AE-68)" \
          "afterwards: copy results to results/runs/${RUNDIR##*/}/run-a and docker compose -p $PROJ_A down -v"
  CMDLOG+=("docker compose -p $PROJ_A ... up -d --wait --wait-timeout 300 ${svcs[*]}")
  ACTIVE_PROJ=$PROJ_A
  compose_env "$PROJ_A" up -d --wait --wait-timeout 300 "${svcs[@]}" 2>&1 | tail -20 || true
  local s; for s in "${svcs[@]}"; do
    [ "$(dq inspect -f '{{.State.Health.Status}}' "${CNAME[$s]}")" = healthy ] || { down_project "$PROJ_A"; stop "${CNAME[$s]} is not healthy"; }
    [ "$(container_project "${CNAME[$s]}")" = "$PROJ_A" ] || stop "${CNAME[$s]} is not in $PROJ_A"
  done
  ok "stack healthy: ${svcs[*]}"
  local pre; pre="$(kafka_topics | grep -xE 'predictions\.raw|drift\.metrics\.computed|alerts\.triggered' || true)"
  [ -z "$pre" ] || { down_project "$PROJ_A"; stop "the broker is not fresh (has: $pre)"; }
  RUNNER_RC=3
  run_runner run-a "$PROJ_A" "${svcs[@]}"
  down_project "$PROJ_A"
  ACTIVE_PROJ=""
  ok "$PROJ_A removed (down -v)"
  RC_A=$RUNNER_RC
  redact_host
  info "Run A runner exit code: $RC_A (0 = AE-55 PASS; 1 = FAIL; 2 = NOT RUN)"
}

run_b() {
  section "Run B: NS-81..NS-85 (and NS-86) on a fresh stack $PROJ_B"
  preflight
  dq image inspect "$RUNNER_IMAGE" >/dev/null || stop "the runner image does not exist: run 'build' first"
  mailpit_digest_check
  new_rundir
  if [ -n "${AE55_FROM:-}" ]; then AE55_SRC="$(cd "$AE55_FROM" && pwd)"; elif [ -f "$RUNDIR/run-a/container-out/summary.json" ]; then AE55_SRC="$RUNDIR/run-a/container-out"; else AE55_SRC=""; fi
  [ -n "$AE55_SRC" ] || warn "no Run A evidence: NS-86 will be NOT RUN unless AE55_FROM=<container-out of a real Run A> is given"
  gen_secrets "${SECRETS_B[@]}" FDDP_NS20_TS_ADMIN_PASSWORD FDDP_NS20_MINIO_ROOT_PASSWORD FDDP_NS20_REDIS_PASSWORD
  confirm "docker compose -p $PROJ_B -f work/compose-base/docker-compose.yml -f compose/ns20-isolated.override.yml up -d --wait postgres kafka" \
          "docker compose -p $PROJ_B ... up -d mailpit   (waits for the runner's certificate)" \
          "docker create/start $RUNNER_NAME (run-b) on ${PROJ_B}_default with volume ${PROJ_B}_mailpit-tls; answer its stop/start kafka requests (NS-83)" \
          "afterwards: copy results to results/runs/${RUNDIR##*/}/run-b and docker compose -p $PROJ_B down -v"
  CMDLOG+=("docker compose -p $PROJ_B ... up -d --wait --wait-timeout 300 postgres kafka" "docker compose -p $PROJ_B ... up -d mailpit")
  ACTIVE_PROJ=$PROJ_B
  compose_env "$PROJ_B" up -d --wait --wait-timeout 300 postgres kafka 2>&1 | tail -20 || true
  local s; for s in postgres kafka; do
    [ "$(dq inspect -f '{{.State.Health.Status}}' "${CNAME[$s]}")" = healthy ] || { down_project "$PROJ_B"; stop "${CNAME[$s]} is not healthy"; }
    [ "$(container_project "${CNAME[$s]}")" = "$PROJ_B" ] || stop "${CNAME[$s]} is not in $PROJ_B"
  done
  local pre; pre="$(kafka_topics | grep -xE 'alerts\.triggered|notifications\.dispatch' || true)"
  [ -z "$pre" ] || { down_project "$PROJ_B"; stop "the broker is not fresh (has: $pre)"; }
  compose_env "$PROJ_B" up -d mailpit 2>&1 | tail -5 || true
  [ "$(container_project fddp-mailpit)" = "$PROJ_B" ] || { down_project "$PROJ_B"; stop "fddp-mailpit was not created in $PROJ_B"; }
  [ "$(dq volume inspect -f '{{index .Labels "com.docker.compose.project"}}' "${PROJ_B}_mailpit-tls")" = "$PROJ_B" ] || { down_project "$PROJ_B"; stop "volume ${PROJ_B}_mailpit-tls is not part of $PROJ_B"; }
  ok "stack up: postgres, kafka (healthy), mailpit (waiting for its certificate)"
  RUNNER_RC=3
  run_runner run-b "$PROJ_B" postgres kafka mailpit
  dq logs fddp-mailpit > "$RUNDIR/run-b/mailpit-container.log" 2>&1 || true
  down_project "$PROJ_B"
  ACTIVE_PROJ=""
  ok "$PROJ_B removed (down -v)"
  RC_B=$RUNNER_RC
  if [ -f "$RUNDIR/run-b/container-out/summary.md" ]; then cp "$RUNDIR/run-b/container-out/summary.md" "$RUNDIR/SUMMARY.md"; fi
  if [ -f "$RUNDIR/run-b/container-out/summary.json" ]; then cp "$RUNDIR/run-b/container-out/summary.json" "$RUNDIR/summary.json"; fi
  redact_host
  info "Run B runner exit code: $RC_B (0 = NS-86 PASS; 1 = FAIL; 2 = NOT RUN)"
}

record() {
  [ -n "$RUNDIR" ] || return 0
  {
    echo "Task 20 real-infrastructure run record"
    echo "Started by: run-task20-verification.sh $STEP (INCLUDE_AE79=$INCLUDE_AE79)"
    echo "Finished (UTC): $(date -u +%FT%TZ)"
    echo "Host: $(uname -srm)"
    echo "Run A runner exit code: ${RC_A:-not run}   Run B runner exit code: ${RC_B:-not run}"
    echo ""
    echo "Commands executed by the launcher (password values are never on a command line; -e passes names only):"
    local c; for c in "${CMDLOG[@]}"; do echo "  $c"; done
  } > "$RUNDIR/run-record.txt"
  redact_host
}

show_result() {
  section "Result"
  if [ -f "$RUNDIR/SUMMARY.md" ]; then sed -n '1,30p' "$RUNDIR/SUMMARY.md"; else warn "no SUMMARY.md: the run did not complete; every criterion is NOT RUN"; fi
  info "Results folder: ${RUNDIR#"$ROOT"/}"
  info "Next: fill in results/RESULTS_TEMPLATE.md from SUMMARY.md and send the sanitized folder to the owner."
}

status() {
  section "Status"
  local svc c
  for svc in "${!CNAME[@]}"; do c="${CNAME[$svc]}"; dq inspect --type container "$c" >/dev/null && info "$c project=$(container_project "$c") status=$(dq inspect -f '{{.State.Status}}' "$c")"; done
  dq inspect --type container "$RUNNER_NAME" >/dev/null && info "$RUNNER_NAME status=$(dq inspect -f '{{.State.Status}}' "$RUNNER_NAME")"
  for p in "$PROJ_A" "$PROJ_B"; do info "$p volumes: $(dq volume ls -q --filter "label=com.docker.compose.project=$p" | tr '\n' ' ')"; done
  info "runner image: $(dq image inspect -f '{{.Id}}' "$RUNNER_IMAGE" || echo '(not built)')"
  local last="(none)" x; for x in "$RUNS"/*/; do [ -d "$x" ] && last="${x%/}"; done
  info "last run: ${last##*/}"
  return 0
}

down() {
  section "Down: remove ONLY what this package created ($PROJ_A, $PROJ_B, $RUNNER_NAME)"
  confirm "docker rm -f $RUNNER_NAME (if it exists and carries the label $RUNNER_LABEL)" \
          "docker compose -p $PROJ_A ... down -v --remove-orphans" "docker compose -p $PROJ_B ... down -v --remove-orphans" \
          "keeps: every other container, volume, network and image"
  remove_runner
  down_project "$PROJ_A"; down_project "$PROJ_B"
  ok "removed"
}

clean() {
  down
  confirm "docker image rm $RUNNER_IMAGE" "rm -rf work/"
  dq image inspect "$RUNNER_IMAGE" >/dev/null && d image rm "$RUNNER_IMAGE" >/dev/null
  rm -rf "$WORK"
  ok "runner image and work/ removed (results/ kept)"
}

say "FDDP Task 20 real-infrastructure verification launcher"
say 'Status until NS-86 passes: "Task 20 implemented; pending external verification".'
say "Use a DISPOSABLE machine or CI runner only. Never a shared or production broker, database or mail server."
mkdir -p "$WORK" "$RUNS"
RC_A="" RC_B="" RUNNER_RC=3 AE55_SRC="" ACTIVE_PROJ="" STOPPED=""
trap on_interrupt INT TERM
trap on_exit EXIT
case "$STEP" in
  preflight) preflight; exit 0 ;;
  build) build; exit 0 ;;
  run-a) run_a; record; [ -f "$RUNDIR/run-a/container-out/summary.md" ] && sed -n '1,20p' "$RUNDIR/run-a/container-out/summary.md"; exit "${RC_A:-3}" ;;
  run-b) run_b; record; show_result; exit "${RC_B:-3}" ;;
  all) preflight; build; run_a; run_b; record; show_result; exit "${RC_B:-3}" ;;
  status) status ;;
  down) down ;;
  clean) clean ;;
  *) say "usage: bash run-task20-verification.sh preflight|build|run-a|run-b|all|status|down|clean"; exit 64 ;;
esac
