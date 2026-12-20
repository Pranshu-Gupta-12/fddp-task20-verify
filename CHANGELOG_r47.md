# r47 changelog (2026-12-20)

**Harness only** (`tasks0-18/backfill-e2e.sh`). The package and checkpoint stay r46's (`e29e3c12…79bd`, 577 files). No code, SQL, docs or kit change.

**Why:** run #47 (r46) failed only `backfill-e2e` (T28-12, T29-11, T30-10, T31-10; REVIEW_PACK section BH) at "a tenant's second job started before its first finished". That check compared the second job's `started_at` with the first job's `finished_at`; migration `0029` sets both with `now()`, the start time of each transaction, so a claim that can only succeed after the finish committed can still record an earlier time. The owner chose to fix the test ("a) Fix the test").

| Change | Detail |
|---|---|
| Sampling | Each 0.1 s sample (was 0.5 s) is one statement, so one snapshot: the most running jobs of one tenant, the second jobs (J2, J5) that have left `pending` while their tenant's first job (J1, J4) is still pending or running, and the jobs not yet finished |
| New failure | "a tenant's second job left 'pending' while its first was still pending or running" (any sample) |
| Kept | "a tenant had N running jobs at once" (any sample) |
| Replaced | `started_at(second) >= finished_at(first)` by `started_at(second) > started_at(first)` ("a tenant's second job was claimed before its first"): claims are separate transactions in sequence, so their `now()` values are ordered |

## Local verification (2026-12-20)

- `bash -n` OK; the sample parsing checked with psql-style `a|b|c` output.
- Not run locally: the script itself (no Docker, Kafka, PostgreSQL or Temporal here); its SQL runs for the first time in CI.

## Expected in the next run

The same as run #46: 442 rows, 0 FAIL; `backfill-e2e` PASS; Task 20 and SP-38 PASS. A green run on this commit is the r46 confirming run.
