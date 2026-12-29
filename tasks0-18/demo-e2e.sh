#!/usr/bin/env bash
# demo-e2e.sh <repo-dir> <out-dir> (Task 41)
#
# The one-command demo on a clean machine: starts it with exactly the command
# the README gives, uses it as a visitor would (demo_e2e.py), measures it,
# stops it and starts it again, starts it with everything on, and removes it.
# Needs Docker with Compose, and Python 3. Every step runs even when an earlier
# one failed. Writes <out-dir>/steps.tsv, logs/ and logs/demo-size.md.
set -uo pipefail
R=$(cd "${1:?repo-dir}" && pwd); mkdir -p "${2:?out-dir}"; O=$(cd "$2" && pwd)
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
export DEMO_WORK="$O/work/demo"; mkdir -p "$DEMO_WORK" "$O/logs/containers"; : > "$O/steps.tsv"
FILE=tools/local-dev-stack/docker-compose.demo.yml
LIGHT=26 FULL=31          # parts that keep running (ADR-0034, ADR-0035, ADR-0040, ADR-0041)
MEMORY_LIMIT_MB=3584      # 3.5 GB: above it the plan goes back to the owner
cd "$R" || exit 1

step() {  # step <id> <command...>
  local id="$1"; shift
  echo "::group::$id"
  ( set -o pipefail; "$@" ) > "$O/logs/$id.log" 2>&1
  local rc=$?
  tail -n 25 "$O/logs/$id.log"; echo "== $id exit=$rc"; echo "::endgroup::"
  printf '%s\t%s\n' "$id" "$rc" >> "$O/steps.tsv"
}
visit() { python3 -I "$HERE/demo_e2e.py" "$1"; }
disk() { df -BM --output=used "$(docker info -f '{{.DockerRootDir}}')" | tail -n 1 | tr -dc 0-9; }
parts() { docker ps -a --filter label=com.docker.compose.project=fddp-demo "$@"; }

config() {  # valid, light and full; four ports, this computer only; what is built here is never looked for in a
            # registry; the gateway starts after the services it forwards to, and "ready" waits for them
  docker compose version
  docker compose -f "$FILE" config -q && docker compose -f "$FILE" --profile full config -q &&
  docker compose -f "$FILE" --profile full --profile operator config --format json | python3 -I -c '
import json, re, sys
s = json.load(sys.stdin)["services"]
got = sorted((int(p["published"]), p.get("host_ip")) for x in s.values() for p in x.get("ports") or [])
print("published:", got)
want = [(n, "127.0.0.1") for n in (8000, 8025, 8180, 9000)]
both = [n for n, x in s.items() if x.get("build") and x.get("image")]
print("built here:", sum(1 for x in s.values() if x.get("build")), "of", len(s))
behind = {a: p for a, p in re.findall(r"socket_address: \{address: ([a-z-]+), port_value: (\d+)\}", open("apps/api-gateway/envoy/envoy.yaml").read())
          if not s[a].get("profiles")}  # those of --profile full have no page
early = sorted(set(behind) - set(s["envoy"]["depends_on"]))
asked = sorted(s["demo"]["environment"].get("DEMO_SERVICES", "").split())
print("behind the gateway:", ", ".join(sorted(behind)))
sys.exit("want " + str(want) if got != want else "both build and image: " + str(both) if both else
         "the gateway may start before: " + str(early) if early or len(behind) < 8 else
         "ready does not wait for exactly the services behind the gateway: " + str(asked) if asked != sorted(a + ":" + p for a, p in behind.items()) else 0)'
}

up() {  # up <name> <limit in seconds> [options before "up"]: the command, until it says the demo is ready
  local name="$1" limit="$2" t0=$SECONDS log="$O/logs/$1-output.log"; shift 2
  [ -s "$DEMO_WORK/disk.before" ] || disk > "$DEMO_WORK/disk.before"
  docker compose -f "$FILE" "$@" up > "$log" 2>&1 &
  local pid=$!; echo "$pid" > "$DEMO_WORK/up.pid"
  until grep -q 'The demo is ready' "$log"; do
    if ! kill -0 "$pid" 2>/dev/null; then tail -n 60 "$log"; echo "the command ended before the demo was ready"; return 1; fi
    if [ $((SECONDS - t0)) -ge "$limit" ]; then tail -n 60 "$log"; parts; echo "not ready after $limit seconds"; return 1; fi
    sleep 2
  done
  echo $((SECONDS - t0)) > "$DEMO_WORK/$name.seconds"
  sed -n '/^demo-1.*-----/,$p' "$log" | head -n 14
  echo "ready after $((SECONDS - t0)) seconds"
}

