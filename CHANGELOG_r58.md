# r58 changelog (2026-12-22)

Built from r57 (checkpoint `058ee1db…d436`) by `build_r58.py`. New checkpoint `72cce2490d6faddf8f5f5aab15a9b1aecdd5356607c8bd938c605629328adba2`, **634 files** (was 624): 32 changed, 10 added. One migration (`0035`). The verification kits are unchanged.

**Why:** Task 35, workspace settings and API keys. Owner decision K1 (2026-12-22): a rotated key keeps working for **24 hours**. Everything else from earlier decisions (`FDDP_Next\TENANT_APIKEYS_SCOPE.md`, K2–K6). The owner said "Yes, build r58".

| Area | Change |
|---|---|
| Migration `0035_tenant_settings_api_keys.sql` | `fddp_rbac`: `UPDATE (name, retention_policy)` on `tenants`; `SELECT`, `INSERT`, `UPDATE (revoked_at)` on `api_keys` (no `DELETE`); restrictive tenant-assertion policy on `api_keys` for it; fail-closed; self-check |
| Auth middleware | a key is revoked only once its `revoked_at` has passed; a cached valid result carries that time and is refused from then on; tests `TestAPIKeyRotation_*` |
| RBAC policy | resource `tenant`, owner `[read, update]` only (second recorded deviation); `validate_policy.py` 5 × 8; test |
| RBAC service | `GET/PATCH /v1/tenant`, `POST /v1/api-keys`, `POST /v1/api-keys/{id}/rotate`, `DELETE /v1/api-keys/{id}`; `API_KEY_ROTATION_WINDOW` (default 24h); unit tests `TestR35_*`, real-database `TestIntegration_R35_TenantAndApiKeys` |
| Audit package | `tenant.updated`, `api_key.created`, `api_key.rotated`, `api_key.revoked` (never a key or hash) |
| Contract | the five operations documented (security, 400/404/409); `Tenant.retention_policy`; `ApiKeyCreated.revokes_previous_at`; scopes enum; client regenerated |
| Gateway | five operations built (33 built, 7 contract-only); Envoy route to the RBAC service, the API-key 501 route removed; tests that used these paths as contract-only examples moved to `/v1/usage`, `/v1/invoices`, `/v1/audit-log`; end-to-end `TestAPIKeysE2E_SettingsCreateRotateRevoke`; Task 34's audit e-mail check now reads the payload as text |
| Docs | ADR-0025 (Proposed), architecture index, READMEs of the root, RBAC service, gateway, auth middleware, RBAC policy, contract, audit and db-schema ("Awaiting review" row) |

**Harness** (verification repository): new step `apikeys-e2e.sh` (OIDC stub, gateway with a 5 s key cache, RBAC service with a 1-minute window, ingestion service, Envoy; no key in any log), registered in `run-acceptance.sh` and `checker.py`; `db-0035-api-keys`; `db-0034-users` expects the 0035 grants; the quick test workflow offers `apikeys-e2e`; checklist `Task_35_Tenant_API_keys.md` (T35-01…T35-15).

## Local verification (2026-12-22)

- Go: every module formats, vets and builds (the known Windows-only `syscall.Kill` in audit-service vets clean for Linux); unit tests pass for audit, auth middleware, RBAC policy, RBAC service, gateway, ingestion, query, alert-rule and model-registry services (database, Redis and end-to-end tests skip here).
- Dashboard: client regenerated; typecheck clean; 92 tests pass; build OK.
- Docs lint 0 errors; links 131, 0 broken; structure 111 passed; `validate_policy.py` OK; the 39 static checklist commands pass on r58 (T35-01 and T35-13 fail on r57, as expected).
- Build: the extracted checkpoint equals the working tree (634 files; tree manifest OK); package `SHA256SUMS` OK; expected inputs 3/3 OK; the old checkpoint hash appears in no file outside `inputs/`.
- Not run locally: `0035`, every database, Redis, Envoy and end-to-end test, `db-0035-api-keys`, `apikeys-e2e`, Task 20.

## Expected in the next run

500 rows (485 plus 15 for Task 35): T35-02…T35-13 PASS, T35-01 PASS + REVIEW, T35-14 and T35-15 REVIEW; 0 FAIL.
