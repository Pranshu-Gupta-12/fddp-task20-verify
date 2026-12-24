# r80 changelog (2026-12-25)

Built from r79 (checkpoint `50b305d9…d4f1`) by `build_r80.py`. New checkpoint `5f797d7f9486dc029f6851883ffd08dfb7efd87870aa5e5c4045720933cf3934`; tree 783 -> 794 files; changed 20, added 11, removed 0. The verification kits are unchanged.

**Why (Task 44, ADR-0036):** nothing on the site could set the value at which an alert is raised, so a model added there could never raise one; nor could anybody add the address alerts go to. The owner approved the list of functions first ("Yes, build it", 2026-12-25).

## Site, Alerts page

- **Limits** of the chosen version: input or scored answer, a suitable measure, the value, a reminder. Change, turn off, delete; a limit that has raised an alert can only be turned off. No second equal limit.
- **E-mail addresses** of the workspace: add, confirm with the code sent, send a new code, remove. Shown partly hidden.
- Owner and admin: both. ML engineer: limits only. Viewer: sees limits only.
- The message and error code of the Repair page moved to `Message.tsx`, used by all three.

## Behind it

- Notification service: `GET /v1/notification-channels` (owner, admin), newest first, partly hidden, in pages. Contract, generated client and the gateway's route table follow (54 built operations).
- No migration and no new permission.

**Harness** (verification repository, `harness-alert-limits.patch`): step `demo-limits` after `demo-kept`; checklist `Task_44_Alert_limits_and_addresses.md` (9 rows).

## Local verification (2026-12-25)

- Page tests 212 of 212, types, production build; docs lint 0 errors; structure 113 of 113; links 180, none broken.
- Notification service on a local PostgreSQL 17: 70 passed, among them the 5 new ones; 2 skipped; `TestLocalEndToEndChain`, `TestNS63_ServiceSIGTERMExitsZero` and `TestServiceStartupFailsClosed` cannot start a program on Windows, as before.
- Gateway: route table, access checks and Envoy configuration pass. The new gateway cases were not watched failing first: that module's tests need an overlay here.
- `demo-limits` practised against the preview's made-up API.
- Looked at with made-up data: both parts in light, dark and at phone width, with every action.
- **Not run here:** the demo in Docker, the gateway with the real services.

## Expected in the next run (covers r79 and r80)

Quick test `demo-e2e`: 22 steps, 0 failed. Full run: 650 rows, 0 FAIL.
