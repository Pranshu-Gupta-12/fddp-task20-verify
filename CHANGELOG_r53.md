# r53 changelog (2026-12-22)

Built from r52 (checkpoint `ba31b2ca…030d`) by `build_r53.py`. New checkpoint `75680c09787ce6e46b37bf61ad69ea4918f6cf47d255ec628cd08cd30790a567`, **624 files** (was 596): 38 changed, 29 added, 1 removed. One migration (`0034`). The verification kits are unchanged.

**Why:** Task 34, accounts and sign-up. Owner decision U1 "own workspace" (2026-12-21); the owner's rule for the rest: follow what is already decided (EDD, ADR-0014, the RBAC policy, the handoff), no new decisions (`FDDP_Next\ACCOUNTS_SIGNUP_SCOPE.md`, U2–U6). The owner said "Yes, build r53". r53 also carries the dashboard redesign already pushed to the public repository (`1f2e11c`): sidebar shell, sign-in screen, recorder-style charts, no development token box (`DevTokenInput.tsx` removed).

| Area | Change |
|---|---|
| Migration `0034_rbac_service_users.sql` | login `fddp_rbac` (fail-closed): `SELECT` on `tenants`; `SELECT`, `INSERT`, `DELETE`, `UPDATE (role)` on `users`; audit insert; restrictive tenant-assertion policies for it; `users.last_sign_in_at`, two partial indexes; definer `rbac_sign_in` (invite first, then the membership used last, then a new workspace as owner; unverified e-mail refused), `EXECUTE` for `fddp_rbac` only; self-check |
| RBAC service (new, `apps/rbac-service`) | `inviteUser`, `updateUserRole`, `deleteUser` (owner only, OIDC only; last-owner rule; audited; Keycloak attributes changed in the same transaction, a Keycloak failure rolls back); `POST /internal/v1/sign-in` for the gateway (shared secret); Keycloak admin client (client credentials, attributes, sign-out); unit tests `TestR34_*`, real-database `TestIntegration_R34_*` |
| Contract | the three user operations: descriptions, BearerAuth, 400/404/409; `User.status` (`invited`, `active`) |
| Audit package | `user.created`, `user.role_changed`, `user.deleted` (id, role, status; never the e-mail or subject) |
| Gateway | `ACCOUNTS_URL` / `ACCOUNTS_TOKEN`: the sign-in lookup at `/auth/callback` (one refresh when the claims differ; `/?signin=verify-email` and `/?signin=no-access` without a session; 503 when the service is down; off by default); the three operations built (28 built, 12 contract-only); Envoy route and cluster `rbac-service`; assertion login `fddp_rbac`; tests `TestAccounts_*`; end-to-end `TestAccountsE2E_SignUpInviteRoleRemove` |
| Dashboard | redesign (see above); the sign-in screen says why after the two redirects and mentions sign-up (`lib/signin.ts`); regenerated client (still eight operations used) |
| Local dev stack | `tools/local-dev-stack/keycloak`: Keycloak 26.8.2 and Mailpit v1.35.1 pinned by digest in their own compose file; `setup_realm.py` (idempotent); login theme `fddp`; `make dev-keycloak-up` / `dev-keycloak-down`; the structure check allows the new module and compose file |
| Docs | ADR-0024 (Proposed), architecture index, READMEs of the root, RBAC service, gateway, dashboard, local dev stack, contract, audit package and db-schema (section and "Awaiting review" row) |

**Harness** (verification repository): new step `accounts-e2e.sh` (real Keycloak with the theme, the repository's realm script, the RBAC service, the gateway, Envoy; Keycloak's own sign-up form; no secret, JWT or e-mail in any log), registered in `run-acceptance.sh`; `db-0034-users` in `db-checks.sh`; `fddp_rbac` password and `module_env` for the RBAC service; `gateway-e2e.sh` builds and starts the RBAC service (every built route is compared with its service); `checker.py` knows the two new jobs; checklist `Task_34_Accounts.md` (T34-01…T34-15).

## Local verification (2026-12-22)

- Before the edits: the working tree equalled the r52 checkpoint (`verify52`) plus the redesign files from the public repository.
- Dashboard (Node 24 here; the package asks for 22): client regenerated with the pinned generator; typecheck clean; vitest 92 passed (12 files); production build OK.
- Go: the RBAC service, the gateway and the audit package format, vet, build (`-mod=readonly`) and unit-test clean on Windows (database and end-to-end tests skip here); the RBAC service's module files equal the alert-rule service's dependencies.
- Docs lint 0 errors (68 files); links 126, 0 broken; structure 111 passed; the 37 static checklist commands pass on r53 (T34-01 and T34-13 fail on r52, as expected); the realm script passes ruff; YAML parses. Harness scripts: `bash -n` OK; Python files parse.
- Build: the extracted checkpoint equals the working tree (624 files; tree manifest 624 OK); package `SHA256SUMS` OK; expected inputs 3/3 OK; the old checkpoint hash appears in no file outside `inputs/`.
- Not run locally (no Docker or PostgreSQL here): `0034`, every database, Keycloak and Envoy test, `db-0034-users`, `gateway-e2e`, `login-e2e`, `accounts-e2e`, Task 20. The Keycloak login theme and sign-up form are first exercised in CI.

## Expected in the next run

485 rows (run #53's 470 plus 15 for Task 34): T34-02…T34-13 PASS, T34-01 PASS + REVIEW, T34-14 and T34-15 REVIEW; 0 FAIL; Task 20 and SP-38 PASS. Most likely to need a fix on the first run: `accounts-e2e` (the theme on Keycloak 26.8.2, the sign-up form's fields, timing of the role change).
