# r65 changelog (2026-12-23)

Built from r63 (checkpoint `4fe5ef69…eb76`; r64 changed only the harness) by `build_r65.py`. New checkpoint `4fb124e4d7f6ecbcebf363a5f00a2525381723250df5bb49bb582e5a82d843e2`, **675 files** (was 670): 28 changed, 5 added. One migration (`0039`). The verification kits are unchanged.

**Why:** Task 39A, alert escalation. Owner decisions (2026-12-23): Task 39 is split into three (G1); the customer sets when an alert becomes critical (G2). Everything else from the EDD and earlier decisions (`FDDP_Next\DRIFT_GAPS_SCOPE.md`, E1–E9). The owner said "Yes, build r65". The owner's Task 38 approvals (ADR-0028, `0038`, completion) are also marked in the docs.

| Area | Change |
|---|---|
| Migration `0039_alert_escalation.sql` | `alert_rules.critical_threshold` and `critical_after` with CHECKs; outbox kind `escalated`; four definer functions for the alert engine; `alert.escalated` accepted by `alert_engine_audit_add`; refused before `0032`; self-check |
| Alert-rule service | the two settings on create, read, update and clear; a pair that does not fit is refused, also after a change of threshold or comparison |
| Alert engine | a warning becomes critical once, by value or by breaches in a row, with one notification at once, acknowledged or not; a prediction day evaluated again counts once |
| Dispatch worker | accuracy e-mails say "Label" and "Day"; Slack and PagerDuty texts name neither, so they are unchanged |
| Audit | action `alert.escalated`; the two settings in the rule records |
| Contract and dashboard | the two fields; client regenerated; a test shows an escalated critical alert |
| Docs | ADR-0029 (Proposed), architecture index, READMEs of the root, alert engine, alert-rule service, dispatch worker, audit, contract and db-schema ("Not approved" row) |

**Harness** (verification repository): new step `escalation-e2e.sh`, registered in `run-acceptance.sh` and `checker.py`; `db-0039-escalation`; four more functions in `db-0032-alert-engine-login`; `checker.py` accepts row ids such as `T39A-01`; the quick test offers `escalation-e2e`, now the first and default step; checklist `Task_39A_Alert_escalation.md` (T39A-01…T39A-13).

## Local verification (2026-12-23)

- Go: gofmt clean; the changed modules and every module that uses `packages/audit` vet for Linux. Unit tests pass except two that cannot run on Windows and fail the same way on r63 (`TestWorkerStartupFailsClosed`, `TestServiceStartupFailsClosed`: the test starts a program without `.exe`); the audit service's tests compile only on Linux, as before. Database and Kafka tests skip here.
- Dashboard: client regenerated; typecheck clean; 92 tests pass.
- Docs lint 0 errors; links 148, 0 broken; structure 112 passed; the 47 static checklist commands pass on r65 (T39A-01 and T39A-11 fail on r63, as expected).
- Build: the extracted checkpoint equals the working tree (675 files; tree manifest OK); package `SHA256SUMS` OK.
- Not run locally: `0039` (no PostgreSQL here, so its SQL has not been executed yet), the database and Kafka tests, `db-0039-escalation`, `escalation-e2e`, Task 20.

## Expected in the next run

554 rows (541 plus 13 for Task 39A): T39A-02…T39A-11 PASS, T39A-01 PASS + REVIEW, T39A-12 and T39A-13 REVIEW; 0 FAIL. Most likely to need a fix: `0039` and `escalation-e2e` (first execution).
