# r27 changelog (2026-12-14)

Built from r26 (checkpoint `bfa2d586…e176`) by `build_r27.py`. New checkpoint
`7578ef6bfa0a2802f5edbad0b2daf821e86f396c3aa33f047ea4526e83985947`,
**517 files** (6 changed, 1 added). The kits are unchanged.

**Why:** the fixes for run #26 (REVIEW_PACK.md section AI). The owner said "Yes, build r27".

## Product (checkpoint)

| File | Change | Run #26 cause |
|---|---|---|
| `packages/auth-middleware/tenant_assertion.go` | `BeginTx`'s test-only check reads the catalog (`pg_proc` with `has_schema_privilege` and `has_function_privilege`): a database without the verifier, or a login that may not call it (`fddp_app`), keeps the old path. A gateway assertion is never skipped. | 2: `permission denied for schema fddp_auth` in five tests run as `fddp_app` (`to_regprocedure` raised) |
| `packages/db-schema/timeseries/0005_tenant_assertions.sql` | No restrictive policy on the `drift_metrics` hypertable (the reader has no privilege on it; the view filters). Still not approved, so the file may change. | 3: XX000 `variable not found in subplan target list` on UPDATE planning (TimescaleDB) |
| `apps/query-service/integration_test.go` | D-2: a write through `drift_metrics_reader_v` must fail with any error (TimescaleDB may refuse it in the planner rather than with 42501). D-4b: after the runner (now through `timeseries/0005`) the reader has no grant on `drift_metrics`. | 3, 4 |
| `apps/notification-service/migration_test.go`, `helpers_test.go` | NS-56 observes the tenant_isolation policies through the router's login; the outage proxy's pool (router tests NS-29, NS-63) uses the router's login. | 5: both read as `fddp_notification` with a self-set tenant, which `0026` now refuses (T2) |
| `workers/alert-engine/integration_test.go`, `r25_assertion_test.go` (new) | AE-39 and AE-61 run Task 18's statements as `fddp_alert_rules` with an assertion minted from `TEST_ASSERTION_KEY` (the key is loaded into the scratch database first); AE-61 now also checks that the DELETE took effect. | 6: the DELETE as the cut-over login deleted nothing (T2); AE-61 had passed only because its writes touched no row |

## Harness (repository, outside the package)

- **`assertions.py`:** the fixtures use an email channel (a verified Slack channel needs a stored secret since `0023`: run #26 cause 1, SQLSTATE 23514). A write through the reader view must be refused (any error) and leave the row unchanged.

## Not changed

- The sanitizer's excuse list. In run #26 the known `password=hunter2` fixture also appeared in `logs/race-apps_baseline-service.log` only because that package failed; with it passing, the race log holds no test output.

## Local verification (2026-12-14)

- `gofmt` clean; vet and tests pass for auth-middleware, query, alert-engine, the gateway and the four other request-path services; the notification service's only failure is its Windows-only startup test (as in r26).
- No carriage return in any of the 517 files or the harness.
- Build: the extracted checkpoint equals the working tree (517 files; tree manifest OK); package `SHA256SUMS` OK; expected inputs 3/3 OK; the old checkpoint hash appears in no file outside `inputs/`.
- **Not run locally:** any SQL. `db-assertions` runs past its fixtures for the first time in run #27.

## Expected in run #27

- Task 20 and Task 21 Tier R as in run #26 (PASS).
- 348 rows; the 17 Tasks 0–24 rows that failed in run #26 PASS again; T25-07…T25-11 and T25-13 decided by `db-assertions` and the Go suites.
- The Tasks 0–18 sanitizer report flags nothing.
