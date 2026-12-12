# r15 changelog (2026-12-12)

Built from r14 (checkpoint `79bf2821…857a`) by `build_r15.py`. New checkpoint
`3076d36705a32f8781d0020c92217a5fdbdab1890623b5fc5e723a71c9e9cc6f`, 468 files
(7 changed, 0 added). **Documentation only**: 7 Markdown files; every other
file is byte-identical to r14. No code, migration, contract, configuration or
kit change.

## Why

The owner's Task 21 decisions of 2026-12-12 (REVIEW_PACK.md section T), after
run #14 (all green: Task 20 NS-86/AE-55 PASS, AE-79 23/0; Task 21 Tier R SP-35
to SP-38 PASS; 285 rows, 0 FAIL / 0 NOT RUN):

| Item | Decision |
|---|---|
| SP-28 | ACCEPT as is (change scope vs proposal §7/§18, deviations recorded) |
| T21-01 | ADR-0011 **Accepted** |
| T21-02 | Migration `0023` **approved for deployment** (approval only; nothing deployed) |
| T21-03 | **Task 21 complete** (proposal §17); not provider-verified (SP-X not authorized) |

## Product changes (checkpoint)

| File | Change |
|---|---|
| `docs/architecture/ADR-0011-slack-pagerduty-channels.md` | Status Accepted; Task 21 status complete; OD-15 records the deployment approval; Consequences: Tier R PASS (run #14), `0018`–`0023` approved, completion under §17 |
| `docs/architecture/README.md` | ADR-0011 entry: Accepted; `0023` approved; Task 21 complete |
| `packages/db-schema/README.md` | Task 21 section and the "Deployment approval" row for `0023`: approved (with the lock and NOT VALID notes; the SQL header text predates the approval, as for `0020`) |
| `README.md` | Task 21 complete; `0023` approved |
| `apps/notification-service/README.md`, `packages/notification-delivery/README.md`, `workers/notification-dispatch-worker/README.md` | Status: ADR-0011 Accepted; Task 21 complete |

The SQL file `0023_notification_slack_pagerduty.sql` is **not** edited (applied
migrations stay byte-stable; the db-schema README table is authoritative).

## Package

Checkpoint hash re-pinned (launchers, `expected-inputs.sha256`,
`summarize.py`, `PACKAGE_MANIFEST.md`, `RUNBOOK.md`), tree manifest and
`SHA256SUMS` regenerated, r15 note in `PACKAGE_MANIFEST.md`. No kit change.

## Harness

`tasks0-18/checklists/Task_21_Slack_PagerDuty_channels.md`: the four owner
decisions recorded in the header (copy in `FDDP_Task20_Results\checklists\`
byte-identical). The rows are unchanged, so SP-28 and T21-01…03 still show as
REVIEW (decided) in RESULTS.md, like the decided Tasks 0–18 review rows.

## Local verification (2026-12-12)

- Docs lint 0 errors; relative links 75 / 0 broken; structure 108 passed / 0 failed.
- Checklist lint 0 errors; checklist copies identical.
- Build: extracted ZIP == working tree; tree manifest 468/468; package
  SHA256SUMS OK; old checkpoint hash in no file outside `inputs/`.
- The PagerDuty §8.1 statement (checked verbatim by SP-07) is unchanged.

## Expected in run #15

As run #14: Task 20 all PASS; Task 21 Tier R SP-35 to SP-38 PASS; 285 rows,
256 PASS / 29 REVIEW / 0 FAIL / 0 NOT RUN.
