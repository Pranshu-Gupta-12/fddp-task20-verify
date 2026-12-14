# r28 changelog (2026-12-15)

Built from r27 (checkpoint `7578ef6b…5947`) by `build_r28.py`. New checkpoint
`81b25fd81fd28992dd9c39f0c99648e96709a52b9ffc46ca09e606d5a503a15d`, **517 files
(8 changed, 0 added)**.

**Documentation only:** 8 Markdown files changed. Every other file is byte-identical to r27. There is no code, migration, contract, configuration, harness or kit change. The owner said "Yes, build r28".

## Why

These are the owner's Task 25 decisions of 2026-12-15 (REVIEW_PACK.md section AK). They followed run #27, which was all green (section AJ):
- Task 20: NS-86, AE-55 and AE-79 PASS; Task 21 Tier R: PASS.
- 348 rows: 0 FAIL and 0 NOT RUN; Tasks 0–24 unchanged from run #25.
- `db-assertions`: 58 checks, 0 failed.

| Item | Decision |
|---|---|
| T25-01 | ADR-0015 **Accepted** |
| T25-15 | `0026` and `timeseries/0005` **approved for deployment** (approval only), with the corrected order: services and gateway without `ASSERTION_KEYS`, then the migrations, then the key, then the gateway with keys (a short failure window for the six request-path services) |
| T25-16 | The deployment needs: **accepted** |
| T25-17 | **Task 25 complete** (G-P4 + ADR-0005 candidate A). Not included: worker assertions, `fddp_app`, G-P5, reader-visible metadata, the quarantine tables, Envoy limits and TLS |

## Product changes (checkpoint)

| File | Change |
|---|---|
| `docs/architecture/ADR-0015-tenant-assertions.md` | **Status:** Accepted, Task 25 complete, T25-15 and T25-16. **Deployment order** corrected (the earlier "gateway and services first … nothing changes" held only without gateway keys). **Verification:** a run #27 summary and run #26's one design change (no restrictive policy on the hypertable) |
| `docs/architecture/README.md` | ADR-0015 entry: Accepted, Task 25 complete, migrations approved; the ADR-0005 entry: Task 25 complete |
| `docs/architecture/ADR-0005-tenant-identity-hardening-proposal.md` | The implementation note: ADR-0015 Accepted, Task 25 complete |
| `packages/db-schema/README.md` | The approval rows for `0026` and `timeseries/0005`: **Approved for deployment**, with the four-step order and the router password; the section's order sentence corrected. The SQL files are not edited (their header text predates the approval) |
| `README.md` | Task 25 from "Pending verification" to "Complete; approved for deployment" |
| `apps/api-gateway/README.md`, `apps/notification-service/README.md`, `apps/query-service/README.md` | "Pending verification" to complete; ADR-0015 Accepted |

## Package

- The checkpoint hash is re-pinned in the launchers, `expected-inputs.sha256`, `summarize.py`, `PACKAGE_MANIFEST.md` and `RUNBOOK.md`; the tree manifest and `SHA256SUMS` are regenerated; `PACKAGE_MANIFEST.md` has an r28 note. There is no kit change.

## Local verification (2026-12-15)

- Docs lint: 0 errors (59 files). Relative links: 90 checked, 0 broken. Structure: 109 passed, 0 failed.
- Checklist text checks T23-14, T24-14, T25-01, T25-14: OK. No carriage return in any file.
- Build: the build refuses any added file or any non-Markdown change; the extracted checkpoint equals the working tree (517 files; tree manifest OK); package `SHA256SUMS` OK; expected inputs 3/3 OK; the old checkpoint hash appears in no file outside `inputs/`.

## Expected in run #28

Same as run #27: Task 20 (NS-86, AE-55, AE-79) and Task 21 Tier R PASS; 348 rows: 290 PASS, 22 PASS + REVIEW, 36 REVIEW, 0 FAIL, 0 NOT RUN; `db-assertions` 58/0.
