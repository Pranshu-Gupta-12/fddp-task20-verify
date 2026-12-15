# r30 changelog (2026-12-15)

Built from r29 (checkpoint `c538c013…6a56`) by `build_r30.py`. New checkpoint
`ef551418bd49a0a23334b42723f4361a0d2ff618db5495651be95254b0d0416f`,
still **537 files**; **docs only** (5 Markdown files changed, nothing added;
the build refuses anything else). No code, SQL, harness or kit change.

**Why:** the Task 26 close-out. Run #29 (r29) passed every automated Task 26 row (REVIEW_PACK section AM). The owner's decisions of 2026-12-15 (section AN): T26-01 ACCEPT ADR-0016, T26-14 ACCEPT the defaults, T26-15 APPROVE `0027` and `timeseries/0006` for deployment (no conditions), T26-16 APPROVE Task 26 as complete. The owner said "Yes, build r30".

| File | Change |
|---|---|
| `docs/architecture/ADR-0016-batch-reconciliation.md` | Status: **Accepted**, Task 26 complete, defaults accepted, migrations approved. "What a deployment needs" adds the first purge's effect (every 5-min row older than 14 days, all tenants, one `DELETE`; no rollups for those days unless backfilled). Verification adds the run #29 summary and its limits |
| `docs/architecture/README.md` | ADR-0016: Accepted, Task 26 complete, migrations approved |
| `packages/db-schema/README.md` | `0027` and `timeseries/0006`: **Approved for deployment** (owner, T26-15), order, passwords, the first-purge note; the SQL headers' "NOT APPROVED" text predates the approval (the files stay byte-stable) |
| `README.md` | Task 26: **Complete**, migrations approved |
| `workers/batch-worker/README.md` | Status: complete; ADR-0016 Accepted |

## Local verification (2026-12-15)

- Docs lint 0 errors (60 files); links 94, 0 broken; structure 110 passed, 0 failed; the checklist commands of T23-14, T24-01, T24-14, T25-01, T25-14, T26-01 and T26-13 pass on the new tree; no carriage return in any file.
- Build: the extracted checkpoint equals the working tree (537 files; tree manifest OK); package `SHA256SUMS` OK; expected inputs 3/3 OK; the old checkpoint hash appears in no file outside `inputs/`.

## Expected in the confirming run

The same as run #29: 364 rows, 0 FAIL; Task 20 and SP-38 PASS; `batch-e2e` and `db-assertions` (58) PASS; sanitizers clean.
