# r46 changelog (2026-12-20)

Built from r45 (checkpoint `d1d00991…b60c`) by `build_r46.py`. New checkpoint
`e29e3c127c4a0b5678b6f7d7d000c4b8ba10f4c54f911b4244aa0486909c79bd`, still
**577 files**; **docs only** (5 Markdown files changed, nothing added; the build
refuses anything else). No code, SQL, harness or kit change.

**Why:** the Task 31 close-out. Run #46 (r45) passed every automated Task 31 row (REVIEW_PACK section BF). The owner's decisions of 2026-12-20 (section BG): T31-01 ACCEPT ADR-0021, T31-12 APPROVE `0032` for deployment (no conditions), T31-13 APPROVE Task 31 as complete. The owner said "Yes, build r46".

| File | Change |
|---|---|
| `docs/architecture/ADR-0021-narrow-alert-engine-login.md` | Status: **Accepted**, Task 31 complete, `0032` approved. Verification adds the run #46 summary and its limits |
| `docs/architecture/README.md` | ADR-0021: Accepted, Task 31 complete, migration approved |
| `packages/db-schema/README.md` | `0032`: **Approved for deployment** (owner, T31-12): the new engine first, every previous engine stopped, then the migration, in one window; what it changes; the SQL header's "NOT APPROVED" text predates the approval (the file stays byte-stable) |
| `README.md` | Task 31: **Complete**, `0032` approved |
| `workers/alert-engine/README.md` | "pending verification" → complete |

## Local verification (2026-12-20)

- Before the edits: the working tree equalled the r45 checkpoint (`verify45`) file for file.
- Docs lint 0 errors (65 files); links 111, 0 broken; structure 110 passed, 0 failed; the 31 static checklist commands pass on r45 and r46.
- Build: the extracted checkpoint (`verify46`) equals the working tree (577 files; tree manifest 577 OK); package `SHA256SUMS` OK; expected inputs 3/3 OK; the old checkpoint hash appears in no file outside `inputs/`.

## Expected in the confirming run

The same as run #46: 442 rows, 0 FAIL; Task 20 and SP-38 PASS; `db-0032-alert-engine-login`, `notify-e2e`, `concept-alert-e2e` and the earlier end-to-end suites PASS; sanitizers clean.
