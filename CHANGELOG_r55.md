# r55 changelog (2026-12-22)

Built from r53 (checkpoint `75680c09…a567`; r54 was harness only) by `build_r55.py`. New checkpoint `be6036bad752975d1f6a57d11a4372ae5395d3da98457d853fc0968691800483`, **624 files**: 3 changed. No migration. The verification kits are unchanged.

**Why:** run #55 (REVIEW_PACK BR) failed only T34-11: after a verified sign-in the RBAC service's Keycloak call failed (`sign-in: identity provider unavailable`), and nothing showed which call or what Keycloak answered. The owner said "Yes, build r55".

**This is diagnostics, not a fix.** The cause could not be found from the code: the token request, the user read and the user save each match what Keycloak expects, and the same read-then-save as the admin worked in run #55. r55 makes the next run show the failing step.

| Area | Change |
|---|---|
| RBAC service `keycloak.go` | each Keycloak error names the step (`token request`, `get user`, `update user`, `sign out`), the HTTP method and status, and Keycloak's error code (`error` or `errorMessage`), reduced to letters, digits and `. _ - :` and at most 80 characters |
| RBAC service `users_pgx.go` | the log line of an identity error shows that text (it holds no token, secret, subject or e-mail); before it said only "identity provider unavailable" |
| Tests | `TestR34_KeycloakErrorsCarryNoSecret` also checks the step, status and the sanitized code (an address in Keycloak's message loses its `<`, `>` and `@`) |

**Harness** (verification repository): `accounts-e2e.sh` runs a probe after the realm setup, before the services start: on a throw-away user made by the admin, the accounts client's own login gets a client-credentials token, reads the user, saves it with `tenant_id` and `role`, the admin reads them back, and the accounts client signs the user out; it prints each step's HTTP status and Keycloak's error code, whether the token has a subject and which realm-management roles it carries (never the token, a secret or the address), and stops the step with that line if any step fails. On any failure the step also prints Keycloak's recent WARN and ERROR lines.

## Local verification (2026-12-22)

- RBAC service: format, vet, `-mod=readonly` build and unit tests clean (database tests skip here).
- The 37 static checklist commands pass on r55. Harness: `bash -n` OK; the probe's Python parses.
- Build: the extracted checkpoint equals the working tree (624 files; tree manifest OK); package `SHA256SUMS` OK; expected inputs 3/3 OK; the old checkpoint hash appears in no file outside `inputs/`.
- Not run locally (no Docker or PostgreSQL here): the probe and `accounts-e2e`.

## Expected in the next run

485 rows. If the probe fails, `accounts-e2e` stops there with the failing Keycloak step and its status (T34-11 FAIL, with the cause in the log). If the probe passes and the suite still fails, the RBAC service's log names the failing step. If everything passes: 0 FAIL.
