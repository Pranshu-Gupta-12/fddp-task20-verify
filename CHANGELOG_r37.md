# r37 changelog (2026-12-19)

Built from r36 (checkpoint `5ccf586a…5932`) by `build_r37.py`. New checkpoint
`eb4a35b9c9c7995f6c7f25e500dbc1a490bb38f96caa7cb9a92a9bc742b3f0bd`,
**565 files** (36 changed, 11 added). Package and GitHub run numbers are no
longer aligned (r36 ran as GitHub #35); runs keep their GitHub numbers.

**Why:** Task 28, backfill and reprocessing (EDD Phase 4 part 3). The owner scoped it on 2026-12-19 (decisions F1–F8, scope note §10) and said "Yes, build r37".

## Product (checkpoint)

| Area | Change |
|---|---|
| Contract | `ReprocessRequest` requires `baseline_id`, `from`, `to` (`detector_version` optional); `ReprocessJob` gains the request, progress, times, expiry, `error` and status `cancelled`; new `GET …/reprocess-jobs` (cursor pages) and `POST /v1/reprocess-jobs/{id}/cancel`; full status codes; the drift endpoint's `reprocess_job_id`. Dashboard generated client regenerated |
| `0029_backfill.sql` (new) | `reprocess_jobs` (RLS, restrictive policy for the six cut-over logins, consistency checks); `fddp_registry`: `SELECT` on `baselines`, `SELECT`/`INSERT` and column `UPDATE` (status, cancel, finish, expiry) on `reprocess_jobs`; `fddp_query`: id, tenant, version; login `fddp_backfill` (fail-closed) with seven definer functions (claim one running job per active tenant, running jobs, inputs, progress, finish, expired, mark purged) |
| `timeseries/0008_reprocess_metrics.sql` (new) | `drift_metrics_reprocess` hypertable; login `fddp_metrics_backfill` with `metrics_reprocess_replace_day` and `metrics_reprocess_purge`; `drift_metrics_reprocess_reader_v` for the reader |
| Model registry | `reprocess.go` (validation per F1/F5, handlers), `repository_reprocess_pgx.go` (create with a per-tenant advisory lock and the waiting cap, list, get, cancel, audit), routes, `REPROCESS_MAX_DAYS` / `REPROCESS_MAX_WAITING`; unit tests, a fake, an integration test on the real database |
| Audit | `reprocess_job.created`, `reprocess_job.cancelled` in the allowlist; `redaction_test.go` |
| Batch worker | `backfill_job.py` (one job-day with the job's baseline), `ReprocessJob` and `BackfillPurge` workflows, activities, the poller, `backfill-worker` and `backfill-purge` commands, the purge schedule, `BACKFILL_*` settings, the pool's default logins; `tests/test_backfill.py` |
| Query service | `reprocess_job_id` (job checked in OLTP, rows from the reprocess view); tests incl. an integration test |
| Gateway | four reprocess operations routed to the registry (OIDC only): 22 built, 17 contract-only; Envoy route; tests |
| Docs | ADR-0018 (Proposed); READMEs: root, architecture index, registry, batch worker, backfill worker, query service, gateway, audit, db-schema (approval rows "Not approved") |

## Harness (verification repository)

- `backfill-e2e.sh` (new): Temporal dev server by digest (port 17433), ingestion on 18580; the checks of T28-12.
- `db-checks.sh`: `db-0029-backfill`, `ts-0008-reprocess`; the Task 22 grant matrix adds the registry's three new grants.
- `run-acceptance.sh`: passwords for `fddp_backfill` and `fddp_metrics_backfill`, the two checks, step `backfill-e2e`.
- `checker.py` (NEEDS_STACK), `sanitize-results.py` (backfill-e2e's API keys).
- `checklists/Task_28_Backfill_reprocessing.md` (T28-01…T28-18); `Task_23` count notes (22 / 17).

## Local verification (2026-12-19)

- Before the build: the working tree started from r36 (`verify36`), checked file for file.
- Go: vet, build and tests of every module pass except the three known Windows-only failures (audit-service `syscall.Kill`; notification-service and dispatch-worker startup tests). New tests: registry `TestReprocess_*` (7), query service `TestParseDriftQuery_ReprocessJob`, `TestDrift_ReprocessJobRoutesToItsResults`; the database integration tests skip locally.
- Python (batch worker): 32 passed, 2 skipped (Temporal not installed locally); ruff clean; the Temporal modules compile.
- Dashboard: client regenerated offline, typecheck 0 errors, vitest 48/48.
- Docs lint 0 errors (63 files); links 102, 0 broken; structure 110/0; the new checklist commands (T28-01, T28-02, T28-15) pass on the new tree; the other checklist commands give the same results as on r36.
- Build: the extracted checkpoint (`verify37`) equals the working tree (565 files; tree manifest OK); package `SHA256SUMS` OK; expected inputs 3/3 OK; the old checkpoint hash appears in no file outside `inputs/`.
- **Not run locally:** SQL (both migrations), Kafka, MinIO, Temporal, `backfill-e2e`.

## Risks to watch in the run

- The SQL of `0029` and `timeseries/0008` has never run; `db-migrate-*`, `db-0029-backfill`, `ts-0008-reprocess` are its first test.
- The registry's new grants against the Task 25 restrictive policies (its integration test runs through the service login with assertions).
- The Temporal Python code paths of the backfill pool (poller, `ReprocessJob`, error details) first run in `backfill-e2e`.
- The gateway decision matrix grows to 22 operations (286 decisions).
