# r29 changelog (2026-12-15)

Built from r28 (checkpoint `81b25fd8…a15d`) by `build_r29.py`. New checkpoint
`c538c01390cb87d43e2f1aa8033fbf14c709f11557bfe21225122d6eed0d6a56`,
**537 files** (16 changed, 20 added). The kits are unchanged.

**Why:** Task 26, batch reconciliation (EDD Phase 4, part 1). The owner's decisions B1–B4 and B8 of 2026-12-15 are in `FDDP_Next\P4_BATCH_CONCEPT_DRIFT_SCOPE.md` §5, the build plan is §6. The owner said "Yes, build r29".

## Product

| Area | Change |
|---|---|
| `workers/batch-worker` (new, Python) | **Temporal workflows:** `NightlyBatch` (schedule `fddp-batch-nightly`, 02:00 UTC; yesterday's targets, one `TenantDay` child each, a tenant's days one after the other), `TenantDay` (workflow ID `batch/<tenant>/<version>/<day>`; retries with backoff, none on invalid data), `Purge` (schedule `fddp-batch-purge`, 03:30 UTC).<br>**Computation:** reads `tenant_id=<t>/date=<d>/` Parquet (`occurred_at` as integer ns), de-duplicates by partition and offset, groups 5-min, 1 h and 1 d windows with the stream worker's rules (value kinds, unsupported kinds dropped, mixed kinds excluded), runs each window through the frozen drift engine exactly as the stream's bridge (`compute(..., DetectorConfig())`, `ok` rows of the four stored metrics, `sample_count` = window count), writes batch 5-min rows and rollups in one transaction.<br>**CLI:** `python -m batch_worker worker \| run-day \| nightly \| purge`. Unit tests (windows, engine rules, the tenant-day job, configuration). |
| `0027_batch_worker.sql` (new) | Login `fddp_batch` (fail-closed); `SELECT` on five `baselines` columns; `list_batch_targets()` (definer: active tenants' model versions with a ready baseline). |
| `timeseries/0006_batch_rollups.sql` (new) | Login `fddp_metrics_batch` (no table privilege); hypertable `drift_metrics_rollups` (`1h`/`1d`, RLS); definer functions `metrics_batch_upsert`, `metrics_rollup_upsert` (tenant-checked), `metrics_purge` (horizons ≥ 7 / ≥ 30 days); reader view `drift_metrics_rollups_reader_v` (verified tenant, Task 25 pattern). |
| `apps/query-service` | `resolution` (`5m` default, `1h`, `1d`) on the drift endpoint: `5m` as before, the others read the rollups view (`QueryRollups`, `computed_by` `batch`); invalid values are 400 before any database call. Tests: validation, routing, the rollups view on the real database. |
| Contract and dashboard | `openapi.yaml`: the `resolution` parameter and description. The dashboard's generated client regenerated offline with the same `@hey-api/openapi-ts` 0.99.0 (it reproduces r28's committed client byte for byte from r28's contract); the UI is unchanged. |
| `tools/verify-structure.sh`, `.github/workflows/python.yml` | The batch worker's `pyproject.toml` is an authorized Python manifest; the Python workflow covers it. |
| Docs | **New** ADR-0016 (Proposed); the batch-worker README (replaces the scaffold; "Go" → Python); db-schema README (`0027`, `ts/0006`: not approved); query-service README (`resolution`); architecture index; root README (Task 26 "Pending verification"; Task 27 onward). |

## Harness (repository, outside the package)

- **`batch-e2e.sh` (new):** the Temporal CLI image `temporalio/temporal:1.10.2@sha256:ab03d4a3…ac00` as a dev server; two tenants' predictions through the real ingestion-service (as `fddp_app`), archival-worker and stream-worker; then the batch worker: schedules registered; `TenantDay` per day; **batch equals stream** for every window; rollups equal a separate direct computation; re-run unchanged; no cross-tenant write; the reader sees rollups only through the view with a verified tenant; `NightlyBatch` with no failed target; the purge at 14 / 90 days on seeded old rows.
- **`db-checks.sh`:** `db-0027-batch-role` and `ts-0006-batch` (roles, grants, definer functions, tenant checks, purge bounds, view-only reader, fail-closed).
- **`run-acceptance.sh`:** the two new logins' passwords; the batch worker in the venv (`temporalio` from PyPI) and in `python-projects`; the new steps. **`checker.py`**, **`sanitize-results.py`** (batch-e2e's API keys) updated.
- **`checklists/Task_26_Batch_reconciliation.md` (new):** T26-01…T26-16 (lint 0 errors).

## Pins

- `temporalio==1.38.0` (Python ≥ 3.11; a manylinux x86_64 wheel listed on PyPI — read from a summary of the PyPI page, so the first CI install confirms it).
- `temporalio/temporal:1.10.2@sha256:ab03d4a30532dab7c630599232e4c85b860e8bc874e0d3cb839855d7c373ac00` (read verbatim from Docker Hub's tag data; the CLI is the entry point).

## Local verification (2026-12-15)

- Batch worker: 11 unit tests pass, 1 skipped (the Temporal import test; `temporalio` is not installed locally); ruff clean.
- Query service: vet, build and tests pass (the rollups integration test skips without a database).
- Docs lint 0 errors (60 files); links 94, 0 broken; structure 110 passed, 0 failed; checklist lint 0 errors; harness `bash -n` and Python parse OK; no carriage return in any file.
- Build: the extracted checkpoint equals the working tree (537 files; tree manifest OK); package `SHA256SUMS` OK; expected inputs 3/3 OK; the old checkpoint hash appears in no file outside `inputs/`.
- **Not run locally:** any SQL, Temporal (server and SDK), MinIO and Kafka. `0027`, `timeseries/0006`, the workflows and `batch-e2e` run first in run #29.

## Expected in run #29 (first run: CI-only issues likely)

- Task 20 and Task 21 Tier R as before (the kits apply `0027` and `timeseries/0006` to their own databases and use neither).
- Tasks 0–25 rows as in run #28; Task 26 adds 16 rows.
- Likely issues: the `temporalio` pin or API details (`ScheduleActionStartWorkflow`, `execute_workflow` arguments); the dev server's flags; stream/batch parity details; the purge's effect on the shared dev database's old rows.
