# r83 changelog (2026-12-25)

Built from r82 (checkpoint `b7c3b283…ca7a`) by `build_r83.py`. New checkpoint `e9311515d4b0cae7493d34855126408e23d1fb70ffc86e6d97b0c98f8cbd2b10`; tree 821 -> 826 files; changed 43, added 5, removed 0. The verification kits are unchanged.

**Why (Task 40, ADR-0039):** a suspended workspace was refused everywhere, but nothing could suspend one except SQL typed by hand; and several notes called finished work missing. The owner approved the list first ("Yes, build it", 2026-12-25).

## Workspace commands (`apps/rbac-service`)

- `rbac-service workspace check [ID]`, `suspend <ID>`, `resume <ID>`, with the login that runs the migrations. In the demo: `docker compose -f tools/local-dev-stack/docker-compose.demo.yml run --rm workspace …`.
- Every change is in the activity log (`tenant.suspended`, `tenant.resumed`).
- The two unbuilt web operations (`/v1/internal/tenants/…`) left the contract, the gateway and the page's client; their paths answer 404 instead of 501.

## Notes corrected

- Root README ("not here yet", "what exists"), the old database limitation in nine service and worker pages and the db-schema page, and notes that called the gateway, the accounts service, the alert engine or the notification service future work; Makefile and workflow comments.

No migration, service login, permission, worker or page changes.

**Harness** (verification repository, `harness-cleanup.patch`): step `demo-workspace` after `demo-library`; `demo-full` compares the operator's prediction count with the usage page; checklist `Task_40_Cleanup.md` (10 rows).

## Local verification (2026-12-25)

- Tests of the commands, the audit actions and the gateway were watched failing first. All tests of `rbac-service` (on a real PostgreSQL 17), `packages/audit` and `alert-rule-service` pass, and the gateway's tests that need no infrastructure.
- `demo-workspace` practised with the real command and database and a stand-in for the site: it passes, and fails with each of five planted mistakes.
- Page tests 240 of 240, types, production build; docs lint 0 errors; structure 114 of 114; links 201, none broken.
- **Not run here:** the demo in Docker, the real gateway (Envoy), Linux.

## Expected in the next run

Quick test `demo-e2e`: 25 steps, 0 failed. Full run: 682 rows, 0 FAIL.

## After quick test #20 (24 of 25 steps)

`demo-workspace` failed after the workspace had been suspended and resumed: the test read a field `status` that `GET /v1/tenant` does not return (nor did it wait for each service's remembered status). Only the test changed (`demo_e2e.py`, `harness-workspace-test-fix.patch`); the package is the same. The practice run's stand-in now returns the real fields: it failed the same way before the fix and passes after it.
