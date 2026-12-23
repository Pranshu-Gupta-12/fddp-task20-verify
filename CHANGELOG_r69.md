# r69 changelog (2026-12-24)

Built from r67 (checkpoint `a4e6d16c…617d`; r68 changed the harness only) by `build_r69.py`. New checkpoint `860462040a910da0d90c91499b9ead5a9de5242bbc305c5cf7f23f8bde813ddd`, **696 files** (was 685): 34 changed, 11 added. Two migrations (`0041`, `timeseries/0010`). The verification kits are unchanged.

**Why:** Task 39C, drift results export. The owner chose "Results only" (G3) and said "Yes, build r69"; the rest is from the EDD and earlier decisions (`FDDP_Next\DRIFT_GAPS_SCOPE.md`, J1–J9). The owner's Task 39B approvals (ADR-0030, `0040`, `timeseries/0009`, completion) are also marked in the docs.

| Area | Change |
|---|---|
| Migration `0041_drift_exports.sql` | table `drift_exports` with RLS and the tenant assertion; `fddp_query` reads and creates its jobs and writes audit events; login `fddp_drift_exporter` with five definer functions; fail-closed; self-check |
| Migration `timeseries/0010_metrics_export.sql` | login `fddp_metrics_exporter` with one definer function that reads one tenant's version in pages |
| Query service | `POST /v1/export/drift`, status and download; the export worker loop (own logins, lease, attempts, CSV, 7-day expiry); off by default |
| Gateway | three routes in the auth service and Envoy (44 built operations) |
| Audit | `drift_export.created` |
| Contract and dashboard | the three operations; client regenerated (no screen) |
| Docs | ADR-0031 (Proposed), notes in ADR-0004, ADR-0012 and ADR-0013, architecture index, READMEs ("Not approved" rows for both migrations); raw data export is stated as not built |

**Harness** (verification repository): new step `drift-export-e2e.sh`; `db-0041-drift-exports` and `ts-0010-metrics-export`; two grants added to `fddp_query` in `db-0024-grant-matrix`; the export settings in `gateway-e2e.sh`; passwords and test logins in `run-acceptance.sh`; registered in `checker.py`; the quick test offers `drift-export-e2e` (now the default); checklist `Task_39C_Drift_results_export.md` (14 rows).

## Local verification (2026-12-24)

- Go: gofmt clean; all modules build; query service, gateway and audit vet for Linux; unit tests pass in the query service, gateway, audit, auth-middleware and rbac-policy. Database tests skip here.
- Dashboard: client regenerated; typecheck clean; 93 tests pass; production build OK.
- Harness: syntax checks; the worker accepted the exact settings of `drift-export-e2e` (it stopped only because there is no store here).
- Docs lint 0 errors; links 164, 0 broken; structure 112 passed; the 51 static checklist commands pass on r69 (T39C-01 and T39C-12 fail on r67, as expected).
- Build: the extracted checkpoint equals the working tree (696 files; tree manifest OK); package `SHA256SUMS` OK.
- Not run locally: both migrations (no PostgreSQL here, so their SQL has not been executed yet), the database tests, `db-0041-drift-exports`, `ts-0010-metrics-export`, `drift-export-e2e` as a whole, Task 20.

## Expected in the next run

583 rows (569 plus 14 for Task 39C): T39C-02…T39C-12 PASS, T39C-01 PASS + REVIEW, T39C-13 and T39C-14 REVIEW; 0 FAIL. Most likely to need a fix: the two migrations, their checks and `drift-export-e2e` (first execution).
