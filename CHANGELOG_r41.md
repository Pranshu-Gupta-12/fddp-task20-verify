# r41 changelog (2026-12-19)

Built from r40 (checkpoint `6742e5d5…d61f`) by `build_r41.py`. New checkpoint
`bae64389ad5fd907ad58e38e148921cb287013ceeadb73e6bd1ed0ade871a58e`, still
**572 files**; **docs only** (7 Markdown files changed, nothing added; the build
refuses anything else). No code, SQL, harness or kit change.

**Why:** the Task 29 close-out. Run #40 (r40; run #39 on the same commit failed only on a Docker Hub 502) passed every automated Task 29 row (REVIEW_PACK section AY). The owner's decisions of 2026-12-19 (section AZ): T29-01 ACCEPT ADR-0019, T29-13 ACCEPT the defaults, T29-14 APPROVE `0030` for deployment (no conditions), T29-15 APPROVE Task 29 as complete. The owner said "Yes, build r41".

| File | Change |
|---|---|
| `docs/architecture/ADR-0019-concept-drift-alerting.md` | Status: **Accepted**, Task 29 complete, defaults accepted, `0030` approved. Verification adds the run #40 summary and its limits |
| `docs/architecture/README.md` | ADR-0019: Accepted, Task 29 complete, migration approved |
| `packages/db-schema/README.md` | `0030`: **Approved for deployment** (owner, T29-14), order, what it adds, no new login; the SQL header's "NOT APPROVED" text predates the approval (the file stays byte-stable) |
| `README.md` | Task 29: **Complete**, `0030` approved |
| `apps/alert-rule-service/README.md`, `workers/alert-engine/README.md`, `workers/batch-worker/README.md` | "pending verification" → complete |

`workers/notification-dispatch-worker/README.md` had no pending marker and is unchanged.

## Local verification (2026-12-19)

- Before the build: the working tree equalled the r40 checkpoint (`verify40`) file for file.
- Docs lint 0 errors (63 files); links 106, 0 broken; structure 110 passed, 0 failed; the 27 static and docs checklist commands give the same results as on r40 (all pass).
- Build: the extracted checkpoint (`verify41`) equals the working tree (572 files; tree manifest OK); package `SHA256SUMS` OK; expected inputs 3/3 OK; the old checkpoint hash appears in no file outside `inputs/`.

## Expected in the confirming run

The same as run #40: 416 rows, 0 FAIL; Task 20 and SP-38 PASS; `concept-alert-e2e`, `backfill-e2e`, `concept-e2e`, `batch-e2e` and `db-assertions` PASS; sanitizers clean.
