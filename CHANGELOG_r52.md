# r52 changelog (2026-12-21)

Built from r51 (checkpoint `66287067…52cf`) by `build_r52.py`. New checkpoint `ba31b2cac5366b29e2673f413da5d81b32086c658132c319bbf93946a34f030d`, still **596 files**; **docs only** (6 Markdown files changed, nothing added; the build refuses anything else). No code, SQL, harness or kit change.

**Why:** the Task 33 close-out — the last build ticket agreed with the owner. Run #52 (r51) passed every automated Task 33 row on its first run (REVIEW_PACK section BN). The owner's decisions of 2026-12-21 (section BO): T33-01 ACCEPT ADR-0023, T33-14 APPROVE `0033` for deployment (no conditions), T33-15 APPROVE Task 33 as complete. The owner said "Yes, build r52".

| File | Change |
|---|---|
| `docs/architecture/ADR-0023-alerts-inbox.md` | Status: **Accepted**, Task 33 complete, `0033` approved. Verification adds the run #52 summary and its limits |
| `docs/architecture/README.md` | ADR-0023: Accepted, Task 33 complete, migration approved |
| `packages/db-schema/README.md` | `0033`: **Approved for deployment** (owner, T33-14): the migration, then the alert-rule service and the gateway, then the dashboard; what it changes; the SQL header's "NOT APPROVED" text predates the approval (the file stays byte-stable) |
| `README.md` | Task 33: **Complete**, `0033` approved |
| `apps/alert-rule-service/README.md`, `apps/web-dashboard/README.md` | "pending verification" → complete |

## Local verification (2026-12-21)

- Before the edits: the working tree equalled the r51 checkpoint (`verify51`) file for file.
- Docs lint 0 errors (67 files); links 120, 0 broken; structure 110 passed, 0 failed; the 35 static checklist commands pass on r51 and r52.
- Build: the extracted checkpoint (`verify52`) equals the working tree (596 files; tree manifest 596 OK); package `SHA256SUMS` OK; expected inputs 3/3 OK; the old checkpoint hash appears in no file outside `inputs/`.

## Expected in the confirming run

The same as run #52: 470 rows, 0 FAIL; Task 20 and SP-38 PASS.
