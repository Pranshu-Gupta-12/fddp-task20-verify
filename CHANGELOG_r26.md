# r26 changelog (2026-12-14)

Built from r25 (checkpoint `dfb897a4…9805`) by `build_r26.py`. New checkpoint
`bfa2d58624fb6ca100f21d46f934c17cf0dc564a7cf1711cdcff15031189e176`,
**516 files** (30 changed, 13 added, 0 removed). The kits are unchanged.

**Why:** Task 25, tenant assertions (G-P4 + ADR-0005 candidate A). The owner's decisions A1–A6 of 2026-12-14 are in `FDDP_Next\GP4_TENANT_ASSERTIONS_SCOPE.md` §5, and the build plan is §6. The owner said "Yes, build r26".

## Product

| Area | Change |
|---|---|
| `packages/auth-middleware/tenant_assertion.go` (new) | **The one assertion format:** `v1.<kid>.<payload>.<mac>`, HMAC-SHA256, no algorithm field; key parsing (`kid:base64`, at least 32 bytes); claims (`tid`, `sub`, `aud`, `iat`, `exp` = +60 s, max 120 s, 128-bit `jti`); a shared test vector computed independently in Python.<br>**`BeginTx`:** picks the assertion for the pool's login, refuses one for another tenant or a header without one for this login, calls `fddp_auth.begin_tenant` first, then makes a read-only transaction read-only; no header = `pool.BeginTx` as before.<br>**`EnableTestAssertionMinting`:** test code only. |
| `packages/auth-middleware/middleware.go`, `tenant_guard.go` | The middleware puts `X-Fddp-Tenant-Assertion` into the request context before authenticating; the active-tenant check opens its transaction with `BeginTx`. |
| `apps/api-gateway` | **`assertion.go` (new):** `ASSERTION_KEYS`, `ASSERTION_TTL` (60 s, max 120 s), `ASSERTION_LOGINS` (default the `0024` logins; query gets two). On an allowed `/v1` request to a built operation the auth service returns one assertion per login of the routed service; none on a refusal or a 501 route; the startup log names the key ID only.<br>**`envoy.yaml`:** `allowed_upstream_headers` gains `x-fddp-tenant-assertion` (clients still cannot send any `x-fddp-*`).<br>**Tests:** signer, config, checker, Envoy safety; the Task 23 decision test gives its direct service calls a test assertion. |
| The six request-path services | Their tenant transactions open with `authmiddleware.BeginTx`. **Query:** reads `drift_metrics_reader_v` once it exists (`drift_metrics` before). **Notification:** the API uses assertions; the router uses `withEventTenantTx` (no assertion) and its own login from `NOTIFICATION_ROUTER_POSTGRES_USER` / `_PASSWORD` (falls back to the main login, as in the pinned kits), and refuses to start as a cut-over login. |
| Migrations | **`0026_tenant_assertions.sql` (new):** `fddp_auth` schema owned by the `NOLOGIN` role `fddp_auth_owner` (keys, `jti_uses` with at most 4 uses, `UNLOGGED` `bindings` keyed by backend and 64-bit transaction ID; `begin_tenant`, `current_tenant`, `put_key`); restrictive `tenant_assertion` policies on 16 tenant tables for the six request-path logins; the new login `fddp_notification_router` with the router's grants; fail-closed role checks.<br>**`timeseries/0005_tenant_assertions.sql` (new):** the same verifier; `pgcrypto`; `drift_metrics_reader_v` (`security_barrier`, verified tenant only); `fddp_metrics_reader` loses every privilege on `drift_metrics` and each existing chunk; a restrictive policy for it as a second line. |
| Service tests | Each service's tests enable test minting from `TEST_ASSERTION_KEY` (`r25_assertion_test.go`; minted assertions skip a scratch database without the verifier). Notification: the key is loaded into the package's scratch database, the router tests run as the router's login, the end-to-end test's dispatch worker as `TEST_DISPATCH_POSTGRES_USER`. Query: the reader tests (D-2, D-3, D-9, T-9) now expect the view, no table or chunk privilege, and no rows for a self-set tenant. |
| Docs | **New** ADR-0015 (Proposed).<br>**Updated:** ADR-0005 (implementation note), the architecture index, the root README (Task 25 "Pending verification"; "Task 26 onward"), the gateway, auth-middleware, query, notification and db-schema READMEs (`0026` and `ts/0005`: not approved). |

## Harness (repository, outside the package)

- **`assertions.py` (new):** `newkey`, `load` (into `fddp`, `fddp_go_test`, `fddp_metrics` with `put_key`), `mint`, and `check`, the new `db-assertions` step:
  - T2 for each cut-over login (self-set tenant: no rows, no write; A's assertion: A's rows only);
  - every refusal of `begin_tenant` (SQLSTATE 28000), four uses then refused, the binding's scope, the read-only switch, no access to the verifier's tables;
  - the reader (no table or chunk privilege or statistics, the view);
  - the logins left on `app.tenant_id`; policy coverage; `0026` fail-closed in scratch databases.
- **`run-acceptance.sh`:** a per-run key (`harness-assertion-key` step), exported as `TEST_ASSERTION_KEY`; the router login's password; the notification module's router and dispatch logins; `db-assertions` after the venv.
- **`gateway-lib.sh`:** the auth service gets `ASSERTION_KEYS`. **`e2e-chain.sh`:** the baselines are inserted as `fddp_baseline` with a minted assertion. **`login-e2e.sh`:** the key is a suite secret; no assertion may appear in a log; the gateway must have signed assertions.
- **`sanitize-results.py`:** the run's key is a sanitizer value. **`checker.py`:** the two new steps need the stack.
- **`checklists/Task_25_Tenant_assertions.md` (new):** T25-01…T25-17 (lint 0 errors; every `go:` reference resolves).

## Local verification (2026-12-14)

- `gofmt` clean; every Go module vets and builds.
- Go tests pass for every module except three that fail **on Windows only**, unchanged code paths: `apps/audit-service` (`syscall.Kill`, also in r25), and the notification service's and dispatch worker's startup tests (they run a built binary without `.exe`). Database tests skip locally (no Docker).
- The Go signer reproduces the Python test vector byte for byte; the harness signer too.
- Docs lint 0 errors (59 files); links 90, 0 broken; structure 109 passed; T23-14, T24-14, T25-01, T25-14 text checks OK; `envoy.yaml` parses; harness `bash -n` and Python compile OK.
- Build: the extracted checkpoint equals the working tree (516 files; tree manifest OK); package `SHA256SUMS` OK; expected inputs 3/3 OK; the old checkpoint hash appears in no file outside `inputs/`.
- **Not run locally:** any SQL. `0026`, `timeseries/0005` and every database test run first in run #26.

## Expected in run #26

- Task 20: NS-86, AE-55 and AE-79 PASS (the kits keep `fddp_app`, A3); Task 21 Tier R: PASS.
- Tasks 0–24 rows as in run #25 (331 rows); Task 25 adds 17 rows (13 automated, 4 owner reviews).
- Likely CI-only issues to watch (scope note §6.8): `SET TRANSACTION READ ONLY` after `begin_tenant`; `pg_current_xact_id()` inside the definer function; a service suite that reads its tables directly as its login; the kits applying `0026` to their own databases.
