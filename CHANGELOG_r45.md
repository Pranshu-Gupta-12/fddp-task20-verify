# r45 changelog (2026-12-20)

Built from r44 (checkpoint `56527399…8ebc`) by `build_r45.py`. New checkpoint
`d1d009914e2cb52d9150d183a2d3634555f522caa8dcb785f97d7ef459afb60c`, now
**577 files** (13 changed, 3 added).

**Why:** Task 31, narrow the alert engine login. Owner decisions of 2026-12-20 (`FDDP_Next\ALERT_ENGINE_NARROWING_SCOPE.md`): A1 one definer function per evaluation step; A2 the engine's own audit function; A3 naming and evidence as proposed, with the recorded correction that `fddp_app` also gets the audit function (the kits run the engine as `fddp_app`). The owner said "Yes, build r45".

## Product

| File | Change |
|---|---|
| `packages/db-schema/migrations/0032_alert_engine_functions.sql` (new) | 10 `SECURITY DEFINER` functions (`alert_engine_rules`, `_states`, `_lock_open`, `_alert_new`, `_alert_evidence`, `_alert_reminder`, `_state_upsert`, `_outbox_add`, `_audit_add`, `_quarantine_add`), each taking the tenant from the stored rule or alert; errors as the replaced statements raised them (23503, 23505, 23514), 42501 for an alert that is not open and an audit record that is not the engine's; `EXECUTE` for `fddp_alert_engine` and `fddp_app`; `REVOKE ALL` of the engine login's table and sequence privileges; fail-closed on a missing or unsafe login; a self-check that no privilege remains |
| `workers/alert-engine/repository_pgx.go` | No `SET LOCAL app.tenant_id`; each step calls its function in the same transaction; the crash hooks are unchanged; new `engineAudit` (an `audit.Writer`) validates through `audit.Recorder.Prepare` and writes through `alert_engine_audit_add` (a 42501 refusal is `ErrTenantMismatch`, anything else `ErrWrite`) |
| `workers/alert-engine/main.go` | Uses `engineAudit` |
| `packages/audit/audit.go`, `README.md` | `Recorder.Prepare` and `Prepared`: every check `Record` makes before SQL, no SQL; `Record` unchanged |
| Tests | New `r31_narrowed_login_test.go` (`TestR31_*`, only as `fddp_alert_engine`): no direct access; tenant from stored rows; audit and open-alert refusals. The three 0019-design tests that use the engine login's table access stop before `0032`; `TestRepo_ClassificationOfRealDatabaseErrors` takes its real errors from the functions; the stores use `engineAudit` |
| Docs | `ADR-0021-narrow-alert-engine-login.md` (Proposed), architecture index, root README, db-schema README (section and approval row "Not approved"), alert-engine README |

Behaviour, events, payloads and audit records are unchanged.

## Harness (`fddp-task20-verify/tasks0-18`)

- `db-checks.sh`: new `db-0032-alert-engine-login` (no table, column or sequence privilege; the execute matrix; probes with the engine's password: direct access refused under `app.tenant_id`, rules only for their tenant, writes carry the rule's tenant, audit refusals and fixed actor, open alerts only, idempotent quarantine; fail-closed in a scratch database). `db-0024-grant-matrix` and `db-0024-login-probes` updated to the post-`0032` grants.
- `assertions.py`: the alert engine moves to the narrowed list (no table opens under `app.tenant_id`); `fddp_app` is the only old-path login.
- `run-acceptance.sh` (the new check), `checker.py` (NEEDS_STACK), `checklists/Task_31_Alert_engine_login.md` (T31-01…13; copy in `FDDP_Task20_Results\checklists\`).

## Local verification (2026-12-20)

- Before the build: the working tree equalled the r44 checkpoint (`verify44`) file for file.
- The scratchpad's Go toolchain had lost files (it could no longer compile for Windows or Linux). A clean copy was extracted from the saved `go1.24.7` archive (`tools/go-fresh`); nothing was downloaded.
- `go build` and `go vet` clean for the alert engine and `packages/audit`, on Windows and for `GOOS=linux`; `go vet` (Linux) clean for the five other modules that use `packages/audit`; `gofmt` clean; unit tests pass; database tests skip (no PostgreSQL locally).
- Docs lint 0 errors (65 files); links 111, 0 broken; structure 110 passed; the 31 static checklist commands pass (T31-01 and T31-11 newly).
- Build: the extracted checkpoint (`verify45`) equals the working tree (577 files; tree manifest OK); package `SHA256SUMS` OK; expected inputs 3/3 OK; the old checkpoint hash appears in no package file.
- **Not run locally:** SQL (`0032` has never been applied), every database-backed test and check, Kafka, `concept-alert-e2e`, `notify-e2e`, the Task 20 kits.

## Risks

- The pinned Task 19 kit (AE-65…68 → AE-55) and Task 20 run B run this exact code as `fddp_app`; a mistake in the function path shows as an AE-55 or NS-86 failure, and only in CI.
- `0032` and `db-0032-alert-engine-login` run for the first time in CI.

Expected if clean: 442 rows (429 of run #45 plus 13 for Task 31), 0 FAIL.
