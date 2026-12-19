# r39 changelog (2026-12-19)

Built from r37 (checkpoint `eb4a35b9…f0bd`; r38 was a harness-only revision on
the same package) by `build_r39.py`. New checkpoint
`e4ef5efd6075a1a8502908a6d97904c5468e34849f17e4bae4633bb627c0e194`, still
**565 files**; **docs only** (6 Markdown files changed, nothing added; the build
refuses anything else). No code, SQL, harness or kit change.

**Why:** the Task 28 close-out. Run #37 (r37 + r38 harness) passed every automated Task 28 row (REVIEW_PACK section AU). The owner's decisions of 2026-12-19 (section AV): T28-01 ACCEPT ADR-0018, T28-16 ACCEPT the defaults, T28-17 APPROVE `0029` and `timeseries/0008` for deployment (no conditions), T28-18 APPROVE Task 28 as complete. The owner said "Yes, build r39".

| File | Change |
|---|---|
| `docs/architecture/ADR-0018-backfill-reprocessing.md` | Status: **Accepted**, Task 28 complete, defaults accepted, migrations approved. Verification adds the run #37 summary and its limits |
| `docs/architecture/README.md` | ADR-0018: Accepted, Task 28 complete, migrations approved |
| `packages/db-schema/README.md` | `0029` and `timeseries/0008`: **Approved for deployment** (owner, T28-17), order, passwords, what each adds; the SQL headers' "NOT APPROVED" text predates the approval (the files stay byte-stable) |
| `README.md` | Task 28: **Complete**, migrations approved; EDD Phase 4 complete |
| `apps/model-registry-service/README.md`, `workers/batch-worker/README.md` | "pending verification" → complete |

## Local verification (2026-12-19)

- Before the build: the working tree equalled the r37 checkpoint (`verify37`) file for file.
- Docs lint 0 errors (63 files); links 102, 0 broken; structure 110 passed, 0 failed; the checklist commands give the same results as on r37 (every Task 28 command passes).
- Build: the extracted checkpoint (`verify39`) equals the working tree (565 files; tree manifest OK); package `SHA256SUMS` OK; expected inputs 3/3 OK; the old checkpoint hash appears in no file outside `inputs/`.

## Expected in the confirming run

The same as run #37: 401 rows, 0 FAIL; Task 20 and SP-38 PASS; `backfill-e2e`, `concept-e2e`, `batch-e2e` and `db-assertions` PASS; sanitizers clean.
