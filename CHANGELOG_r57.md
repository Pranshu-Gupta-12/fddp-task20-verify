# r57 changelog (2026-12-22)

Built from r56 (checkpoint `b12d8f14…1dc7`) by `build_r57.py`. New checkpoint `058ee1db839b7991a601fcb2373c915fed76206f2861dacd595f2084daafd436`, **624 files**: 4 Markdown files changed. **Docs only**: no code, SQL, harness or kit change.

**Why:** Task 34 close-out. Owner decisions (REVIEW_PACK BV, 2026-12-22): T34-01 ACCEPT ADR-0024, T34-14 APPROVE `0034` for deployment, T34-15 APPROVE Task 34 completion. Evidence: run #57 (BU), 485 rows, 0 FAIL. The owner said "Yes, build r57".

| File | Change |
|---|---|
| `docs/architecture/ADR-0024-accounts-and-sign-up.md` | status: Accepted, Task 34 complete, `0034` approved, evidence run #57 |
| `docs/architecture/README.md` | the ADR-0024 entry: Accepted, complete, migration approved |
| `packages/db-schema/README.md` | the `0034` approval row: approved for deployment, with the order (the SQL file stays byte-stable) |
| `README.md` | Task 34: complete, `0034` approved |

## Local verification (2026-12-22)

- Docs lint 0 errors; links 126, 0 broken; the 37 static checklist commands pass.
- Build: only `.md` files changed, no file added or removed; the extracted checkpoint equals the working tree (624 files; tree manifest OK); package `SHA256SUMS` OK; expected inputs 3/3 OK; the old checkpoint hash appears in no file outside `inputs/`.

## Expected in the next run

485 rows, 0 FAIL (the confirming run for Tasks 0–34 on r57).
