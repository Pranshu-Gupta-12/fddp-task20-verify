# r25 changelog (2026-12-14)

Built from r24 (checkpoint `69aa376d…f160`) by `build_r25.py`. New checkpoint
`dfb897a4ff95c203a6ca37794724060d8497d0ca655a7c600679a4c72a259805`, **503 files
(6 changed, 0 added)**.

**Documentation only:** 6 Markdown files changed. Every other file is byte-identical to r24. There is no code, migration, contract, configuration or kit change. The owner said "Yes, build r25".

## Why

These are the owner's Task 24 decisions of 2026-12-14 (REVIEW_PACK.md section AG). They followed run #24, which was all green (section AF):
- Task 20: NS-86, AE-55 and AE-79 PASS.
- Task 21 Tier R: PASS.
- 331 rows: 0 FAIL and 0 NOT RUN; Tasks 0–23 unchanged from run #23.
- The login suite against real Keycloak: 7 PASS, 0 FAIL, 0 SKIP.

| Item | Decision |
|---|---|
| T24-01 | ADR-0014 **Accepted** |
| T24-15 | Session defaults (30 min idle, 12 h absolute, 60 s refresh margin) and the deployment needs: **accepted** |
| T24-16 | **Task 24 complete** (G-P3, L-P1 … L-P6). Not included: G-P4 assertions, G-P5 API-key management, per-tenant SSO and MFA policy, TLS and Envoy limits (Deployment) |

## Product changes (checkpoint)

| File | Change |
|---|---|
| `docs/architecture/ADR-0014-browser-login.md` | **Status:** Accepted, and Task 24 complete; T24-15 accepted. **Verification:** a run #24 summary, including the shortened CI timeouts and plain HTTP with a Go client |
| `docs/architecture/README.md` | ADR-0014 entry: Accepted, Task 24 complete |
| `docs/architecture/ADR-0013-api-gateway.md` | G2: browser login "is the next ticket" becomes "followed as Task 24 (complete)" |
| `README.md` | Task 24 status changed from "Pending verification" to "Complete; no migration" |
| `apps/api-gateway/README.md` | Status: browser login complete; ADR-0014 Accepted |
| `apps/web-dashboard/README.md` | Status: production sign-in complete (Task 24, G-P3); ADR-0014 Accepted. The `G-P3` text that T23-14 checks stays |

## Harness (repository, outside the package)

- **`login-e2e.sh`:** `stop_envoy_keycloak` runs once (a `CONTAINERS_STOPPED` flag).
- **Why:** the suite calls it before the secrets check and the `EXIT` trap called it again. The second call found no containers and overwrote `logs/envoy.log` and `logs/keycloak.log` with the daemon's error, so run #24's uploaded `logs/login-e2e-envoy.log` held only "No such container" (REVIEW_PACK section AF). The secrets check had already read the real logs.

## Package

- The checkpoint hash is re-pinned in the launchers, `expected-inputs.sha256`, `summarize.py`, `PACKAGE_MANIFEST.md` and `RUNBOOK.md`.
- The tree manifest and `SHA256SUMS` are regenerated.
- `PACKAGE_MANIFEST.md` has an r25 note.
- There is no kit change.

## Local verification (2026-12-14)

- Docs lint: 0 errors (58 files).
- Relative links: 86 checked, 0 broken.
- Structure: 109 passed, 0 failed.
- Checklist text checks T23-14, T24-01, T24-14: OK.
- Harness: `bash -n login-e2e.sh` OK; the stop function tested with a stubbed `docker` (old version: both logs replaced by the daemon error; new version: real logs kept).
- Build:
  - the build refuses any added file or any non-Markdown change;
  - the extracted checkpoint equals the working tree (503 files; tree manifest OK);
  - package `SHA256SUMS` OK; expected inputs 3/3 OK;
  - the old checkpoint hash appears in no file outside `inputs/`.

## Expected in run #25

Same as run #24:
- Task 20: NS-86, AE-55 and AE-79 PASS.
- Task 21 Tier R: PASS.
- 331 rows: 277 PASS, 21 PASS + REVIEW, 33 REVIEW, 0 FAIL, 0 NOT RUN.
- New: `logs/login-e2e-envoy.log` holds Envoy's access log for the login run, ending with `caught ENVOY_SIGTERM`.
