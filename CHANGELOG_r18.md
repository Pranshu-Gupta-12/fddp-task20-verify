# r18 changelog (2026-12-12)

Built from r17 (checkpoint `4b729479…d392`) by `build_r18.py`. New checkpoint
`2cd595643cd3e119d63520496a76cab4f3df9de3654823b2dc508effa94c7ded`, **478 files
(4 changed, 0 added)**.

**Documentation only:** 4 Markdown files changed. Every other file is byte-identical to r17. There is no code, migration, contract, configuration or kit change.

## Why

These are the owner's Task 22 decisions of 2026-12-12 (REVIEW_PACK.md section X). They followed run #17, which was all green:
- Task 20: NS-86, AE-55 and AE-79 PASS.
- Task 21 Tier R: PASS.
- 299 rows: 0 FAIL and 0 NOT RUN.

| Item | Decision |
|---|---|
| T22-01 | ADR-0012 **Accepted** |
| T22-11 | Write cost accepted (one 200-row window in 68 ms; no earlier baseline measured) |
| T22-13 | `0024` and `timeseries/0004` **approved for deployment** (approval only; nothing deployed) |
| T22-14 | **Task 22 complete** (P1 + P2). Not included: the caller-settable `app.tenant_id` and the reader view (ADR-0005 candidate A, after the API Gateway); operational controls (Deployment task) |

## Product changes (checkpoint)

| File | Change |
|---|---|
| `docs/architecture/ADR-0012-per-service-db-logins.md` | **Status:** Accepted, and Task 22 complete. **New run #17 summary:** T22-02 to T22-10 and T22-12 PASS, and the timing was accepted. **Deployment paragraph:** both migrations approved, with the deployment order. |
| `docs/architecture/README.md` | ADR-0012 entry: Accepted, Task 22 complete, both migrations approved |
| `packages/db-schema/README.md` | "Deployment approval" rows for `0024` and `timeseries/0004`: approved, with deployment notes. The `0024` notes: it is additive; set the nine passwords first; its policies take brief locks. The `0004` notes: stop the stream worker, apply it, then start the new version. |
| `README.md` | Task 22 status changed from "Pending verification; not approved" to "Complete; approved for deployment" |

The SQL files are **not** edited, so applied migrations stay byte-stable. Their headers' "NOT APPROVED" text predates the approval, as it does for `0020`; the db-schema README table is authoritative.

## Package

- The checkpoint hash is re-pinned in the launchers, `expected-inputs.sha256`, `summarize.py`, `PACKAGE_MANIFEST.md` and `RUNBOOK.md`.
- The tree manifest and `SHA256SUMS` are regenerated.
- `PACKAGE_MANIFEST.md` has an r18 note.
- There is no kit change and no harness change.

## Local verification (2026-12-12)

- Docs lint: 0 errors (56 files).
- Relative links: 78 checked, 0 broken.
- Structure: 108 passed, 0 failed.
- Build:
  - the extracted checkpoint equals the working tree;
  - only Markdown files differ from r17;
  - package `SHA256SUMS` OK;
  - the old checkpoint hash appears in no file outside `inputs/`.

## Expected in run #18

Same as run #17:
- Task 20: NS-86, AE-55 and AE-79 PASS.
- Task 21 Tier R: PASS.
- 299 rows: 252 PASS, 17 PASS + REVIEW, 30 REVIEW, 0 FAIL, 0 NOT RUN.
