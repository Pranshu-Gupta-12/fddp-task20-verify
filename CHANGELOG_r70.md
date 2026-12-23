# r70 changelog (2026-12-24)

Built from r69 (checkpoint `86046204…3ddd`) by `build_r70.py`. New checkpoint `19574b61a9623eec2008f16b229c14643164312f168ec0c1e3b302cd86411d57`, **705 files** (was 696): 23 changed, 9 added. No migration. The verification kits are unchanged.

**Why:** Task 39D, accuracy charts and results download on the dashboard. The owner said "Yes, add charts", chose "Up to 90 days" (K1) and said "Yes, build r70"; the rest is from the EDD and earlier decisions (`FDDP_Next\ACCURACY_CHARTS_SCOPE.md`, L1–L8). The owner's Task 39C approvals (ADR-0031, `0041`, `timeseries/0010`, completion) are also marked in the docs.

| Area | Change |
|---|---|
| Query service | `window` accepts `8d`–`90d` with `resolution=1d` only |
| Contract and client | the longer window; client regenerated |
| Dashboard | Accuracy view (7, 30 or 90 days; category or number; change signal with its level marked; plain names); "Download results" on the Drift and Accuracy views; the phone layout stays within the screen with four tabs |
| Tests | `r39d_window_test.go`, `TestLoginE2E_AccuracyScreenAPI`, 24 new dashboard tests; source guards at eleven operations |
| Docs | ADR-0032 (Proposed), note in ADR-0004, architecture index, READMEs |

**Harness** (verification repository): `login-e2e.sh` turns the export on, starts the export worker, checks its log for secrets and requires the new test to pass; the quick test offers `login-e2e` (now the default) and sets up Node 22; checklist `Task_39D_Accuracy_charts.md` (11 rows).

## Local verification (2026-12-24)

- Go: gofmt and vet clean, unit tests pass in the query service and the gateway. Database and end-to-end tests skip here.
- Dashboard: typecheck clean; 117 tests pass; production build OK. In one run beside five other checks, 6 tests hit their 5-second limit; run alone, all pass and the slowest takes 1.5 s.
- Browser: the built dashboard against a local mock with made-up data and a strict content security policy (light, dark, phone width): charts, change signal and the download worked, no console errors.
- Docs lint 0 errors; links 168, 0 broken; structure 112 passed; the 53 static checklist commands pass on r70 (T39D-01 and T39D-10 fail on r69, as expected).
- Build: the extracted checkpoint equals the working tree (705 files; tree manifest OK); package `SHA256SUMS` OK.
- Not run locally: the database test, `login-e2e`, Task 20.

## Expected in the next run

594 rows (583 plus 11 for Task 39D): T39D-02…T39D-10 PASS, T39D-01 PASS + REVIEW, T39D-11 REVIEW; 0 FAIL. Most likely to need a fix: `login-e2e` (new worker process and test, first execution).
