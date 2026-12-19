# r38 changelog (2026-12-19)

**Harness only.** The package and its checkpoint are r37's, unchanged
(`eb4a35b9c9c7995f6c7f25e500dbc1a490bb38f96caa7cb9a92a9bc742b3f0bd`, 565 files).

**Why:** GitHub run #36 (r37, REVIEW_PACK section AT) failed only `backfill-e2e`
(T28-12): `run-acceptance.sh` exports `POSTGRES_USER=fddp_app` and
`TIMESCALE_USER=fddp_metrics_app` for every step, so the backfill pool, started
without those variables, connected as `fddp_app` with the backfill password and
the script's login check stopped the step before any job ran. The owner said
"Yes, make r38".

| File | Change |
|---|---|
| `tasks0-18/backfill-e2e.sh` | The pool's environment sets `POSTGRES_USER=fddp_backfill` and `TIMESCALE_USER=fddp_metrics_backfill` explicitly, as `batch-e2e` and `concept-e2e` set theirs |

## Local verification

`bash -n` on the script; every other variable the harness exports globally
(`POSTGRES_HOST`/`PORT`/`DB`, `TIMESCALE_HOST`/`PORT`/`DB`, Redis) equals the
pool's defaults.

## Expected in the next run

The same as run #36 for every other row (Tasks 0–27 as in run #35; T28 rows
other than T28-12 PASS), and `backfill-e2e` running past the login check to its
job checks for the first time.
