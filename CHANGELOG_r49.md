# r49 changelog (2026-12-21)

**Harness only** (`tasks0-18/e2e-chain.sh`). The package and checkpoint stay r48's (`615dc95b…c816`, 586 files). No code, SQL, docs or kit change.

**Why:** run #49 (r48) failed only `e2e-baseline-chain` (11 rows; REVIEW_PACK section BJ) at "baseline A not ready". The step ran the baseline-stats worker once (`--once`); one pass handles at most 20 pending baselines, oldest first, and earlier steps' tests leave pending baselines in the shared database (r48's new baseline-list test added four). The pass logged `ready=0 failed=20` and never reached baseline A. The owner said "Yes, make r49".

| Change | Detail |
|---|---|
| Stats worker | Runs `--once` passes (at most 10) until baselines A and B are no longer `pending`; the log keeps every pass and the number of passes is printed. The checks after it are unchanged |

## Local verification (2026-12-21)

- `bash -n` OK. Not run locally (no Docker, Kafka, MinIO or PostgreSQL here).

## Expected in the next run

455 rows, 0 FAIL: T32-01 PASS + REVIEW, T32-02…T32-11 PASS, T32-12/T32-13 REVIEW; `e2e-baseline-chain` PASS; Task 20 and SP-38 PASS.
