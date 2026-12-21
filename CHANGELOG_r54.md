# r54 changelog (2026-12-22)

Harness only (owner: "Yes, build r54"). The package and the checkpoint stay r53 (`75680c09…a567`, 624 files).

**Why:** run #54 on r53 (REVIEW_PACK BQ) failed two rows, T34-03 and T34-11, both on mistakes in r53's new harness checks; every product check of Task 34 that ran passed.

| File | Change |
|---|---|
| `tasks0-18/db-checks.sh` (`db-0034-users`) | the sign-in comparisons expect `true` / `false`: a boolean concatenated into text is written that way (run #54 expected `t` / `f`) |
| `tasks0-18/accounts-e2e.sh` | the theme check asks for Keycloak's sign-in page with the parameters the client requires (state, nonce, PKCE S256 challenge), as the gateway does; run #54 asked without them, got 400 and read an empty page. On a failure it now prints the HTTP status, the page title, the stylesheets and Keycloak's theme or error log lines |

## Local verification

`bash -n` on both scripts. Not run locally (no Docker or PostgreSQL here): both steps first run in CI. The theme itself and `TestAccountsE2E_SignUpInviteRoleRemove` have not run yet (NOT RUN in run #54).

## Expected in the next run

485 rows, 0 FAIL: T34-03 and T34-11 PASS, the rest as in run #54.
