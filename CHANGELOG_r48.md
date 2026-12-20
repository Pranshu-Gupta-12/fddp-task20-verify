# r48 changelog (2026-12-21)

Built from r46 (checkpoint `e29e3c12…79bd`; r47 was a harness-only revision on the same package) by `build_r48.py`. New checkpoint `615dc95bdaee073ede0506e15dc75a6991a2b205e90c34b2d3825b065597c816`, **586 files** (was 577): 25 changed, 9 added. No migration. The verification kits are unchanged.

**Why:** Task 32, the Reprocess jobs screen. Owner decisions (`FDDP_Next\REPROCESS_JOBS_SCREEN_SCOPE.md`): R1 a baseline list (new read-only `listBaselines`), R2 "View results" shows the job's results only, R3 names and evidence as proposed (no browser test). Design: `REPROCESS_JOBS_SCREEN_HANDOFF.md`. The owner said "Yes, build r48".

| Area | Change |
|---|---|
| Contract (`openapi.yaml`) | `listBaselines` (`GET /models/{id}/versions/{version_id}/baselines`, `limit` 1–100 default 20, `cursor`; 200 `BaselineList`, 400, 404); schemas `BaselineSummary` (no `computed_stats`) and `BaselineList` |
| Baseline service | `list.go` (handler, cursor), `ListBaselines` in the repository (read-only tenant transaction, keyset `created_at, id`, one 404 for every not-visible case), route registered; unit tests `TestR32_*` and the real-database `TestIntegration_R32_ListBaselines`; `TestOnlyTwoOperations` keeps its name (the Task 14 checklist names it) and now checks PUT, not GET, on the list path |
| Gateway | Route `GET …/baselines` → baseline service, OIDC only, read on baselines (23 built, 17 contract-only); route tests; `TestLoginE2E_ReprocessScreenAPI` |
| Dashboard | Tabs (Drift / Reprocess jobs), shared `VersionPicker`, `ReprocessView` (start with a ready-baseline dropdown, jobs table with states, progress, cancel confirmation, Load more, 10 s polling while active/shown/visible, live region), View results in the drift view (`reprocess_job_id`, resolution 1d, Window off, Clear chip); client wrappers for the six generated operations; regenerated client; widened source guards; styles (tokens, stacked cards under 560 px, reduced motion); tests `ReprocessView.test.tsx`, `reprocess.test.ts` |
| Docs | ADR-0022 (Proposed), architecture index, root, dashboard, baseline-service, gateway and contract READMEs |

**Harness** (in the verification repository, not the package): `login-e2e.sh` builds and starts the baseline service as `fddp_baseline` and routes it through Envoy; new checklist `Task_32_Reprocess_screen.md` (T32-01…T32-13).

## Local verification (2026-12-21)

- Before the edits: the working tree equalled the r46 checkpoint (`verify46`).
- Dashboard (Node 24 here; the package asks for 22): `npm ci --offline` from the local cache; the client regenerated with the pinned generator (only `index.ts`, `sdk.gen.ts`, `types.gen.ts` changed); typecheck clean; vitest 73 passed (was 48), three runs; production build OK, no development token UI in it.
- Go: baseline service and gateway `gofmt` clean, `go vet` (Windows and Linux) clean, unit tests pass (database and end-to-end tests skip here); every other module vets clean for Linux; the known Windows-only failures (audit-service `syscall.Kill`, two startup tests) are unchanged from r46.
- Docs lint 0 errors (66 files); links 115, 0 broken; structure 110 passed; the 33 static checklist commands pass on r48 (T32-01 and T32-11 fail on r46, as expected).
- Build: the extracted checkpoint (`verify48`) equals the working tree (586 files; tree manifest 586 OK); package `SHA256SUMS` OK; expected inputs 3/3 OK; the old checkpoint hash appears in no file outside `inputs/`.
- Not run locally: the OpenAPI validator, every database, Keycloak, Envoy or Kafka test, `login-e2e`, `gateway-e2e`, Task 20.

## Expected in the next run

455 rows (run #48's 442 plus 13 for Task 32): T32-02…T32-11 PASS, T32-01 PASS + REVIEW, T32-12 and T32-13 REVIEW; 0 FAIL; Task 20 and SP-38 PASS.
