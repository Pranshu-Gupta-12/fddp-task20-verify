#!/usr/bin/env bash
# wait-for-job.sh <job-name> <max-seconds>
# Waits until another job of this workflow run has completed (passed or failed).
# If it has not by then, exits 1: the job goes red, and the checklist rows that
# need its results are evaluated without them (never as PASS).
set -uo pipefail
JOB="${1:?job name}"; MAX="${2:?max seconds}"
deadline=$((SECONDS + MAX))
while :; do
  s=$(gh api "repos/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID/jobs?per_page=100" \
        --jq ".jobs[] | select(.name == \"$JOB\") | .status + \" \" + (.conclusion // \"\")" 2>/dev/null) || s=unknown
  case "$s" in completed*) echo "job $JOB: $s"; exit 0 ;; esac
  [ $SECONDS -ge $deadline ] && { echo "job $JOB not completed after ${MAX}s (last status: ${s:-none})"; exit 1; }
  sleep "${WAIT_INTERVAL:-15}"
done
