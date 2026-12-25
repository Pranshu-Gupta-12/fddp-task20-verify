#!/usr/bin/env bash
# load-e2e.sh <repo-dir> <out-dir> (Task 42)
#
# The load test, against the demo on a clean machine: how fast predictions are
# accepted, whether one busy company slows down another, and whether an accepted
# prediction survives a stopped worker and a stopped queue (load_e2e.py).
# Needs Docker with Compose, Go and Python 3. Writes <out-dir>/steps.tsv, logs/
# and logs/load-results.md.
set -uo pipefail
R=$(cd "${1:?repo-dir}" && pwd); mkdir -p "${2:?out-dir}"; O=$(cd "$2" && pwd)
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
export DEMO_WORK="$O/work/demo" LOAD_TEST="$O/work/load-test"; mkdir -p "$DEMO_WORK" "$O/logs/containers"; : > "$O/steps.tsv"
FILE=tools/local-dev-stack/docker-compose.demo.yml
cd "$R" || exit 1

step() {  # step <id> <command...>; the steps after a failed one still run
  local id="$1"; shift
  echo "::group::$id"
  ( set -o pipefail; "$@" ) > "$O/logs/$id.log" 2>&1
  local rc=$?
  tail -n 30 "$O/logs/$id.log"; echo "== $id exit=$rc"; echo "::endgroup::"
  printf '%s\t%s\n' "$id" "$rc" >> "$O/steps.tsv"
}
load() { python3 -I -u "$HERE/load_e2e.py" "$1"; }
parts() { docker ps -a --filter label=com.docker.compose.project=fddp-demo "$@"; }

begin() {  # the load test program, and the demo with the gateway's speed limits raised
  (cd tools/load-test && go build -o "$LOAD_TEST" .) || return 1
  docker compose -f "$FILE" -f tools/load-test/limits.yml up -d || { parts; return 1; }
  local s
  for _ in $(seq 1 300); do
    s=$(docker inspect -f '{{.State.Health.Status}}' fddp-demo-demo-1 2>/dev/null)
    [ "$s" = healthy ] && { echo "ready"; return 0; }
    sleep 3
  done
  parts; docker logs --tail 40 fddp-demo-demo-1; echo "not ready: $s"; return 1
}

neighbour() {  # the gateway as it always is, then the test
  docker compose -f "$FILE" up -d --no-deps auth || return 1
  [ -z "$(docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' fddp-demo-auth-1 | grep RATE_LIMIT)" ] || { echo "the limits are still raised"; return 1; }
  load neighbour
}

results() { load results | tee "$O/logs/load-results.md"; }

finish() {  # keep what the parts wrote, check that no key is in it, leave nothing behind
  parts --format '{{.Names}}\t{{.Status}}'
  parts --format '{{.Names}}' | while read -r c; do docker logs "$c" > "$O/logs/containers/$c.log" 2>&1; done
  docker run --rm -v fddp-demo_demo-keys:/k:ro alpine:3.22 cat /k/all | sed 's/^[A-Z_]*=//' > "$DEMO_WORK/.keys"
  docker compose -f "$FILE" down -v || return 1
  cat "$DEMO_WORK/.keys" "$DEMO_WORK/.made-keys" > "$DEMO_WORK/.all-keys" || return 1
  local hits; hits=$(grep -rlFf "$DEMO_WORK/.all-keys" "$O/logs")
  if [ -n "$hits" ]; then echo "a key is in: $hits"; echo "$hits" | xargs rm -f; return 1; fi
  echo "$(ls "$O/logs/containers" | wc -l) logs of the parts hold none of the $(wc -l < "$DEMO_WORK/.all-keys") keys"
}

step load-start      begin
step load-prepare    load prepare
step load-speed      load speed
step load-neighbour  neighbour
step load-breakdown  load breakdown
step load-recovered  load recovered
step load-results    results
step load-finish     finish
! awk -F'\t' '$2 != 0 {bad=1} END {exit !bad}' "$O/steps.tsv"
