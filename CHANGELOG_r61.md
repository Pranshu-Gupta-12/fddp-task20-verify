# r61 changelog (2026-12-23)

Built from r60 (checkpoint `5faa0ff1…2171`) by `build_r61.py`. New checkpoint `aef47bc7daa50d3cc903c3644eff121ad4b7a6b633b9e364b310e840b493fe7f`, **660 files** (was 641): 19 changed, 19 added. One migration (`0037`). The verification kits are unchanged.

**Why:** Task 37, usage metering. Owner decision U1 (2026-12-23): storage is the space used now. Everything else from the EDD and earlier decisions (`FDDP_Next\USAGE_METERING_SCOPE.md`, U2–U7). The owner said "Yes, build r61". The owner's Task 36 approvals (ADR-0026, `0036`, completion) are also marked in the docs.

| Area | Change |
|---|---|
| Migration `0037_usage_metering.sql` | `usage_counters.storage_measured_at`; table `usage_meter_offsets` (RLS, no policy); logins `fddp_usage` (reads `usage_counters` and `tenants`, restrictive tenant-assertion policies) and `fddp_usage_meter` (no table privilege; four definer functions; counts and Kafka offset in one transaction); fail-closed; self-check |
| Billing service (new code) | three loops enabled separately: the meter (`predictions.raw`, group `billing-usage`, each event once), the daily storage measurement (predictions and labels in the raw archive), the API `GET /v1/usage`; unit and database tests |
| Contract | `getUsage` documented (bearer only, 401/403); `UsageSummary.storage_measured_at`; client regenerated |
| Gateway | `GET /v1/usage` built (38 built, 4 contract-only), read on `billing/invoice` (policy file unchanged); Envoy route and cluster `billing-service`; assertion login `fddp_usage`; tests that used `/v1/usage` as the contract-only example moved to `/v1/invoices`; end-to-end `TestUsageE2E_CountsOnceStorageAndRoles` |
| Docs | ADR-0027 (Proposed), architecture index, READMEs of the root, billing service, gateway, contract and db-schema ("Not approved" row); `verify-structure.sh` allows the new module |

**Harness** (verification repository): new step `usage-e2e.sh` (real gateway, ingestion, archival worker, billing service, Kafka, MinIO; the meter is killed with SIGKILL and its Kafka group reset to the start), registered in `run-acceptance.sh` and `checker.py`; `db-0037-usage`; passwords for the two logins; `gateway-e2e.sh` starts the usage API; the quick test offers `usage-e2e`, now the first and default step; checklist `Task_37_Usage.md` (T37-01…T37-13).

## Local verification (2026-12-23)

- Go: gofmt clean; the billing service, gateway and audit service vet for Linux; unit tests pass for the billing service, gateway and RBAC policy (the other modules are unchanged since r60 and were not re-run). Database and end-to-end tests skip here.
- Dashboard: client regenerated; typecheck clean; 92 tests pass.
- Docs lint 0 errors; links 140, 0 broken; structure 112 passed; the 43 static checklist commands pass on r61 (T37-01 and T37-11 fail on r60, as expected).
- Build: the extracted checkpoint equals the working tree (660 files; tree manifest OK); package `SHA256SUMS` OK.
- Not run locally: `0037` (no PostgreSQL here, so its SQL has not been executed yet), the billing service against real services, `db-0037-usage`, `usage-e2e`, `gateway-e2e` with the billing service, Task 20.

## Expected in the next run

526 rows (513 plus 13 for Task 37): T37-02…T37-11 PASS, T37-01 PASS + REVIEW, T37-12 and T37-13 REVIEW; 0 FAIL. Most likely to need a fix: `0037` and `usage-e2e` (first execution).
