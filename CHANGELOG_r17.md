# r17 changelog (2026-12-12)

Built from r16 (checkpoint `1d57a0f4…4f0`) by `build_r17.py`. New checkpoint
`4b7294790553d48cd82a661eb1723710de9fd043484a65e721e2b4e7c89fd392`,
**478 files** (8 changed, 0 added, 0 removed).

**Why:** run #16 (r16) failed with 12 FAIL and 5 NOT RUN rows. There were five
causes (REVIEW_PACK section V). One was a product gap in migration 0024; four
were mistakes in the Task 22 tests or harness.

## Product

| Area | Change |
|---|---|
| `packages/db-schema/migrations/0024_per_service_roles.sql` | `GRANT UPDATE (tenant_id) ON alert_rules TO fddp_alert_engine`. The evaluator locks rules `FOR NO KEY UPDATE OF r`, and a row lock needs UPDATE on at least one column. As with `model_versions`, the tenant policy limits this to a no-op change. A re-check of every row lock in the nine services found no other gap. 0024 is not approved for deployment and was never deployed, so it is edited in place. |
| `docs/architecture/ADR-0012-per-service-db-logins.md` | The `fddp_alert_engine` matrix row now has `alert_rules SELECT, UPDATE (tenant_id) *`; the footnote names `FOR NO KEY UPDATE`. |
| `packages/db-schema/README.md` | The lock-only sentence names both cases. |

## Tests (in the checkpoint)

- **`workers/stream-worker/db_helpers_test.go`:** the TimescaleDB probe checks that `metrics_stream_upsert` exists (`has_function_privilege`). The r16 probe called a function with no tenant. The function refused, as designed, and every TimescaleDB test was skipped as "not migrated".
- **`apps/notification-service`:** a new `applyFrom` helper. `TestSP14_CredentialLessChannelNeverRouted` now applies the migrations after 0023 as well, because it runs the router as `fddp_notification`, which has no grants without 0024.
- **`workers/alert-engine`:** a new `rulesCreds` / `rulesPool` helper for the Alert Rule Service's login (`fddp_alert_rules`; its password defaults to the harness value, like `relayCreds`). Two tests imitate the Alert Rule Service's own statements and now use it:
  - `TestMigration0019_RuleDeleteCascadeAndTask18Semantics`: the DELETE;
  - `TestRepo_RuleLockVersusTask18Writes`: the PATCH and DELETE.

  Both ran through the evaluator's login, which cannot write rules.

## Harness

- **`tasks0-18/db-checks.sh` `db-0024-grant-matrix`:**
  - The `fddp_app`-unchanged assertion now matches the real baseline: S/I/U/D on all 11 tables (migration 0013), except that `audit_log_pointers` is SELECT only (0017 revoked the writes). In r16 the check expected writes there.
  - A new column check: `fddp_alert_engine` may UPDATE only `tenant_id` on `alert_rules`.

## Package

Checkpoint hash re-pinned; tree manifest; `SHA256SUMS`; r17 note in
`PACKAGE_MANIFEST.md`. No kit change.

## Local verification (2026-12-12)

- `gofmt` clean, `go vet` and test compile OK for notification-service, alert-engine and stream-worker.
- Non-database tests pass for alert-engine and stream-worker; database tests skip locally.
- `bash -n db-checks.sh` passes.
- Build:
  - the extracted checkpoint equals the working tree;
  - package `SHA256SUMS` OK (27 files);
  - the old checkpoint hash appears in no file outside `inputs/`.

**Not verifiable locally (no Docker):** the grant itself and every database test. The first evidence will be the next run.

## Expected in the next run

- **Task 20 unchanged:** NS-86 and AE-55 PASS; AE-79 23/0; Task 21 Tier R PASS.
- **Tasks 0–22:** the 12 FAIL and 5 NOT RUN rows of run #16 PASS.
- **Task 22 owner items stay open:** T22-01, T22-11 and T22-13 show PASS + REVIEW; T22-14 shows REVIEW.
