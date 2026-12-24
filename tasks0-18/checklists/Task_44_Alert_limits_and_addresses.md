# Task 44 — Alert limits and e-mail addresses

Source: `Downloads\FDDP_Next\ALERT_LIMITS_SCOPE.md` (owner, 2026-12-25: "Yes, build it", Q1–Q8) and ADR-0036 (A1–A6). A person sets on the Alerts page the value at which an alert is raised and the addresses it is sent to. The whole way is proven in the workflow's `demo` job (`job:demo-limits`), where all parts run.

| ID | Requirement | Check | Needs | Source |
|---|---|---|---|---|
| T44-01 | ADR-0036 records the decisions, the limits and the deployment order | `cmd:test -f docs/architecture/ADR-0036-alert-limits-and-addresses-page.md && grep -q 'ADR-0036' docs/architecture/README.md`; `review` | — | A1–A6 |
| T44-02 | The notification service lists the channels in use: newest first, partly hidden, in pages; no removed one and none of another workspace; owner and admin only | `go:apps/notification-service:TestR44_*` | PG | A4 |
| T44-03 | The gateway's route table, Envoy's routes and the contract agree, and both checks decide alike for every kind of person; the committed dashboard client is identical to a fresh generation | `go:apps/api-gateway:TestEnvoyConfig_*`; `go:apps/api-gateway:TestEnvoyRoutes_MatchTheRouteTable`; `go:apps/api-gateway:TestGatewayE2E_DecisionsMatchTheServices`; `job:schema-contracts`; `ts:apps/web-dashboard:src/test/generated-sync.test.ts::*` | PG TS KF RD DK | A4 |
| T44-04 | Limits: only measures and values the service accepts, 0.2 to start with for PSI, accuracy below a value, a reminder; change, turn off, delete, and why a used one stays; no second equal one; viewers only look | `ts:apps/web-dashboard:src/lib/limits.test.ts::*`; `ts:apps/web-dashboard:src/components/AlertSetup.test.tsx::*` | — | A2, A3, A6 |
| T44-05 | E-mail addresses: add, confirm with the code, send a new one, remove; every refusal in plain words; ML engineers and viewers have no access | `ts:apps/web-dashboard:src/lib/emails.test.ts::*`; `ts:apps/web-dashboard:src/components/AlertSetup.test.tsx::*` | — | A5, A6 |
| T44-06 | The dashboard reaches the API through the listed generated operations only | `ts:apps/web-dashboard:src/test/source-guards.test.ts::*` | — | ADR-0004 |
| T44-07 | Through the real gateway: a wrong code does not confirm an address, the right one does; a new limit raises an alert; every confirmed address receives its e-mail; the used limit can only be turned off, an unused one is deleted; a removed address is no longer listed | `job:demo-limits` | DK | A1–A5 |
| T44-08 | Every existing suite still passes; the READMEs describe Task 44 | `job:go-all-modules`; `job:go-hygiene`; `job:web-dashboard`; `job:gateway-e2e`; `cmd:for f in README.md apps/notification-service/README.md apps/api-gateway/README.md apps/web-dashboard/README.md packages/schema-contracts/README.md; do grep -q 'Task 44' "$f" \|\| exit 1; done` | PG TS KF S3 RD DK | — |
| T44-09 | The owner approves Task 44 completion | `review` | — | — |
