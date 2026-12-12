# r19 changelog (2026-12-12)

r19 was built from r18 (checkpoint `2cd59564…7ded`) by `build_r19.py`. The new checkpoint is
`6b7c8ad384de067efa553c080d4d8e536804fdcdccb6f20f59c6eaf6cf0c0ec7`, with
**493 files**: 8 changed, 15 added, 0 removed.

**Task 23 — API Gateway** (owner decisions G1–G5, 2026-12-12;
`Downloads\FDDP_Next\GW_API_GATEWAY_SCOPE.md`; ADR-0013). Ticket N-3.

## Product

| Area | Change |
|---|---|
| `apps/api-gateway` (new Go module) | **The auth service that Envoy's HTTP `ext_authz` calls**; it reuses `auth-middleware` (API key, OIDC, `RequireActiveTenant`) and `rbac-policy`. It checks, in this order:<br>1. path safety and no `x-fddp-*` header (400);<br>2. exactly one credential (401);<br>3. the route: 404 unknown, 405 wrong method, 501 for the 20 contract-only operations;<br>4. the owning service's own rule for the 17 built operations (401 for a credential kind the service doesn't accept, 403 when the rule refuses);<br>5. the rate limit (429 with `Retry-After`);<br>6. then 200.<br>**Rate limits** are Redis token buckets per tenant and per API key, taken atomically by a Lua script. Defaults: tenant 100/s with burst 200, key 50/s with burst 100. If Redis can't be reached, the limit fails open and the failure is counted in `/healthz`.<br>**Login:** `fddp_gateway`. **New dependencies:** none for the repository; miniredis and yaml.v3 are used by tests only, as in other modules. |
| `apps/api-gateway/envoy/envoy.yaml` (new) | **Config for `envoyproxy/envoy:v1.39.6`**, pinned by digest in the README and the harness. **Path safety:** paths are normalized, slashes merged and escaped slashes rejected. **Edge settings:** `use_remote_address`; `ext_authz` fails closed with 503. **Header forwarding:** only `x-api-key` and `x-fddp-*` go to the auth service, besides Envoy's defaults. **Limits:** 1 MiB bodies; headers with underscores refused. **Routing:** 6 regex/path routes to the service clusters, plus a direct 404. **Also:** no admin interface; access logs carry no credentials. |
| `packages/db-schema/migrations/0025_gateway_role.sql` (new) | Creates `fddp_gateway` with EXECUTE on `lookup_api_key_by_hash(TEXT)` and SELECT on `tenants`, and nothing else. The role check fails closed, as in `0024`. The migration is additive. **Not approved for deployment.** |
| Tests | **Run here:**<br>- the route table vs `openapi.yaml`;<br>- Envoy's routes vs the table, and Envoy safety settings;<br>- every outcome of the auth service;<br>- every built operation × every role and API-key scope vs the service rule;<br>- token buckets (burst, refill, two buckets, Redis down);<br>- configuration.<br>**`gateway_e2e_test.go` (CI only):** through real Envoy, the gateway's decision vs each service's own for 17 operations × 13 kinds of principal; every operation routed; 501/404/405; path and header safety; 413 for oversized bodies; both checks active; rate limit with `Retry-After`. |
| `tools/verify-structure.sh` | `apps/api-gateway/go.mod` added to the allowed modules (109 checks) |
| Docs | ADR-0013 (new); the architecture index; ADR-0005 note (the gateway exists; G-P4 comes with candidate A); the db-schema README (gateway-login section, `0025` row **not approved**); `apps/api-gateway` README (rewritten); `auth-middleware` and `web-dashboard` READMEs; root README (Task 23 paragraph, migrations `0001`–`0025`, Task 24 onward) |

**The Envoy configuration was not run locally**, because there's no Docker here. It is validated and run in CI only.

The decision on `x-fddp-*` headers is implemented as **refuse (400)** rather than strip. Refusing is stricter and visible in tests. ADR-0013 records this, and it is part of the owner's ADR review.

## Harness

- **New `gateway-lib.sh`:**
  - builds the auth service and the OIDC stub;
  - rewrites only the listener address and the cluster endpoints of `envoy.yaml`, and asserts nothing else changed;
  - runs `envoy --mode validate`, then starts the pinned image with `--network host`.
- **New `gateway-e2e.sh`** (step `gateway-e2e`):
  - starts the OIDC stub, the six services on their own logins, the auth service and Envoy;
  - the query service gets its own OIDC client ID, so it can be shown to check by itself;
  - runs the `TestGatewayE2E_*` suite and appends its JSON to the module's results;
  - then stops the auth service and expects 503 from Envoy.
- **New `tools/oidcstub/main.go`:** a throw-away OIDC issuer for the harness only (standard library, loopback only).
- **`run-acceptance.sh`:**
  - sets the `fddp_gateway` password;
  - adds step `db-0025-gateway-role` and step `gateway-e2e`.
- **`db-checks.sh`:** adds `db-0025-gateway-role`, covering:
  - the exact privileges (tables, columns, sequences, definer functions);
  - login probes;
  - fail-closed behaviour in a scratch database.
- **`e2e-chain.sh`:** prediction posts now go through the gateway (Envoy :18100 → auth service → ingestion).
- **`checker.py`:** the new steps need the stack.
- **New checklist `checklists/Task_23_API_gateway.md`** (T23-01…T23-16). A copy is in `FDDP_Task20_Results\checklists\`. Lint: 0 errors.

## Package

- The checkpoint hash is re-pinned.
- The tree manifest is updated (493 files).
- `SHA256SUMS` is regenerated.
- `PACKAGE_MANIFEST.md` has an r19 note.
- There is no kit change: the Task 19/20 kits call the services directly.

## Local verification (2026-12-12)

- **`apps/api-gateway`:** `gofmt`, `go vet` and `go test` pass with 14 tests, both in the working tree and in the extracted checkpoint. The end-to-end tests skip here, as designed.
- **Not run here:** `-race`, which can't run on this Windows machine (other modules fail the same way); CI runs it.
- **Other checks:**
  - `gofmt` clean repo-wide;
  - other modules still build;
  - docs lint: 0 errors (57 files);
  - relative links: 82 checked, 0 broken;
  - structure: 109 passed, 0 failed;
  - checklist lint: 0 errors;
  - `bash -n` on the harness scripts;
  - the OIDC stub builds outside a module;
  - the Envoy config rewrite was dry-run, and it rejects unknown clusters.
- **Build:**
  - the extracted checkpoint equals the working tree;
  - tree manifest 493/493;
  - package `SHA256SUMS` OK;
  - the old checkpoint hash appears in no file outside `inputs/`.

**Not verifiable locally (no Docker):**
- Envoy itself;
- migration `0025` and its checks;
- the gateway end-to-end suite;
- the chain through the gateway.

The first evidence will be the next run.

## Expected in the next run

- **Task 20 unchanged:** NS-86 and AE-55 PASS; AE-79 23/0; Task 21 Tier R PASS.
- **Tasks 0–22:** rows as before.
- **Task 23:** rows PASS, except T23-01, T23-10 and T23-15 (PASS + REVIEW) and T23-16 (REVIEW).

**Risks:**
- Envoy configuration or `ext_authz` behaviour differs from the documentation; the first CI step validates the config.
- A service answers its own checks differently from the route table.
- The rate-limit test is timing-dependent.
