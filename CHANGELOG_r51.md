# r51 changelog (2026-12-21)

Built from r50 (checkpoint `c0d0f492…0e43`) by `build_r51.py`. New checkpoint `66287067aa6664da12972f1b56e4d88e13b750c4b3cac84e3d720b396ae652cf`, **596 files** (was 586): 29 changed, 10 added. One migration (`0033`). The verification kits are unchanged.

**Why:** Task 33, the alerts inbox — the agreed last build ticket before the source is published. Owner decisions (`FDDP_Next\ALERTS_INBOX_SCOPE.md`): A1 the alert-rule service serves the alerts API, A2 enriched and paged alerts, A3 RBAC reuses `alert_rule`, A4 the transitions and audit, A5 names and evidence plus a new end-to-end step. The owner said "Yes, build r51".

| Area | Change |
|---|---|
| Migration `0033_alerts_api.sql` | `fddp_alert_rules`: `SELECT` on `alerts`, `UPDATE (status, resolved_at)`; index `idx_alerts_tenant_triggered`; fail-closed on a missing or unsafe login; self-check |
| Contract | `Alert` enriched (model, version, feature, metric, threshold/comparison at trigger, last value, breach count, first/last window); `listAlerts` → `AlertList` (`limit`, `cursor`, `model_version_id`; 400); `updateAlert` documents the transitions and 400/404/409; both human credentials only |
| Alert-rule service | `alerts.go` (types, filter and body validation, handlers), `alerts_pgx.go` (newest-first keyset list with the rule's context; locked update with the A4 transitions and the audit record); routes; unit tests `TestR33_*`; real-database `TestIntegration_R33_AlertsInbox` |
| Audit package | `alert.acknowledged`, `alert.resolved` (`status`, `resolved_at`) |
| Gateway | `GET /v1/alerts`, `PATCH /v1/alerts/{id}` built (OIDC only, `alert_rule` read/update): 25 built, 15 contract-only; Envoy route to the alert-rule service, removed from the 501 route; tests moved from `/v1/alerts` to `/v1/usage` where they needed a contract-only operation; `TestLoginE2E_AlertsInboxAPI` |
| Dashboard | Third tab **Alerts** (`AlertsView`, `lib/alerts.ts`): filters, Load alerts/Load more, context as text, Acknowledge/Resolve, 409 reload, viewer read-only; client wrappers `fetchAlerts`, `changeAlert`; regenerated client; source guards exactly eight operations; tests |
| Docs | ADR-0023 (Proposed), architecture index, READMEs of the root, alert-rule service, gateway, dashboard, contract, audit package and db-schema (section and "Not approved" row) |

**Harness** (verification repository): new step `alerts-e2e.sh` (registered in `run-acceptance.sh`; its secrets added to `sanitize-results.py`); `db-0033-alerts-api` in `db-checks.sh` (and `db-0024-grant-matrix` expects `fddp_alert_rules:alerts:SELECT` and the two update columns); `login-e2e.sh` starts the alert-rule service; `checker.py` knows the two new jobs; checklist `Task_33_Alerts_inbox.md` (T33-01…T33-15).

## Local verification (2026-12-21)

- Before the edits: the working tree equalled the r50 checkpoint (`verify50`).
- Dashboard (Node 24 here; the package asks for 22): client regenerated with the pinned generator; typecheck clean; vitest 86 passed (was 73), three runs; production build OK without the development token UI.
- Go: the alert-rule service, the gateway and the audit package format, vet (Windows and Linux) and unit-test clean (database and end-to-end tests skip here); every module vets clean for Linux; the known Windows-only failures (audit-service `syscall.Kill`, two startup tests) are unchanged.
- Docs lint 0 errors (67 files); links 120, 0 broken; structure 110 passed; the 35 static checklist commands pass on r51 (T33-01 and T33-13 fail on r50, as expected). Harness scripts: `bash -n` OK; Python files parse.
- Build: the extracted checkpoint (`verify51`) equals the working tree (596 files; tree manifest 596 OK); package `SHA256SUMS` OK; expected inputs 3/3 OK; the old checkpoint hash appears in no file outside `inputs/`.
- Not run locally: `0033`, every database, Kafka, Envoy or Keycloak test, `db-0033-alerts-api`, `login-e2e`, `gateway-e2e`, `alerts-e2e`, Task 20.

## Expected in the next run

470 rows (run #51's 455 plus 15 for Task 33): T33-02…T33-13 PASS, T33-01 PASS + REVIEW, T33-14 and T33-15 REVIEW; 0 FAIL; Task 20 and SP-38 PASS.
