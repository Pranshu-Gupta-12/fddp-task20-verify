# r24 changelog (2026-12-13)

Built from r23 (checkpoint `eafcf1d1…26c2`) by `build_r24.py`. New checkpoint
`69aa376dc9a192da3c5c87f0dbbb98058a92448a6b62849880429f7a20e2f160`,
**503 files** (21 changed, 10 added, 0 removed). The kits are unchanged.

**Why:** Task 24, browser login (G-P3). The owner's decisions L1–L6 of 2026-12-13 are in `FDDP_Next\GP3_BROWSER_LOGIN_SCOPE.md` §5, and the build plan is §6. The owner said "Yes, build r24".

## Product

| Area | Change |
|---|---|
| `apps/api-gateway/session.go` (new) | **Server-side sessions in Redis.**<br>• Tokens sealed with AES-256-GCM under `SESSION_KEYS` (key IDs; the first one seals, all of them open).<br>• Redis is keyed by the SHA-256 of the 256-bit session ID.<br>• 30 min idle and 12 h absolute limits.<br>• A per-session refresh lock that only its holder releases. |
| `apps/api-gateway/login.go` (new) | `/auth/login`, `/auth/callback`, `/auth/session`, `/auth/logout`:<br>• OIDC authorization code with PKCE S256, `state` and `nonce`, carried in a sealed 10-minute `__Host-` sign-in cookie.<br>• The ID token is verified (issuer, audience, nonce), and the access token with the gateway's own bearer checks.<br>• The session cookie is `__Host-fddp_session`: `HttpOnly`, `Secure`, `SameSite=Lax`.<br>• Refresh happens when less than 60 s is left, one at a time per session; the session ends if the provider refuses the refresh.<br>• Sign-out is same-origin POST only. It revokes the refresh token (RFC 7009) and returns the provider's end-session URL.<br>• No token, code, state or session ID is logged. |
| `apps/api-gateway/check.go` | **The session cookie is a third credential kind,** and exactly one kind is allowed per request.<br>• CSRF: an unsafe method with the cookie must come from `PUBLIC_ORIGIN` (`Origin`, else `Sec-Fetch-Site`), else 403.<br>• `/auth/*` and the dashboard (GET/HEAD outside `/v1`) need no credential.<br>• On allow, a session request returns `Authorization: Bearer <access token>` and `x-envoy-auth-headers-to-remove: cookie` to Envoy.<br>• `/v1` is unchanged. |
| `apps/api-gateway/config.go`, `main.go`, `go.mod` | `LOGIN_CLIENT_ID` (browser login is off when unset), `LOGIN_CLIENT_SECRET`, `PUBLIC_ORIGIN`, `SESSION_KEYS`, `LOGIN_SCOPES`, `SESSION_*`. `go-oidc` and `x/oauth2` become direct requirements; both were already in the module graph, and no module is new. |
| `apps/api-gateway/envoy/envoy.yaml` | **Routing and headers:**<br>• `ext_authz` also receives `cookie`, `origin` and `sec-fetch-site`, and may set `authorization` upstream.<br>• `/auth/*` goes to the auth service.<br>• Unknown `/v1` paths get a direct 404.<br>• Every other path goes to a new `web-dashboard` cluster, with `Content-Security-Policy` (only this origin; no framing), `nosniff`, `X-Frame-Options: DENY` and `Referrer-Policy: no-referrer`.<br>• The access log records `%PATH(NQ)%`, the path without its query string (Envoy 1.39.6 docs). |
| Gateway tests | **New:**<br>• `session_test.go`: keyring, store at rest, expiry, lock.<br>• `login_test.go`: the full flow against an in-process fake provider, callback refusals, session fixation, the CSRF and credential rules, refresh once under concurrency, a refused refresh, sign-out, no secrets in the log, configuration, login disabled.<br>• `login_e2e_test.go`: the real Keycloak suite, which skips outside the harness.<br>**Changed:**<br>• Envoy route and header tests.<br>• The Task 23 path case `/v1/notification-channels/../../models` (normalized to `/models`) now expects the dashboard's 404. |
| `apps/web-dashboard` | **Production sign-in:**<br>• The production build checks `/auth/session`. Signed out, it shows **Sign in** (`/auth/login`); signed in, it shows user, tenant and role (as text) and **Sign out**.<br>• Sign out posts to `/auth/logout` and follows the end-session URL only if it is http(s).<br>• `/v1` calls carry the cookie and **no** `Authorization` header; a 401 returns to Sign in.<br>• New `src/api/session.ts` (the only hand-written requests; the source guards allow exactly these two), `SessionBar`, and `DriftQuery` (shared with development mode).<br>• Styles moved from an inline `<style>` to `src/styles.css`, which the CSP requires.<br>• New tests L-1 … L-7.<br>• The development token UI is unchanged and absent from the build. |
| Docs | **New** ADR-0014 (Proposed).<br>**Updated:**<br>• ADR-0013: G2 and "Not done here" point to Task 24.<br>• the architecture index;<br>• the gateway, web-dashboard, auth-middleware and root READMEs (Task 24 "Pending verification"). |

