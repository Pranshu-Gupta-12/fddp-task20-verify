# r75 changelog (2026-12-24)

Built from r74 (checkpoint `e7586165…21b6`) by `build_r75.py`. New checkpoint `4ed28ae2b75c0af3e8ca2dce339fbfe36e1cd09eb86e56bc93bce29b47d39565`, 761 files: 4 added, 29 changed. The verification kits are unchanged. No service, database or API change.

**What:** the website's new look (owner, 2026-12-24: professional, on the level of large financial sites; "Save r75, then build … no push").

- Dashboard: a header with the menu instead of the side menu, a drawn picture with the page title, slate and teal colours, thin lines, rounded buttons, a footer; light only.
- Drop-downs where several options can be ticked: features and measures (Drift), measures (Accuracy), status and severity (Alerts).
- Charts with real axes, a value label under the pointer, and one scale for all charts of the same measure.
- Sign-in screen: new headline, "Sign in" and "Create account", what the site watches.
- The Keycloak e-mail and password page has the same style.
- Root README: a new account confirms its e-mail and then chooses a password.

**Harness** (verification repository, `harness-demo-e2e-fix.patch`): the fix after quick test #15, described at the end of `CHANGELOG_r74.md`.

## Local verification (2026-12-24)

- 163 of 163 page tests, type check and build pass on exactly these files; docs lint 0 errors.
- Every signed-in page and the sign-in screen looked at in a browser; Drift, Alerts and sign-in also at phone size.
- Package checked: every hash matches, the checkpoint equals the working tree.
- **Not seen:** the Keycloak e-mail and password page in the new style (needs Docker).

## Expected in the next run

Quick test `demo-e2e`: 20 steps, 0 failed. Full run: 624 rows, 0 FAIL.
