# r56 changelog (2026-12-22)

Built from r55 (checkpoint `be6036ba…0483`) by `build_r56.py`. New checkpoint `b12d8f14b3e2bb13cbe9d796fa3b61b8c81a213cc8ee644b089e3aed74c51dc7`, **624 files**: 4 changed. No migration. The verification kits are unchanged.

**Why:** run #56 (REVIEW_PACK BS) showed the cause of T34-11. The accounts client got a valid token with the right roles, but Keycloak's Admin REST API refused it (401) when reading and signing out a user. Keycloak 26.8.2, the version pinned in CI and the local stack, added an audience check: the Admin REST API accepts only tokens that carry Keycloak's built-in client scope `kc-admin-api`, which Keycloak gives its own admin clients only (Keycloak issue #54748, closed as an intended change). The owner said "no like solve the issue".

**This is a fix.** The scope adds no role: the accounts client still may only view and manage users.

| Area | Change |
|---|---|
| `tools/local-dev-stack/keycloak/setup_realm.py` | gives `fddp-accounts` the default client scope `kc-admin-api` and checks it is assigned; stops with a clear message if the realm has no such scope; runs this step also on an existing realm (local stacks set up before r56) |
| Docs | ADR-0024 deployment step 2, the RBAC service README and the local dev stack README name the requirement |

**Harness** (verification repository): the probe also requires the client-credentials token to carry `kc-admin-api` and prints whether it does. With r55's probe and the new quick test workflow (`fddp-quick-test`, accounts-e2e and its setup only, not acceptance), this is pushed together if the owner agrees.

**Checked after the failing call** (code read, no run): the user save (the probe also tests it and reads the values back), the token refresh after the attributes are set, invite, the invited person joining, the role change reaching the session, the last-owner rule, another tenant's 404, removal ending the session through Keycloak sign-out (the probe tests sign-out too), the audit records. No other problem found.

## Local verification (2026-12-22)

- `setup_realm.py` passes ruff; the probe's Python parses; `bash -n` OK.
- Docs lint 0 errors; links 126, 0 broken; structure 111 passed; the 37 static checklist commands pass on r56.
- Build: the extracted checkpoint equals the working tree (624 files; tree manifest OK); package `SHA256SUMS` OK; expected inputs 3/3 OK; the old checkpoint hash appears in no file outside `inputs/`.
- Not run locally (no Docker or Keycloak here): the scope assignment, the probe, `accounts-e2e`.

## Expected in the next run

485 rows, 0 FAIL, if `kc-admin-api` exists in a realm made on 26.8.2 (the fix found says so for upgraded realms; for a new realm the script stops with a clear message if not).