## Harness (repository, outside the package)

- **`login-e2e.sh` (new, step `login-e2e`):**
  - Keycloak `26.8.2`, pinned by digest `sha256:b12c63c2…ec43`, started by the harness with `start-dev`, HTTP port 18180 and the management port moved to 19180 (MinIO uses 9000).
  - A realm set up through the admin API:
    - a confidential client with PKCE S256 required;
    - access tokens valid for 60 s, refresh-token rotation, and reuse refused;
    - audience `fddp-api`;
    - tenant and role from **admin-only** user attributes (`unmanagedAttributePolicy: ADMIN_EDIT`);
    - four users with random passwords.
  - It seeds a tenant, then starts the registry and the query service (issuer Keycloak), the auth service with browser login on (`SESSION_IDLE_TIMEOUT=20s`, `SESSION_REFRESH_MARGIN=50s`), the static server with the web-dashboard step's build, and Envoy.
  - It runs `TestLoginE2E_*`, appending the results to `go/apps/api-gateway.json`.
  - It then stops everything and checks every log (auth service, services, static server, Envoy, Keycloak): no secret value the run created or saw, and no JWT.
- **`tools/staticsrv` (new):** a stdlib static file server; loopback only; GET and HEAD only; no listings.
- **`gateway-lib.sh`:** also builds `staticsrv`.
- **`gateway-e2e.sh`:** a placeholder page behind the `web-dashboard` cluster.
- **`run-acceptance.sh`:** the new step `login-e2e`, after `gateway-e2e`.
- **`checker.py`:** `login-e2e` needs the stack.
- **`checklists/Task_24_Browser_login.md` (new):** T24-01 … T24-16.
- **`checklists/Task_23_API_gateway.md`:** T23-03 wording (unknown `/v1` paths 404; other paths are the dashboard).
- Copies of both checklists are in `FDDP_Task20_Results\checklists\`.

## Package

- The checkpoint hash is re-pinned.
- The tree manifest (503 files) and `SHA256SUMS` are updated.
- `PACKAGE_MANIFEST.md` has an r24 note.
- There is no kit change.

## Local verification (2026-12-13)

- **`apps/api-gateway`:** `gofmt` clean; `go vet` and `go test` pass. The 13 end-to-end tests skip locally (6 gateway, 7 browser-login), by design.
- **Mutation checks:** removing the nonce comparison, the CSRF rule or the refresh lock each makes its test fail.
- **Docs and checks:**
  - docs lint 0 errors;
  - relative links 85 checked, 0 broken;
  - structure 109 passed, 0 failed;
  - checklist lint 0 errors;
  - `bash -n` on the harness scripts;
  - `staticsrv` vets and builds.
- **Build:**
  - the extracted checkpoint equals the working tree, and the tree manifest verifies;
  - package `SHA256SUMS` OK; expected inputs 3/3 OK;
  - the old checkpoint hash appears in no file outside `inputs/`.

**Dashboard, run locally on the owner's request** (in a copy of the repository, as CI's `web-dashboard` step does; `npm ci` with the lockfile; Node 24 here, the project pins 22, so npm warned about the engine):
- `generate:api`: the generated client is identical to the committed one.
- `typecheck`: 0 errors.
- Vitest: 48 tests in 6 files pass, including L-1 … L-7 and the updated source guards.
- `build`: `dist/index.html` has only an external script and an external stylesheet, with no inline `<style>` or `<script>`; there is no development token UI in `dist`; the bundle has no `eval(`.

**Not run locally:** everything with Docker: Envoy with the new routes, Keycloak, the real sign-in, and the log checks.

## Expected in the next run

- **Task 20:** unchanged.
- **Tasks 0–23:** as in run #23.
- **Task 24 rows:** PASS, except T24-01 and T24-15 (PASS + REVIEW / REVIEW) and T24-16 (REVIEW).
- **New logs:** `logs/login-e2e-envoy.log`.

Expect some first-run problems in the CI-only parts. Keycloak's realm and sign-in form, and Envoy's new routes, can only be exercised there.
