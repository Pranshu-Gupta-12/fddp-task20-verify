# r68 changelog (2026-12-23)

Harness only; package and checkpoint stay r67 (`a4e6d16c…617d`).

**Why:** quick test #9 (run 51402998986, r67) failed in `rolling-regression-e2e`: the script started the baseline-stats worker with `STATS_POLL_INTERVAL=1`, and the worker refuses a duration without a unit. It never ran, so the first window was not computed. The product code is not involved.

**Fix:** `STATS_POLL_INTERVAL=1s`. What the step runs and checks is unchanged. The step's settings for this worker now load in the worker's own configuration parser (checked locally).

Quick test #9 did show that migrations `0040` and `timeseries/0009` apply on the real databases, that the gateway takes a rolling baseline, a regression target and the two rules, and that the nightly batch marks the baseline due.

## Expected in the next run

Quick test `rolling-regression-e2e`: the steps after "batch worker running" run for the first time. Full run as r67: 569 rows, 0 FAIL.
