# r86 (2026-12-25)

Full run #80 on r85 (`3f26ba8`): 700 rows, 30 FAIL, all from one step, `go-hygiene`.
The demo part (26 steps) and the load part (8 steps) passed.

- **Cause:** `TestTotals_WaitingJobs` (`workers/platform-health`) looks for the oldest
  waiting job in the whole database. `go-hygiene` runs every module's tests a second time.
  By then `workers/stream-worker`'s tests had left a baseline dated 2026-09-01 without
  statistics, which counts as a job waiting for more than 100 days.
- **Fix:** the test sets all other workspaces aside inside its own transaction, which is
  rolled back. The program itself and migration `0043` are unchanged.
- `tools/load-test/README.md`: the numbers measured in run #80.
- **Speed limits** (owner, 2026-12-25): 200 predictions a second per API key (was 50) and
  400 per workspace (was 100), each with a burst of two seconds' worth
  (`apps/api-gateway/config.go`, ADR-0013). `TestRateLimitConfig` pins them.
- `tasks0-18/load_e2e.py`: the busy company sends 1,600 a second against the new limit of
  400. The results table says when the fastest speed tried did not break the site.
- `tasks0-18/library_demo.py`, `demo_e2e.py`: 3,000 predictions in the background instead
  of 300. The test counts how often the site answered 429; before, it judged by seconds.
- Task 40's approval is recorded (ADR-0039, `docs/architecture/README.md`, `README.md`).

Expected: 700 rows, 0 FAIL.
