# r16 changelog (2026-12-12)

Built from r15 (checkpoint `3076d367…9cc6f`) by `build_r16.py`. New checkpoint
`1d57a0f420150cd8f0d3b660f5f0a0a6cc486537bd91ee7534e280794d0274f0`,
**478 files** (55 changed, 10 added, 0 removed).

**Task 22 — database hardening H-1** (owner decisions H1–H5, 2026-12-12;
`Downloads\FDDP_Next\H1_DB_HARDENING_SCOPE.md`; ADR-0012). Gateway-independent
part of ADR-0005 (candidate A chosen, after the API Gateway; decision N-1).

## Product

| Area | Change |
|---|---|
| `packages/db-schema/migrations/0024_per_service_roles.sql` (new) | Nine logins (`fddp_registry`, `fddp_ingestion`, `fddp_baseline`, `fddp_query`, `fddp_alert_rules`, `fddp_notification`, `fddp_alert_engine`, `fddp_dispatch`, `fddp_stream`), no password, fail-closed role checks; exactly the grants each service's code uses (ADR-0012 grant matrix); parallel outbox/quarantine policies for the new logins; `UPDATE (tenant_id)` only where a service just locks `model_versions` rows. Additive: 0001–0023 untouched; `fddp_app` unchanged (H2) |
| `packages/db-schema/timeseries/0004_metrics_write_function.sql` (new) | `metrics_stream_window_exists`, `metrics_stream_window_rows`, `metrics_stream_upsert` (`SECURITY DEFINER`, pinned `search_path`, refuse a missing or foreign tenant with 42501); `fddp_metrics_app` loses every privilege on `drift_metrics` and existing chunks, keeps EXECUTE |
| Services (9) | Default `POSTGRES_USER` = the service's own login; comments updated |
| `workers/stream-worker/metrics_writer.go` | The three statements call the functions (same parameters and results) |
| Tests | `r22_service_login_test.go` in the five API services and the stream worker (`servicePool` / `serviceOLTPPool`: the code under test logs in as `POSTGRES_SERVICE_USER`; fixtures keep `POSTGRES_USER`; `TestTask22_ServiceLoginIsNarrow`); `r22_metrics_privileges_test.go` (no chunk privilege incl. a new chunk, direct chunk access refused, tenant checks, batched-write timing); stream-worker and query-service tests read/seed `drift_metrics` as the TSDB owner; `TestMetricsWriter_SchemaFromMigration0001` asserts the new privileges; two config-default tests |
| Docs | ADR-0012 (new); ADR-0005 decision note; ADR-0003 note; architecture index; db-schema README (0024 section, timeseries 0004, Deployment approval rows **not approved**, TimescaleDB file list); root README; nine service READMEs and the audit-service README |

## Package

Checkpoint hash re-pinned; tree manifest; `SHA256SUMS`; r16 note in
`PACKAGE_MANIFEST.md`. No kit change: the Task 19/20 and audit kits pass
`POSTGRES_USER=fddp_app` explicitly (checked), and the Task 19 kit runs the
real stream-worker binary, so AE-55 also exercises the write functions.

## Harness

- `db-checks.sh`: `db-0024-roles`, `db-0024-grant-matrix` (exact matrix incl. columns, functions, `fddp_app` unchanged), `db-0024-login-probes`, `db-0024-fail-closed` (unsafe pre-existing role stops 0024 with no change; scratch database; attribute restored), `ts-0004-writer`.
- `run-acceptance.sh`: passwords for the nine logins; the Task 22 checks after `harness-roles`; per-module logins (`POSTGRES_SERVICE_*` for app-seeded suites, `POSTGRES_USER` for owner-seeded suites, `TIMESCALE_OWNER_PASSWORD` for the stream worker).
- `e2e-chain.sh`: ingestion, baseline insert and stream worker as their own logins.
- `checker.py`: the new steps need the stack. `checklists/Task_22_DB_hardening.md` (T22-01…T22-14; copy in `FDDP_Task20_Results\checklists\`; lint 0 errors).

## Local verification (2026-12-12)

- gofmt 0; vet/build/test-compile all 15 modules OK except `apps/audit-service`
  (known Windows-only `syscall.Kill`).
- Non-database tests of the changed modules: ingestion 43, baseline 20,
  alert-rule 26, registry 21, query 26, stream-worker 57, alert-engine 16 PASS,
  0 FAIL (database tests skip locally).
- Docs lint 0 errors; links 78 / 0 broken; structure 108 / 0; checklist lint 0
  errors; `bash -n` on the harness scripts.
- Build: extracted ZIP == working tree; tree manifest 478/478; package
  SHA256SUMS OK; old checkpoint hash in no file outside `inputs/`.

**Not verifiable locally (no Docker):** the migrations themselves, every
database test, the new harness checks and the end-to-end chain. First
evidence = the next run.

## Expected in the next run

Task 20 unchanged (NS-86, AE-55 PASS, AE-79 23/0; Task 21 Tier R PASS).
Tasks 0–21 rows as before; Task 22 rows PASS except T22-01, T22-11, T22-13
(+ REVIEW) and T22-14 (REVIEW).
