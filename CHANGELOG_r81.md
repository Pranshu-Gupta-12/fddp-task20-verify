# r81 changelog (2026-12-25)

Built from r80 (checkpoint `5f797d7f…3934`) by `build_r81.py`. New checkpoint `a39ac896b7d9e513e7e3a5cff3e59690a7bb5746d9d4a77c79651266ea2a3e65`; tree 794 -> 805 files; changed 35, added 11, removed 0. The verification kits are unchanged.

**Why (Task 45, ADR-0037):** a company could not get an API key on the site, so it could upload files but not send live data, and an owner could not add a colleague. The owner approved the list of functions first ("Yes, build it", 2026-12-25).

## Site, new Settings page

- **API keys:** create (send data, read results, or both), shown once with a copy button and an example request, replace (the old one works 24 more hours), revoke (stops within 5 minutes).
- **Team:** invite an address with a role, change the role, remove; the list says who has joined. The page says that no invitation e-mail is sent.
- Owner: both. Admin: keys. ML engineer: sees the keys. Others have no Settings page.
- With seven menu items, the signed-in name is left out of the header on narrower screens.

## Behind it

- RBAC service: `GET /v1/api-keys` (owner, admin, ML engineer; never a key or its hash) and `GET /v1/users` (owner), newest first, in pages. Contract, generated client, the gateway's route table and one Envoy route follow (56 built operations).
- No migration and no new permission.
- Page tests wait up to 5 seconds for an element (`src/test/setup.ts`); one second was too short on a busy computer.
- The approvals of Tasks 41, 43 and 44 are recorded in the documents (already on the public repository).

**Harness** (verification repository, `harness-settings-page.patch`): step `demo-settings` after `demo-limits`; `demo-no-keys` and the sanitizer also cover the keys that step makes; checklist `Task_45_Settings_page.md` (10 rows).

## Local verification (2026-12-25)

- RBAC service on a local PostgreSQL 17 with its own login: 28 passed, among them the 7 new ones, first watched failing.
- Gateway: route table, access checks and Envoy configuration pass; the new cases were watched failing first.
- Page tests 238 of 238, types, production build; docs lint 0 errors; structure 113 of 113; links 186, none broken.
- `demo-settings` practised against a stand-in with the services' rules: it passes, and fails on each of three planted mistakes.
- Looked at with made-up data: both parts in light and dark, at phone width and at 1000, 1024, 1200, 1280 and 1366 pixels.
- **Not run here:** the demo in Docker, the gateway with the real services, a real sign-in.

## Expected in the next run

Quick test `demo-e2e`: 23 steps, 0 failed. Full run: 660 rows, 0 FAIL.
