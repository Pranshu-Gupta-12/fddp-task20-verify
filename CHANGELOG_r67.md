# r67 changelog (2026-12-23)

Built from r66 (checkpoint `036afcfd…1fd3`) by `build_r67.py`. New checkpoint `a4e6d16c8a3267545ba6a9abfade018e944c89e4a2c89986bb654a7dec13617d`, **685 files** (was 676): 56 changed, 9 added. Two migrations (`0040`, `timeseries/0009`). The verification kits are unchanged.

**Why:** Task 39B, rolling baselines and regression metrics. From the EDD and earlier decisions (`FDDP_Next\DRIFT_GAPS_SCOPE.md`, H1–H12). The owner said "Yes, build r67". The owner's Task 39A approvals (ADR-0029, `0039`, completion) are also marked in the docs.

| Area | Change |
|---|---|
| Migration `0040_rolling_baselines.sql` | window, refresh and error columns on `baselines` with CHECKs; one definer function for the batch worker, four for the stats worker; `concept_enqueue` takes the regression metrics; refused before `0031`; self-check |
| Migration `timeseries/0009_regression_metrics.sql` | the two concept functions take `mae`, `rmse`, `bias`, `cusum_mae`, `cusum_rmse`; refused before `timeseries/0007` |
| Baseline service | `type: rolling` with `{"days": 7–90}` instead of 501; the window, refresh time and refresh error in the response; audited |
| Baseline-stats worker | computes due windows: exactly those days, an equal share per day over the row cap; the old statistics stay in use until the new ones are stored |
| Batch worker | the nightly batch ends by marking rolling baselines due; regression metrics and their change points |
| Model registry | target task `regression`; a reprocess job with a rolling baseline is 409 |
| Alert-rule, query and dispatch | the new metric names; a rule must suit its target |
| Contract and dashboard | the schemas and names; client regenerated; the reprocess form offers static baselines only |
| Docs | ADR-0030 (Proposed), notes in ADR-0010 and ADR-0016 to ADR-0019, architecture index, READMEs ("Not approved" rows for both migrations) |

**Harness** (verification repository): new step `rolling-regression-e2e.sh`; `db-0040-rolling-baselines` and `ts-0009-regression`; `rolling_baselines_due` in the batch login's function list (`db-0027-batch-role`); registered in `run-acceptance.sh` and `checker.py`; the quick test offers `rolling-regression-e2e`, now the first and default step; checklist `Task_39B_Rolling_baselines_and_regression.md` (T39B-01…T39B-15); T14-03 and T14-09 updated, because rolling baselines no longer answer 501.

## Local verification (2026-12-23)

- Go: gofmt clean; all modules build; the six changed modules vet for Windows and Linux and pass their unit tests, except `TestWorkerStartupFailsClosed` (dispatch worker), which cannot run on Windows and fails the same way on earlier versions. Database tests skip here.
- Python: baseline-stats-worker 85 passed, 8 skipped (they need a database); batch-worker 42 passed; ruff clean.
- Dashboard: client regenerated; typecheck clean; 93 tests pass; production build OK.
- Harness: syntax checks; the Python helpers of `rolling-regression-e2e` were run on local files (copying days, the separate window count, the separate metric computation).
- Docs lint 0 errors; links 158, 0 broken; structure 112 passed; the 49 static checklist commands pass on r67 (T39B-01 and T39B-13 fail on r66, as expected).
- Build: the extracted checkpoint equals the working tree (685 files; tree manifest OK); package `SHA256SUMS` OK.
- Not run locally: both migrations (no PostgreSQL here, so their SQL has not been executed yet), the database tests, `db-0040-rolling-baselines`, `ts-0009-regression`, `rolling-regression-e2e` as a whole, Task 20.

## Expected in the next run

569 rows (554 plus 15 for Task 39B): T39B-02…T39B-13 PASS, T39B-01 PASS + REVIEW, T39B-14 and T39B-15 REVIEW; 0 FAIL. Most likely to need a fix: the two migrations, their checks and `rolling-regression-e2e` (first execution).
