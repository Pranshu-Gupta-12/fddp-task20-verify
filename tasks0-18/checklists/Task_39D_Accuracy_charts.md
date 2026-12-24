# Task 39D — Accuracy charts and results download

Source: `Downloads\FDDP_Next\ACCURACY_CHARTS_SCOPE.md` (owner: "Yes, add charts", K1 "Up to 90 days" and "Yes, build r70", 2026-12-24; L1–L8) and ADR-0032. The dashboard gets an Accuracy view (daily results computed from the true outcomes, up to 90 days back) and a "Download results" part for the CSV files of Task 39C. No migration.

| ID | Requirement | Check | Needs | Source |
|---|---|---|---|---|
| T39D-01 | ADR-0032 records the decisions, what is left out and the deployment order | `cmd:test -f docs/architecture/ADR-0032-accuracy-view-and-results-download.md && grep -q 'ADR-0032' docs/architecture/README.md && grep -q 'ADR-0032' docs/architecture/ADR-0004-query-service-minimal-dashboard.md`; `review` | — | L8 |
| T39D-02 | Daily results can be asked for up to 90 days back; 5-minute and hourly results still at most 7 days, anything else is refused on `window` | `go:apps/query-service:TestR39D_*`; `go:apps/query-service:TestParseWindow_Grammar` | — | L1 |
| T39D-03 | On the real database, 90 days return exactly the 90 daily results, ending today | `go:apps/query-service:TestIntegration_R39D_NinetyDaysOfAccuracy` | TS DK | L1 |
| T39D-04 | The contract states the longer window and the committed dashboard client is identical to a fresh generation | `job:schema-contracts`; `ts:apps/web-dashboard:src/test/generated-sync.test.ts::*` | — | L1 |
| T39D-05 | The Accuracy view: 7, 30 or 90 days, a category or a number, one plainly named chart per metric, the change signal with its level marked, and a reason when there is nothing to show | `ts:apps/web-dashboard:src/lib/accuracy.test.ts::*`; `ts:apps/web-dashboard:src/components/AccuracyView.test.tsx::*` | — | L2–L4 |
| T39D-06 | Download results: prepare, follow and download on the Drift and Accuracy views; refusals in plain words; no polling in a hidden view | `ts:apps/web-dashboard:src/lib/exports.test.ts::*`; `ts:apps/web-dashboard:src/components/AccuracyView.test.tsx::*` | — | L5 |
| T39D-07 | Exactly eleven generated operations are called; no storage (since r78 except the visitor's word `dark` or `light`), hand-written HTTP or inline style | `ts:apps/web-dashboard:src/test/source-guards.test.ts::*` | — | L6 |
| T39D-08 | The dashboard type-checks, its tests pass and it builds; the older views still work | `job:web-dashboard` | — | L7 |
| T39D-09 | Through the real gateway and Keycloak with a session cookie: a viewer reads 90 days of accuracy, 90 days of finer results are refused, an export is prepared, followed and downloaded, a cross-site request is refused; no secret in any log | `job:login-e2e`; `go:apps/api-gateway:TestLoginE2E_AccuracyScreenAPI` | PG TS S3 RD DK | L1, L5, L7 |
| T39D-10 | Every existing suite still passes; the pinned kits and Task 20 run unchanged; the READMEs describe Task 39D | `job:go-all-modules`; `job:go-hygiene`; `job:python-projects`; `job:gateway-e2e`; `job:drift-export-e2e`; `job:tier-r-SP-38`; `cmd:grep -q 'Task 39D' apps/query-service/README.md && grep -q 'Task 39D' apps/web-dashboard/README.md && grep -q 'Task 39D' README.md` | PG TS KF S3 RD DK | L8 |
| T39D-11 | The owner approves Task 39D completion | `review` | — | L8 |
