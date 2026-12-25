# Task 42 — Health page and load tests

Source: `Downloads\FDDP_Next\MONITORING_SCOPE.md` (owner, 2026-12-25: "Build small Health page", H1–H9; load tests M10) and ADR-0040 (H1–H9). The operator sees in the site whether every background program runs and drift results are on time, and gets an e-mail when not. The whole way is proven in the workflow's `demo` job (`job:demo-health`); the load test runs in its `load` job (`job:load-*`). Speeds are measured, not judged.

| ID | Requirement | Check | Needs | Source |
|---|---|---|---|---|
| T42-01 | ADR-0040 records the decisions and the limits | `cmd:test -f docs/architecture/ADR-0040-health-page.md && grep -q 'ADR-0040' docs/architecture/README.md`; `review` | — | H1–H9 |
| T42-02 | Per program: connected or not, and records waiting; per workspace: how long its oldest prediction has waited; read without moving anything for the others | `go:workers/platform-health:TestQueue_*`; `go:workers/platform-health:TestMarks_*`; `go:workers/platform-health:TestWorkspaceOf` | — | H1 |
| T42-03 | Migration `0043`: `fddp_health` has two functions that read totals and no table; fail-closed | `job:db-0043-health`; `go:workers/platform-health:TestTotals_*`; `go:workers/platform-health:TestLogin_ReadsTotalsOnly` | PG | H7 |
| T42-04 | A warning begins at its limit, not for a short stop, and a missing number never ends one | `go:workers/platform-health:TestCheck_*` | — | H5, H6 |
| T42-05 | One e-mail when a warning begins and one when it ends; one that could not be sent is sent later | `go:workers/platform-health:TestMail_*` | — | H6 |
| T42-06 | The graphs hold 24 hours in memory; the numbers go to the gateway only | `go:workers/platform-health:TestPoints*`; `go:workers/platform-health:TestHandler_*`; `go:workers/platform-health:TestConfig` | — | H4, H8 |
| T42-07 | Only a signed-in person on the server's list, with a confirmed address, gets the page; no key or token does | `go:apps/api-gateway:TestOperator_*` | — | H3, H4 |
| T42-08 | The page: warnings on top, two graphs, one table; no menu item for others | `ts:apps/web-dashboard:src/components/Health.test.tsx::*`; `job:web-dashboard`; `review` | TS | H2 |
| T42-09 | In the running demo the operator sees all programs running, another person gets 403 and a visitor 401; the stopped drift calculation is shown and e-mailed once, and so is its return | `job:demo-health`; `job:demo-running`; `job:demo-full-running` | DK | H2–H9 |
| T42-10 | No third-party screen or metrics server is part of the platform | `cmd:! grep -rliE 'grafana\|prometheus' apps workers packages tools --include='*.go' --include='*.yml' --include='*.yaml' --include='*.ts' --include='*.tsx' --include=Dockerfile --exclude-dir=node_modules` | — | H2 |
| T42-11 | The load test program keeps its speed whatever the answers, counts a time from when the prediction was due, and shows no key | `go:tools/load-test:*` | — | M10 |
| T42-12 | Faster and faster until the platform breaks: every accepted prediction is stored, and one workspace's limit is within reach | `job:load-start`; `job:load-prepare`; `job:load-speed` | DK | M10 |
| T42-13 | One company sends far over its limit: it gets its limit, and the other one loses nothing | `job:load-neighbour` | DK | M10 |
| T42-14 | The drift worker and the queue are stopped during the load: every accepted prediction is stored and counted in the drift results, and no warning is left | `job:load-breakdown`; `job:load-recovered` | DK | M10 |
| T42-15 | The measured numbers are a table for the load test's README; no key is in a log | `job:load-results`; `job:load-finish`; `review` | DK | M10 |
| T42-16 | Every existing suite still passes; the READMEs describe Task 42 | `job:go-all-modules`; `job:go-hygiene`; `cmd:for f in README.md apps/api-gateway/README.md apps/web-dashboard/README.md packages/db-schema/README.md tools/local-dev-stack/README.md tools/load-test/README.md workers/platform-health/README.md; do grep -q 'Task 42' "$f" \|\| exit 1; done` | PG TS | — |
| T42-17 | The owner approves migration `0043` for deployment | `review` | — | H7 |
| T42-18 | The owner approves Task 42 completion | `review` | — | — |
