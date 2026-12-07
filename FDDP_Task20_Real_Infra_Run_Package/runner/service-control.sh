#!/usr/bin/env bash
#
# service-control.sh <stop|start> <kafka|minio>
#
# Runs INSIDE the fddp-task20-runner container. The verification kits call it
# through their documented hooks (KAFKA_STOP_CMD / KAFKA_START_CMD and, for
# AE-79, MINIO_STOP_CMD / MINIO_START_CMD) when a scenario needs a real
# broker or object-store outage.
#
# The runner container has NO access to Docker. Instead this script drops a
# request file into $AE19_SIGNALS (variable names kept from Task 19; /ns20/signals
# in this package) and waits. run-task20-verification.sh / .ps1, running on the
# host, polls for requests, checks them against the same allowlist below, runs
# "docker stop|start fddp-<service>" on the disposable fddp-ae20 / fddp-ns20
# stack only, and writes back the exit code.
#
# Exit codes: the docker command's exit code; 64 = request refused (not on
# the allowlist); 75 = no answer before the timeout (the launcher is not
# running, so the outage did not happen and the scenario will FAIL).
set -u
SIG="${AE19_SIGNALS:-/ae19/signals}"
TIMEOUT="${AE19_SIGNAL_TIMEOUT:-240}"
LOG="${AE19_OUT:-/ae19/out}/service-control.log"

case "${1:-}:${2:-}" in
  stop:kafka | start:kafka | stop:minio | start:minio) ;;
  *) echo "[service-control] refused: '$*' (allowed: stop|start kafka|minio)" >&2; exit 64 ;;
esac

id="$(date +%s%N)-$$"
printf '%s %s\n' "$1" "$2" > "$SIG/$id.tmp" && mv "$SIG/$id.tmp" "$SIG/$id.req"
echo "[$(date -u +%FT%TZ)] request $id: $1 $2" >> "$LOG"
echo "[service-control] requested '$1 $2' (id $id); waiting for the launcher on the host" >&2

for _ in $(seq "$TIMEOUT"); do
  if [ -f "$SIG/$id.done" ]; then
    rc="$(tr -dc '0-9' < "$SIG/$id.done")"
    rc="${rc:-70}"
    echo "[$(date -u +%FT%TZ)] request $id: $1 $2 -> exit $rc" >> "$LOG"
    echo "[service-control] '$1 $2' finished with exit code $rc" >&2
    exit "$rc"
  fi
  sleep 1
done

echo "[$(date -u +%FT%TZ)] request $id: $1 $2 -> TIMEOUT after ${TIMEOUT}s" >> "$LOG"
echo "[service-control] no answer after ${TIMEOUT}s: is run-task19-verification.ps1 still running on the host?" >&2
exit 75
