# r42 changelog (2026-12-19)

Built from r41 (checkpoint `bae64389…a58e`) by `build_r42.py`. New checkpoint
`c1ef35e225802ac5e0999b9bfc6deb6ad87d2003541907f65389157f90f66221`, now
**574 files** (20 changed, 2 added).

**Why:** Task 30, narrow worker logins. Owner decisions of 2026-12-19 (`FDDP_Next\WORKER_TENANT_ISOLATION_SCOPE.md`): W1 narrow each worker login to its own job (definer functions, no table privilege); W2 five logins now, the alert engine in its own ticket; W3 `fddp_app` may call the new functions so the kits stay unchanged; W4 naming and evidence. The owner said "Yes, build r42".

## Product

| File | Change |
|---|---|
| `packages/db-schema/migrations/0031_worker_functions.sql` (new) | 16 `SECURITY DEFINER` functions (router 3, dispatch 6, shared notification quarantine 1, stream 1, audit 2, baseline-stats 3), each taking the tenant from the stored rows; `REVOKE ALL` of the five logins' table and sequence privileges; fail-closed on a missing or unsafe login; a self-check that no privilege remains. `fddp_app` may execute all but the audit functions; `fddp_notification` may execute `notification_quarantine_add` |
| `apps/notification-service/router.go`, `db.go` | The router calls `router_alert_known`, `router_alert_channels`, `router_create_dispatch` (dispatch and attempt-1 outbox row in one call) and `notification_quarantine_add` |
| `workers/notification-dispatch-worker/dispatch.go`, `db.go` | Tx A and Tx B call `dispatch_lock`, `dispatch_channel`, `dispatch_fail_unsent`, `dispatch_claim`, `dispatch_record`, `dispatch_enqueue`; quarantine through `notification_quarantine_add`. A refused state change (`false`/`NULL`) is quarantined as `state_changed` |
| `workers/stream-worker/baseline_store.go` | `stream_latest_baseline`; no `SET LOCAL app.tenant_id` |
| `apps/audit-service/sink.go` | `audit_pointer_add` (OIDC actor resolved inside) and `audit_sink_quarantine_add` |
| `workers/baseline-stats-worker/.../db.py` | `baseline_stats_schema`, `baseline_stats_done`, `baseline_stats_failed`; no `set_config` |
| Tests | `TestNS56_RLSPolicies` observes RLS as `fddp_app` (`SET LOCAL ROLE`); `TestSink_TenantIsolation` expects the writer to read no pointer; `TestTask22_ServiceLoginIsNarrow` expects only `stream_latest_baseline`; `TestIntegration_QuarantinePrivileges` inserts through the function and expects direct inserts refused; `test_role_is_least_privilege` expects no column privilege |
| Docs | `ADR-0020-narrow-worker-logins.md` (Proposed), architecture index, root README, db-schema README (section and approval row "Not approved"), READMEs of the five services |

Behaviour, events, payloads and messages are unchanged.

## Harness (`fddp-task20-verify/tasks0-18`)

- `notify-e2e.sh` (new step 7i; receiver port 18780): alert engine → `alerts.triggered` → router (`fddp_notification_router`) + relay (`fddp_notification_relay`) → dispatch worker (`fddp_dispatch`) → local TLS webhook receiver, for two tenants; audit relay → sink (`fddp_audit_writer`) stores both `alert.created` pointers; channel secrets sealed as the service seals them (a stdlib Go helper); log scan for secrets, passwords and privilege errors.
- `db-checks.sh`: new `db-0031-worker-logins` (no table, column or sequence privilege; the execute matrix; probes with each password; tenant mismatch refused; transitions; fail-closed in a scratch database). `db-0022-roles`, `db-0024-grant-matrix` and `db-0024-login-probes` updated to the post-`0031` grants.
- `assertions.py`: the router, dispatch and stream logins are checked as narrowed (no table opens under `app.tenant_id`); `fddp_app` and the alert engine stay on the old path.
- `run-acceptance.sh` (the new check, step 7i, the `fddp_notification_relay` password), `checker.py` (NEEDS_STACK), `sanitize-results.py` (notify-e2e's key and secrets), `checklists/Task_30_Worker_logins.md` (T30-01…13; copy in `FDDP_Task20_Results\checklists\`).

## Local verification (2026-12-19)

- Before the build: the working tree equalled the r41 checkpoint (`verify41`) file for file.
- `go vet` clean for the notification service, dispatch worker, stream worker, audit service (with its Linux-only `integration_test.go` set aside for the Windows vet) and `packages/audit`; `gofmt` clean; unit tests pass except the known Windows-only startup tests; database tests skip (no PostgreSQL locally).
- Python: `ruff` clean; the changed files parse. **The baseline-stats tests were not run locally:** the scratchpad's pytest install has lost files. They run in CI (`python-projects`).
- Docs lint 0 errors (64 files); links 108, 0 broken; structure 110 passed; the 29 static checklist commands pass (T30-01 and T30-11 newly).
- Build: the extracted checkpoint (`verify42`) equals the working tree (574 files; tree manifest OK); package `SHA256SUMS` OK; expected inputs 3/3 OK; the old checkpoint hash appears in no file outside `inputs/`.
- **Not run locally:** SQL (`0031` has never been applied), Kafka, MinIO, `notify-e2e`, the Task 20 kits.

## Risks

- `0031` and every database check run for the first time in CI.
- The dispatch worker's claim and record path is what Task 20 run B exercises (claims, crash re-send, 429 retry, broker outage); a mistake there shows as an NS-8x failure.
- `notify-e2e` is new: it relies on the alert engine's concept loop (Task 29), the notification relay creating `notifications.dispatch`, and a self-signed receiver trusted through `SSL_CERT_FILE`.

## Expected in the run

416 + 13 = 429 rows: Tasks 0–29 as in run #41 (416 rows, 0 FAIL) plus 13 Task 30 rows (T30-12 and T30-13 REVIEW, T30-01 PASS + REVIEW).
