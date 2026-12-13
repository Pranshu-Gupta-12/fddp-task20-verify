# r23 changelog (2026-12-13)

Built from r22 (checkpoint `00cffb86…deee`) by `build_r23.py`. New checkpoint
`eafcf1d126f6f02b42b7dd325c68700e1e7cc50b980ac1e50329f5135ba526c2`, **493 files
(5 changed, 0 added)**.

**Documentation only:** 5 Markdown files changed. Every other file is byte-identical to r22. There is no code, migration, contract, configuration or kit change.

## Why

These are the owner's Task 23 decisions of 2026-12-13 (REVIEW_PACK.md section AD). They followed run #22, which was all green:
- Task 20: NS-86, AE-55 and AE-79 PASS.
- Task 21 Tier R: PASS.
- 315 rows: 0 FAIL and 0 NOT RUN.

| Item | Decision |
|---|---|
| T23-01 | ADR-0013 **Accepted** |
| T23-10 | Rate-limit defaults (tenant 100/s, burst 200; API key 50/s, burst 100) and fail open when Redis is down: **accepted** |
| T23-15 | `0025` **approved for deployment** (approval only; nothing deployed) |
| T23-16 | **Task 23 complete** (G-P1 + G-P2). Not included: G-P3 browser login, G-P4 assertions, G-P5 API-key management |
| N-4 | Envoy's connection and overload limits are left for the Deployment ticket |

## Product changes (checkpoint)

| File | Change |
|---|---|
| `docs/architecture/ADR-0013-api-gateway.md` | **Status:** Accepted, and Task 23 complete. **Rate limits:** the owner accepted fail open and the defaults. **Not done here:** adds Envoy's connection and overload limits (Deployment). **Verification:** a run #22 summary. **Deployment:** `0025` approved, with the order (after `0024`) and the out-of-band password. |
| `docs/architecture/README.md` | ADR-0013 entry: Accepted, Task 23 complete, `0025` approved |
| `packages/db-schema/README.md` | The "Deployment approval" row for `0025`: approved, with deployment notes |
| `README.md` | Task 23 status changed from "Pending verification; not approved" to "Complete; approved for deployment" |
| `apps/api-gateway/README.md` | Status: Complete; ADR-0013 Accepted |

As in r18, the SQL file is **not** edited, so applied migrations stay byte-stable. The header's "NOT APPROVED" text predates the approval; the db-schema README table is authoritative.

## Harness (repository, outside the package)

- **`gateway-e2e.sh`, `e2e-chain.sh`:** stop Envoy (`docker stop -t 10`) before reading its log.
- **Why:** Envoy buffers its access log (64 KiB or 10 s) and flushes the rest on a clean shutdown. In run #22 the harness read it while Envoy was still running, so `logs/gateway-e2e-envoy.log` held only the first second (REVIEW_PACK section AC).

## Package

- The checkpoint hash is re-pinned in the launchers, `expected-inputs.sha256`, `summarize.py`, `PACKAGE_MANIFEST.md` and `RUNBOOK.md`.
- The tree manifest and `SHA256SUMS` are regenerated.
- `PACKAGE_MANIFEST.md` has an r23 note.
- There is no kit change.

## Local verification (2026-12-13)

- Docs lint: 0 errors (57 files).
- Relative links: 82 checked, 0 broken.
- Structure: 109 passed, 0 failed.
- Harness scripts: `bash -n` OK.
- Build:
  - the extracted checkpoint equals the working tree;
  - only Markdown files differ from r22;
  - package `SHA256SUMS` OK; expected inputs 3/3 OK;
  - the old checkpoint hash appears in no file outside `inputs/`.

## Expected in run #23

Same as run #22:
- Task 20: NS-86, AE-55 and AE-79 PASS.
- Task 21 Tier R: PASS.
- 315 rows: 264 PASS, 20 PASS + REVIEW, 31 REVIEW, 0 FAIL, 0 NOT RUN.
- New: `logs/gateway-e2e-envoy.log` covers the whole gateway run, including the rate-limit 429s and the auth-service-down 503s.
