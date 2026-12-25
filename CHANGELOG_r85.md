# r85 changelog (2026-12-25)

Built from r84 (checkpoint `47218b86…5ef4`) by `build_r85.py`. New checkpoint `7c2ddb2d971035a4feff2891a6d4953589a38865852050941683d348036bfb53`; tree 857 files; changed 22, added 31, removed 0. The verification kits are unchanged.

**Why (Task 42, ADR-0040):** the owner asked for a small Health page in the site's own look (2026-12-25, H1–H9), and for load tests.

## Health page

- `workers/platform-health` (new): asks the queue which background programs are connected and how far each has read, and the database how long waiting jobs have waited. Warnings are e-mailed to the operator once when they begin and once when they end.
- Migration `0043_platform_health.sql` (new, needs its own approval): the login `fddp_health` with two functions that read totals, no table.
- `apps/api-gateway`: `GET /auth/operator/health`, only for a signed-in person on the server's list `OPERATOR_EMAILS`; the session says whether someone is on it.
- `apps/web-dashboard`: the Health page: warnings on top, two graphs, one table. The menu has one more item for the operator, so the header folds a little earlier.
- Demo: one more part (25, and 30 with `--profile full`); the demo user is the operator.

## Load test

- `tools/load-test` (new): a small Go program without other packages. It sends predictions at a fixed or a rising speed and measures the answers. `limits.yml` raises the gateway's speed limits for the test only.
- The limits themselves (50 a second per key, 100 per workspace) do not change. A proposal follows from the measured numbers; the owner decides.

## Notes corrected

- Main README: alerts on concept drift exist since Task 29. `packages/auth-middleware`: the API key management exists since Task 35.

**Harness** (verification repository, `harness-health-load.patch`): `db-0043-health`; the demo step `demo-health`; the new script `load-e2e.sh` with its own job `load` in the full run and a choice in the quick test; checklist `Task_42_Health_page_and_load_tests.md` (18 rows). T40-09 no longer names the last migration; T41-02 counts 18 Dockerfiles; before this it would have failed.

## Local verification (2026-12-25)

- Passed: all tests of the health program (real PostgreSQL 17), the gateway and the load test program; all 255 page tests; structure, links and Markdown; every checklist command that can run here.
- `db-0043-health` passed on the local database. The steps of `demo-health` passed against the real health program, with invented traffic.
- The load test's steps passed against a stand-in for the platform, in real time. A lost prediction and one missing in the drift results are both noticed.
- 12 planted mistakes in the Health page's code and 8 in the load test program are all caught.
- **Not run here:** both in Docker, and every measured speed.

## Expected in the next run

Full run: 700 rows, 0 FAIL; the demo part: 26 steps, the load part: 8 steps, 0 failed.
