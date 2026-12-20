# r44 changelog (2026-12-20)

Built from r42 (checkpoint `c1ef35e2…6221`; r43 was a harness-only revision on
the same package) by `build_r44.py`. New checkpoint
`56527399f5716da61895466d2df193262b281270106bfe1769a13d36605b8ebc`, still
**574 files**; **docs only** (8 Markdown files changed, nothing added; the build
refuses anything else). No code, SQL, harness or kit change.

**Why:** the Task 30 close-out. Run #43 (r42 + r43 harness) passed every automated Task 30 row (REVIEW_PACK section BC). The owner's decisions of 2026-12-20 (section BD): T30-01 ACCEPT ADR-0020, T30-12 APPROVE `0031` for deployment (no conditions), T30-13 APPROVE Task 30 as complete. The owner said "Yes, build r44".

| File | Change |
|---|---|
| `docs/architecture/ADR-0020-narrow-worker-logins.md` | Status: **Accepted**, Task 30 complete, `0031` approved. Verification adds the run #43 summary and its limits |
| `docs/architecture/README.md` | ADR-0020: Accepted, Task 30 complete, migration approved |
| `packages/db-schema/README.md` | `0031`: **Approved for deployment** (owner, T30-12): services first, then the migration, in one window; what it changes; the SQL header's "NOT APPROVED" text predates the approval (the file stays byte-stable) |
| `README.md` | Task 30: **Complete**, `0031` approved |
| `apps/notification-service/README.md`, `workers/notification-dispatch-worker/README.md`, `workers/stream-worker/README.md`, `workers/baseline-stats-worker/README.md` | "pending verification" → complete |

## Local verification (2026-12-20)

- Before the build: the working tree equalled the r42 checkpoint (`verify42`) file for file.
- Docs lint 0 errors (64 files); links 108, 0 broken; structure 110 passed, 0 failed; the 29 static checklist commands give the same results as on r42 (all pass).
- Build: the extracted checkpoint (`verify44`) equals the working tree (574 files; tree manifest OK); package `SHA256SUMS` OK; expected inputs 3/3 OK; the old checkpoint hash appears in no file outside `inputs/`.

## Expected in the confirming run

The same as run #43: 429 rows, 0 FAIL; Task 20 and SP-38 PASS; `notify-e2e`, `db-0031-worker-logins`, `db-assertions` and the earlier end-to-end suites PASS; sanitizers clean.
