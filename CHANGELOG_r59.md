# r59 changelog (2026-12-22)

Built from r58 (checkpoint `72cce249…dba2`) by `build_r59.py`. New checkpoint `6e407a18df7bb9a0be07709652ba445dc94d661ec4f12f52f6d4861a449cdea7`, **634 files**: 4 Markdown files changed. **Docs only**: no code, SQL, harness or kit change.

**Why:** Task 35 close-out. Owner decisions (REVIEW_PACK CA, 2026-12-22): T35-01 ACCEPT ADR-0025, T35-14 APPROVE `0035` for deployment, T35-15 APPROVE Task 35 completion. Evidence: run #59 (BZ), 500 rows, 0 FAIL. The owner said "Yes, build r59".

| File | Change |
|---|---|
| `docs/architecture/ADR-0025-tenant-settings-and-api-keys.md` | status: Accepted, Task 35 complete, `0035` approved, evidence run #59 |
| `docs/architecture/README.md` | the ADR-0025 entry: Accepted, complete, migration approved |
| `packages/db-schema/README.md` | the `0035` approval row: approved for deployment, with the order (the SQL file stays byte-stable) |
| `README.md` | Task 35: complete, `0035` approved |

## Local verification (2026-12-22)

- Docs lint 0 errors; links 131, 0 broken; the 39 static checklist commands pass.
- Build: only `.md` files changed, no file added or removed; the extracted checkpoint equals the working tree (634 files; tree manifest OK); package `SHA256SUMS` OK; expected inputs 3/3 OK; the old checkpoint hash appears in no file outside `inputs/`.

## Expected in the next run

500 rows, 0 FAIL (the confirming run for Tasks 0–35 on r59).
