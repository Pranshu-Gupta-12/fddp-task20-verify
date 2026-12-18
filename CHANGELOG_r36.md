# r36 changelog (2026-12-19)

Built from r34 (checkpoint `f2ca341a…8210`) by `build_r36.py`. New checkpoint
`5ccf586a66569334e5faae4b8188cd62c1f1b8486a41242cad81b43b8a835932`,
still **554 files**; **docs only** (8 Markdown files changed, nothing added;
the build refuses anything else). No code, SQL, harness or kit change. r35 is
skipped on purpose so the package matches the next GitHub run number.

**Why:** the Task 27 close-out. Run #34 (r34) passed every automated Task 27 row (REVIEW_PACK section AQ). The owner's decisions of 2026-12-19 (section AR): T27-01 ACCEPT ADR-0017, T27-17 ACCEPT the defaults, T27-18 APPROVE `0028` and `timeseries/0007` for deployment (no conditions), T27-19 APPROVE Task 27 as complete. The owner said "Yes, build r36".

| File | Change |
|---|---|
| `docs/architecture/ADR-0017-ground-truth-concept-drift.md` | Status: **Accepted**, Task 27 complete, defaults accepted, migrations approved. "What a deployment needs" adds the order (superuser; each migration refuses to run before `0027` / `timeseries/0006`) and that both are additive. Verification adds the run #34 summary and its limits |
| `docs/architecture/README.md` | ADR-0017: Accepted, Task 27 complete, migrations approved |
| `packages/db-schema/README.md` | `0028` and `timeseries/0007`: **Approved for deployment** (owner, T27-18), order, what each adds, the second archival-worker instance; the SQL headers' "NOT APPROVED" text predates the approval (the files stay byte-stable) |
| `README.md` | Task 27: **Complete**, migrations approved |
| `apps/ingestion-service/README.md`, `apps/model-registry-service/README.md`, `workers/archival-worker/README.md`, `workers/batch-worker/README.md` | "pending verification" → ADR-0017 Accepted; complete |

## Local verification (2026-12-19)

- Before the build: the working tree equalled the r34 checkpoint (`verify34`) file for file.
- Docs lint (markdownlint-cli2 0.13.0) 0 errors (61 files); links 97, 0 broken; structure 110 passed, 0 failed; the 17 checklist commands that read docs pass on the new tree (as on r34); no carriage return in any changed file.
- Build: the extracted checkpoint (`verify36`) equals the working tree (554 files; tree manifest OK); package `SHA256SUMS` OK; expected inputs 3/3 OK; the old checkpoint hash appears in no file outside `inputs/`.

## Expected in the confirming run

The same as run #34: 383 rows, 0 FAIL (317 PASS, 24 PASS + REVIEW, 42 REVIEW); Task 20 and SP-38 PASS; `concept-e2e`, `batch-e2e` and `db-assertions` PASS; sanitizers clean. The audit-service race test flaked once before (run #30).
