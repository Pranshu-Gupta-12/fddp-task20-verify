# r50 changelog (2026-12-21)

Built from r48 (checkpoint `615dc95b…c816`; r49 was a harness-only revision on the same package) by `build_r50.py`. New checkpoint `c0d0f49272d94b57e409fdb547b7873b6c3bcc8ce5f3509fe53fbc8d2b2b0e43`, still **586 files**; **docs only** (5 Markdown files changed, nothing added; the build refuses anything else). No code, SQL, harness or kit change.

**Why:** the Task 32 close-out. Run #50 (r48 + r49 harness) passed every automated Task 32 row (REVIEW_PACK section BK). The owner's decisions of 2026-12-21 (section BL): T32-01 ACCEPT ADR-0022, T32-12 APPROVE the deployment order (no conditions), T32-13 APPROVE Task 32 as complete. The owner said "Yes, build r50".

| File | Change |
|---|---|
| `docs/architecture/ADR-0022-reprocess-jobs-screen.md` | Status: **Accepted**, Task 32 complete, deployment order approved. Verification adds the run #50 summary and its limits |
| `docs/architecture/README.md` | ADR-0022: Accepted, Task 32 complete, deployment order approved |
| `apps/baseline-service/README.md` | `listBaselines`: complete; the approved deployment order (this service and the gateway's route first, then the dashboard; no migration) |
| `apps/web-dashboard/README.md` | Reprocess jobs: "pending verification" → complete |
| `README.md` | Task 32: **Complete** |

The gateway README had no pending marker and is unchanged.

## Local verification (2026-12-21)

- Before the edits: the working tree equalled the r48 checkpoint (`verify48`) file for file.
- Docs lint 0 errors (66 files); links 115, 0 broken; structure 110 passed, 0 failed; the 33 static checklist commands pass on r48 and r50.
- Build: the extracted checkpoint (`verify50`) equals the working tree (586 files; tree manifest 586 OK); package `SHA256SUMS` OK; expected inputs 3/3 OK; the old checkpoint hash appears in no file outside `inputs/`.

## Expected in the confirming run

The same as run #50: 455 rows, 0 FAIL; Task 20 and SP-38 PASS.