running() {  # running <n>: that many parts run, none is failing over and over, no port is open to others
  local n bad
  if [ "$1" = "$FULL" ]; then  # the nightly batch runs once, then stops
    for _ in $(seq 1 200); do  # not `docker wait`: it returns at once for a part that has not started yet
      n=$(docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' fddp-demo-first-nightly-batch-1); case "$n" in exited*) break;; esac; sleep 3
    done
    echo "first nightly batch: $n"; [ "$n" = "exited 0" ] || return 1
  fi
  n=$(parts --filter status=running -q | wc -l); parts --format '{{.Names}}\t{{.Status}}'
  echo "running: $n, want $1"
  bad=$(parts -q | xargs docker inspect -f '{{.Name}} {{.RestartCount}} {{.State.Status}} {{.State.ExitCode}} {{.State.OOMKilled}}' |
    awk '$2 > 3 || $3 == "restarting" || $5 == "true" || ($3 == "exited" && $4 != 0)')
  parts -q | xargs docker inspect -f '{{.Name}} restarts={{.RestartCount}}' | grep -v 'restarts=0' || true
  [ -z "$bad" ] || { echo "failing: $bad"; return 1; }
  ! parts --format '{{.Ports}}' | grep -E '(0\.0\.0\.0|\[::\]|:::)[0-9:]*->' || { echo "a port is open to other computers"; return 1; }
  [ "$n" = "$1" ]
}

stop() {  # stop <name>: as Ctrl+C, then remove the containers; the data stays
  local pid; pid=$(cat "$DEMO_WORK/up.pid")
  kill -TERM "$pid" 2>/dev/null
  for _ in $(seq 1 120); do kill -0 "$pid" 2>/dev/null || break; sleep 1; done
  parts --format '{{.Names}}' | while read -r c; do docker logs "$c" > "$O/logs/containers/$1-$c.log" 2>&1; done
  [ -s "$DEMO_WORK/.keys" ] || docker run --rm -v fddp-demo_demo-keys:/k:ro alpine:3.22 cat /k/all | sed 's/^[A-Z_]*=//' > "$DEMO_WORK/.keys"
  docker compose -f "$FILE" --profile full down
}

size() {  # what the light demo needs, measured after it has run for a while
  docker stats --no-stream --format '{{.Name}}\t{{.MemUsage}}' $(parts --filter status=running -q) > "$DEMO_WORK/stats.tsv"
  docker system df > "$DEMO_WORK/df.txt"
  docker image ls --format '{{.Size}}\t{{.Repository}}:{{.Tag}}' | sort -t"$(printf '\t')" -k2 > "$DEMO_WORK/images.txt"
  disk > "$DEMO_WORK/disk.after"
  python3 -I - "$DEMO_WORK" "$MEMORY_LIMIT_MB" <<'PY' | tee "$O/logs/demo-size.md"
import re, sys
work, limit = sys.argv[1], int(sys.argv[2])
unit = {"B": 1 / 1048576, "KiB": 1 / 1024, "MiB": 1, "GiB": 1024}
rows = []
for line in open(work + "/stats.tsv"):
    name, use = line.rstrip("\n").split("\t")
    n, u = re.match(r"([\d.]+)([A-Za-z]+)", use).groups()
    rows.append((float(n) * unit[u], name))
total = sum(r[0] for r in rows)
print("# The light demo, measured on this machine\n")
print(f"- first start, with every download and build: {int(open(work + '/first.seconds').read())} seconds")
disk = [int(open(f"{work}/disk.{x}").read()) for x in ("before", "after")]
print(f"- disk space it took, build cache included: {disk[1] - disk[0]} MB")
print(f"- memory of its {len(rows)} running parts: {total:.0f} MB (limit {limit} MB)\n\n```")
print(open(work + "/df.txt").read() + "```\n\n| Part | MB |\n|---|---|")
for mb, name in sorted(rows, reverse=True):
    print(f"| {name} | {mb:.0f} |")
print("\nImages (parts of an image may be shared):\n\n```\n" + open(work + "/images.txt").read() + "```")
sys.exit(0 if len(rows) > 0 and total <= limit else 1)
PY
}

repair() {  # Task 43: the repairs, then the downloaded file answers a row on its own
  visit repair || return 1
  docker exec -i fddp-demo-repair-worker-1 python -c '
import sys
import numpy as np
import onnxruntime as ort
s = ort.InferenceSession(sys.stdin.buffer.read(), providers=["CPUExecutionProvider"])
row = {i.name: np.array([["x"]], object) if "string" in i.type else np.ones((1, 1), np.float32) for i in s.get_inputs()}
out = dict(zip([o.name for o in s.get_outputs()], s.run(None, row)))
print("the downloaded model takes", sorted(row), "and answers", {k: v.tolist() for k, v in out.items()})
sys.exit(0 if "answer" in out else 1)' < "$DEMO_WORK/model.onnx" || return 1
  # r77: onnxruntime must not report its use; quick test #16 showed this line when it did.
  if docker logs fddp-demo-repair-worker-1 2>&1 | grep telemetry_1ds; then echo "onnxruntime's usage reports are on"; return 1; fi
}

library() {  # Task 46: the Python library, installed as a customer does; it needs no other package
  rm -rf "$DEMO_WORK/library" && mkdir "$DEMO_WORK/library" && cp -a sdks/python-sdk "$DEMO_WORK/library/source" &&
  python3 -m venv "$DEMO_WORK/library/venv" && "$DEMO_WORK/library/venv/bin/pip" install -q --disable-pip-version-check "$DEMO_WORK/library/source" || return 1
  local others; others=$("$DEMO_WORK/library/venv/bin/pip" list --disable-pip-version-check --format=freeze | grep -vE '^(pip|fddp)==')
  if [ -n "$others" ]; then echo "also installed: $others"; return 1; fi
  LIBRARY_PYTHON="$DEMO_WORK/library/venv/bin/python" visit library
}

no_keys() {  # the generated keys, and those made on the Settings page, are in no output of any part, in any of the starts
  [ "$(wc -l < "$DEMO_WORK/.keys")" = 6 ] || { echo "expected 6 keys"; return 1; }
  cat "$DEMO_WORK/.keys" "$DEMO_WORK/.made-keys" 2>/dev/null > "$DEMO_WORK/.all-keys"  # demo-settings fails when it makes none
  local n hits; n=$(wc -l < "$DEMO_WORK/.all-keys"); hits=$(grep -rlFf "$DEMO_WORK/.all-keys" "$O/logs")
  if [ -n "$hits" ]; then echo "a key is in: $hits"; echo "$hits" | xargs rm -f; return 1; fi
  echo "$(ls "$O/logs/containers" | wc -l) logs of the parts hold none of the $n keys"
}

gone() {  # nothing is left behind
  docker compose -f "$FILE" --profile full down -v &&
  [ -z "$(parts -q)" ] && [ -z "$(docker volume ls -q --filter label=com.docker.compose.project=fddp-demo)" ] &&
  [ -z "$(docker network ls -q --filter label=com.docker.compose.project=fddp-demo)" ] && echo "no container, volume or network left"
}

step demo-config         config
step demo-first-start    up first 2400
step demo-running        running "$LIGHT"
step demo-signin         visit signin
step demo-model          visit model
step demo-drift          visit drift
step demo-alert          visit alert
step demo-repair         repair
step demo-create-account visit create_account
step demo-live           visit live
step demo-size           size
step demo-stop           stop first
step demo-second-start   up second 900
step demo-kept           visit kept
step demo-limits         visit limits
step demo-settings       visit settings
step demo-library        library
step demo-workspace      visit workspace
step demo-delete         visit delete_workspace
step demo-health         visit health
step demo-stop-again     stop second
step demo-full-start     up full 1500 --profile full
step demo-full-running   running "$FULL"
step demo-full           visit full
step demo-stop-full      stop full
step demo-gone           gone
step demo-no-keys        no_keys
! awk -F'\t' '$2 != 0 {bad=1} END {exit !bad}' "$O/steps.tsv"
