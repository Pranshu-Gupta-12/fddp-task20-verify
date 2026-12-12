# Task 22 — Database hardening H-1 (per-service logins, drift-metrics write functions)

Source: `Downloads\FDDP_Next\H1_DB_HARDENING_SCOPE.md` (owner decisions H1–H5, 2026-12-12) and ADR-0012. Parts P1 (one database login per service, migration `0024`) and P2 (the stream worker reaches `drift_metrics` only through `SECURITY DEFINER` functions, TimescaleDB migration `0004`). Not in scope: the caller-settable tenant identity (ADR-0005 candidate A, after the API Gateway), the reader view (P3) and operational controls (P4, Deployment).

Suites whose fixtures are written through the app pool keep `POSTGRES_USER=fddp_app` (the unchanged legacy login, decision H2) and run the code under test as `POSTGRES_SERVICE_USER`; suites that seed as the owner run entirely as the service login (harness `module_env`).

| ID | Requirement | Check | Needs | Source |
|---|---|---|---|---|
| T22-01 | ADR-0012 records the design, the grant matrix and its limits; ADR-0005 notes candidate A and H-1 | `cmd:test -f docs/architecture/ADR-0012-per-service-db-logins.md && grep -q 'Task 22' docs/architecture/ADR-0005-tenant-identity-hardening-proposal.md`; `review` | — | H5 |
| T22-02 | Migration `0024` applies with all others; a re-run applies nothing | `job:db-migrate-all`; `job:db-migrate-rerun` | PG | H4 |
| T22-03 | The nine service logins exist, can log in, have no unsafe attribute, belong to no role and own nothing | `job:db-0024-roles` | PG | P1 |
| T22-04 | Each login has exactly the grants of the ADR-0012 matrix (tables, columns, sequences, functions); `fddp_app` is unchanged | `job:db-0024-grant-matrix` | PG | P1, H2 |
| T22-05 | Each login logs in, is refused on tables it must not touch, and reads its own main table under a tenant | `job:db-0024-login-probes` | PG | H4 |
| T22-06 | An existing login with an unsafe attribute stops `0024` before any change | `job:db-0024-fail-closed` | PG | H4 |
| T22-07 | The API services' and the stream worker's own code runs as their narrow login | `go:apps/model-registry-service:TestTask22_ServiceLoginIsNarrow`; `go:apps/ingestion-service:TestTask22_ServiceLoginIsNarrow`; `go:apps/baseline-service:TestTask22_ServiceLoginIsNarrow`; `go:apps/query-service:TestTask22_ServiceLoginIsNarrow`; `go:apps/alert-rule-service:TestTask22_ServiceLoginIsNarrow`; `go:workers/stream-worker:TestTask22_ServiceLoginIsNarrow` | PG | H4 |
| T22-08 | Every existing suite passes with the services on their own logins | `job:go-all-modules`; `job:python-projects`; `job:web-dashboard` | PG TS RD | H4 |
| T22-09 | The metrics writer has no privilege on `drift_metrics` or any chunk (including one created after `0004`); only EXECUTE on the three functions | `job:ts-0004-writer`; `go:workers/stream-worker:TestTask22_WriterHasNoChunkPrivilege`; `go:workers/stream-worker:TestTask22_DirectChunkAccessRefused`; `go:workers/stream-worker:TestMetricsWriter_SchemaFromMigration0001` | TS | P2 |
| T22-10 | The functions refuse a missing tenant and a tenant other than the transaction's; writes stay correct and idempotent | `go:workers/stream-worker:TestTask22_FunctionsRequireTheTransactionTenant`; `go:workers/stream-worker:TestMetricsWriter_WriteR2AndUpsert`; `go:workers/stream-worker:TestMetricsWriter_ReadWindowReturnsStoredRowsUnderTenant`; `go:workers/stream-worker:TestMetricsWriter_FailureLeavesNoPartialRows` | TS | P2 |
| T22-11 | The cost of a batched window write through the function is measured | `go:workers/stream-worker:TestTask22_BatchedWriteTiming`; `review` | TS | H4 |
| T22-12 | The end-to-end chain (real ingestion, archival, baseline, stats and stream workers) runs with every service on its own login | `job:e2e-baseline-chain` | PG TS KF S3 RD | H4 |
| T22-13 | Deployment approval of `0024` and TimescaleDB `0004` (recorded as not approved until the owner decides) | `cmd:grep -q '0024_per_service_roles.sql' packages/db-schema/README.md`; `review` | — | H5 |
| T22-14 | The owner approves Task 22 completion | `review` | — | H5 |
