# r60 changelog (2026-12-23)

Built from r59 (checkpoint `6e407a18…cdea7`) by `build_r60.py`. New checkpoint `5faa0ff16281caf2c42d43c200f3edc7d6ec37eb4b925f8512071d0b672e2171`, **641 files** (was 634): 29 changed, 7 added. One migration (`0036`). The verification kits are unchanged.

**Why:** Task 36, the audit log API and export. Owner decisions (2026-12-23): D1 split (usage becomes Task 37), D2 an export gets a status check and a download. Everything else from earlier decisions (`FDDP_Next\AUDITLOG_USAGE_SCOPE.md`, D3–D7). The owner said "Yes, build r60".

| Area | Change |
|---|---|
| Migration `0036_audit_log_api.sql` | logins `fddp_audit_reader` (pointers, tenants, its exports, audit insert; restrictive tenant-assertion policies) and `fddp_audit_exporter` (no table privilege; six definer functions taking the tenant from the stored job); table `audit_exports` with RLS; newest-first index; fail-closed; self-check |
| Audit service | four loops enabled separately (Kafka only for the relay and the sink); new API (`GET /v1/audit-log` with filters and paging, `POST /v1/export/audit-log`, status, download as JSON Lines; owner only, OIDC, active-tenant guard, tenant transaction); export worker (claims jobs, pages rows, writes `exports/<tenant>/<job>.jsonl`, at most 100,000 rows, deletes files after 7 days); new module dependencies on the auth middleware and the RBAC policy (resolved through the Go proxy; `go.sum` updated); unit tests `TestR36_*` |
| RBAC policy | resource `audit_log`, owner `[create, read]` only (third recorded deviation); `validate_policy.py` 5 × 9; test |
| Audit package | `audit_export.created` (the export's filters) |
| Contract | `AuditLogEntry` enriched; list filters; `AuditLogExportRequest`; `ExportJob` enriched; **new** `getAuditLogExport` and `downloadAuditLogExport`; client regenerated |
| Gateway | four operations built (37 built, 5 contract-only); Envoy route and cluster `audit-service`; assertion login `fddp_audit_reader`; tests that used these paths as contract-only examples moved to `/v1/invoices`; `{job_id}` filled in the route tests; end-to-end `TestAuditLogE2E_ListFilterExportDownload` |
| Docs | ADR-0026 (Proposed), architecture index, READMEs of the root, audit service, gateway, RBAC policy, contract, audit and db-schema ("Awaiting review" row) |

**Harness** (verification repository): new step `auditlog-e2e.sh` (OIDC stub, RBAC service to make changes, the audit service with relay, sink, API and export worker on real Kafka and MinIO, gateway, Envoy; no key or secret in any log), registered in `run-acceptance.sh` and `checker.py`; `db-0036-audit-log`; passwords for the two logins; `gateway-e2e.sh` starts the audit service's API (every built route is compared with its service); the quick test workflow offers `auditlog-e2e`; checklist `Task_36_Audit_log.md` (T36-01…T36-13).

## Local verification (2026-12-23)

- Go: every module formats, vets (for Linux) and builds read-only; unit tests pass for audit, RBAC policy, auth middleware, gateway, RBAC service, alert-rule service and the audit service (from a copy without its Windows-only `syscall.Kill` test file). Database, Kafka, MinIO and end-to-end tests skip here.
- Dashboard: client regenerated; typecheck clean; 92 tests pass; build OK.
- Docs lint 0 errors; links 136, 0 broken; structure 111 passed; `validate_policy.py` OK; the 41 static checklist commands pass on r60 (T36-01 and T36-11 fail on r59, as expected).
- Build: the extracted checkpoint equals the working tree (641 files; tree manifest OK); package `SHA256SUMS` OK; expected inputs 3/3 OK; the old checkpoint hash appears in no file outside `inputs/`.
- Not run locally: `0036`, the audit service's API and worker against real services, `db-0036-audit-log`, `auditlog-e2e`, `gateway-e2e` with the audit service, Task 20.

## Expected in the next run

513 rows (500 plus 13 for Task 36): T36-02…T36-11 PASS, T36-01 PASS + REVIEW, T36-12 and T36-13 REVIEW; 0 FAIL. Most likely to need a fix: `auditlog-e2e` (the audit service's first API and worker on the real stack) and `gateway-e2e` (it now starts the audit service).
