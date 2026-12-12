# Task 21 — Slack and PagerDuty channels, criteria SP-01…SP-39

Source: the approved scope `docs/architecture/Task_21_Scope_Proposal.md` (revision 3, SHA-256 `6929330c…`, kept byte-identical) and `TASK21_ACCEPTANCE_MATRIX.md` of the Task 21 package. Criterion IDs are the originals. Added in r13 (owner decision D7, 2026-12-11).

Owner decisions 2026-12-11 (scope note `FDDP_Task21_Port\TASK21_PORT_SCOPE.md`): D1 the proposal's migration `0021` and ADR-0010 are `0023` and ADR-0011; D2 the proposal stays byte-identical and is excluded from docs lint; D3 the port onto r11 (r13) is the re-baseline, E-1 met; D4 GovSlack stays refused; D5 Tier R runs in the extended Task 20 Run B kit; D6 SP-X-S / SP-X-P (real Slack / PagerDuty smoke) stay **BLOCKED** and are not rows here; D7 this checklist.

Owner decisions 2026-12-12 (review pack section T): **SP-28 ACCEPT as is** (change scope with the recorded deviations); **T21-01 ADR-0011 Accepted**; **T21-02 migration `0023` approved for deployment** (approval only); **T21-03 Task 21 complete** (proposal §17; Tier L and Tier R SP-35 to SP-38 PASS in run #14; not provider-verified).

Tier R rows (`job:tier-r-SP-3x`) read the Task 20 job's Run B `summary.json` (r13 kit): contract receivers on the runner's loopback, never the real providers. They are never Slack or PagerDuty verification.

| ID | Requirement | Check | Needs | Source |
|---|---|---|---|---|
| SP-01 | Creating a Slack channel with a valid incoming-webhook URL → 201, config redacted to `{url_host}`, nothing sent | `go:apps/notification-service:TestSP01_CreateSlackChannel` | PG | SP-01 |
| SP-02 | Invalid Slack URLs → 400 and 0 rows (production rule OD-4 A; the loopback relaxation only with `FDDP_ENVIRONMENT=test`) | `go:packages/notification-delivery:TestSP02_SlackURLValidatorProduction`; `go:packages/notification-delivery:TestSlackURLTestOverride`; `go:apps/notification-service:TestSP02_InvalidSlackURLs` | PG | SP-02 |
| SP-03 | Creating a PagerDuty channel → 201, config `{integration: events_v2}` | `go:apps/notification-service:TestSP03_CreatePagerDutyChannel` | PG | SP-03 |
| SP-04 | Invalid routing keys → 400 and 0 rows (32 printable ASCII, OD-13 A) | `go:packages/notification-delivery:TestSP04_RoutingKeyRule`; `go:apps/notification-service:TestSP04_InvalidRoutingKeys` | PG | SP-04 |
| SP-05 | No 501 for `slack` / `pagerduty`; Task 20 response shapes unchanged (NS-11 updated as the proposal requires) | `go:apps/notification-service:TestSP05_NoNotImplementedAndTask20ShapesUnchanged`; `go:apps/notification-service:TestNS11_SlackPagerDutyNotImplemented` | PG | SP-05 |
| SP-06 | Slack verify: exactly one fixed test message, 200 / 422 / 400, no transaction open, never retried | `go:apps/notification-service:TestSP06_SlackVerify` | PG | SP-06 |
| SP-07 | PagerDuty verify is an administrative confirmation: 0 requests; the §8.1 statement verbatim in OpenAPI, the service README and ADR-0011 | `go:apps/notification-service:TestSP07_PagerDutyAdministrativeConfirmation`; `go:apps/notification-service:TestSP07_PagerDutyStatementVerbatim` | PG | SP-07 |
| SP-08 | Disabled channel → 409; another tenant's channel → the identical 404 | `go:apps/notification-service:TestSP08_DisabledAndForeign` | PG | SP-08 |
| SP-09 | RBAC: 403 before any SQL; API keys → 401 | `go:apps/notification-service:TestSP09_RBACAndAuth` | PG | SP-09 |
| SP-10 | The URL / routing key is sealed (AES-256-GCM, key id, AAD bound to tenant and channel) | `go:apps/notification-service:TestSP10_CredentialEncryption` | PG | SP-10 |
| SP-11 | Audit `.created` / `.verified` counts unchanged in shape; no credential in audit rows or logs | `go:apps/notification-service:TestSP11_Audit` | PG | SP-11 |
| SP-12 | The router routes verified, enabled Slack and PagerDuty channels with a stored credential; unverified or disabled ones get 0 dispatches (NS-25 updated) | `go:apps/notification-service:TestSP12_SP13_RouteSlackAndPagerDuty`; `go:apps/notification-service:TestNS25_NS32_RoutableChannelsTenantWide` | PG KF | SP-12 |
| SP-13 | Dispatch payload channel type SLACK / PAGERDUTY; record key and event-id rules unchanged | `go:apps/notification-service:TestSP12_SP13_RouteSlackAndPagerDuty` | PG KF | SP-13 |
| SP-14 | A credential-less channel row is never routed or sent (`secret_unavailable`) | `go:apps/notification-service:TestSP14_CredentialLessChannelNeverRouted`; `go:workers/notification-dispatch-worker:TestSP21_SecretUnavailable` | PG KF | SP-14 |
| SP-15 | Slack delivery content (§8.2): the template text only, 0 sentinels, no link, length cap, escaping | `go:packages/notification-delivery:TestSP15_SlackTextAndEscaping`; `go:packages/notification-delivery:TestSlackClientSendsOnlyText`; `go:workers/notification-dispatch-worker:TestSP15_SlackDeliveryContent` | PG KF | SP-15 |
| SP-16 | PagerDuty trigger body (§8.2), `dedup_key` `fddp-alert-<alert_id>`, severity mapping | `go:packages/notification-delivery:TestSP16_PagerDutyTriggerBody`; `go:workers/notification-dispatch-worker:TestSP16_PagerDutyDeliveryContent` | PG KF | SP-16 |
| SP-17 | Classification: 2xx delivered; 408, 429, 5xx transient; other 4xx and 3xx permanent | `go:packages/notification-delivery:TestSP17_SlackClassification`; `go:packages/notification-delivery:TestSP17_PagerDutyClientAndClassification`; `go:workers/notification-dispatch-worker:TestSP17_ClassificationRecorded` | PG KF | SP-17 |
| SP-18 | `Retry-After` honoured and capped at 1 hour | `go:workers/notification-dispatch-worker:TestSP18_RetryAfter` | PG KF | SP-18 |
| SP-19 | Dead-lettered at attempt 8 with exactly one event | `go:workers/notification-dispatch-worker:TestSP19_DeadLetter` | PG KF | SP-19 |
| SP-20 | Crash re-send keeps the notification id and `dedup_key`, never concurrently | `go:workers/notification-dispatch-worker:TestSP20_CrashResend` | PG KF | SP-20 |
| SP-21 | An undecryptable credential → `secret_unavailable`, 0 requests | `go:workers/notification-dispatch-worker:TestSP21_SecretUnavailable` | PG KF | SP-21 |
| SP-22 | Redirects not followed; an unknown CA refused; DNS rebinding blocked | `go:packages/notification-delivery:TestSP22_SlackTransportFailures`; `go:packages/notification-delivery:TestSP22_SlackRebindingBlockedOutsideTestEnv`; `go:workers/notification-dispatch-worker:TestSP22_UnknownCA` | PG KF | SP-22 |
| SP-23 | An invalid `PAGERDUTY_EVENTS_URL` stops startup, naming the variable | `go:workers/notification-dispatch-worker:TestSP23_PagerDutyEventsURLConfig`; `go:packages/notification-delivery:TestSP23_PagerDutyEventsURLRule`; `go:packages/notification-delivery:TestSP23_PagerDutyClientConstruction` | — | SP-23 |
| SP-24 | No secret in logs or result columns (Tier L; the Tier R log scan is SP-38's check 38.4) | `go:workers/notification-dispatch-worker:TestSP24_NoSecretsInLogsOrRows`; `go:apps/notification-service:TestSP11_Audit` | PG KF | SP-24 |
| SP-25 | vet, gofmt and the race detector clean in every module | `job:go-all-modules`; `job:go-hygiene` | PG TS RD | SP-25 |
| SP-26 | OpenAPI valid; the dashboard client is byte-identical on regeneration | `job:schema-contracts`; `job:web-dashboard` | — | SP-26 |
| SP-27 | Docs lint clean (the approved proposal excluded, owner decision D2); structure check 0 failures | `job:docs-lint`; `cmd:bash tools/verify-structure.sh` | — | SP-27 |
| SP-28 | Changes confined to the approved scope (proposal §7), none in §18, no build output: the r13 file list in `CHANGELOG_r13.md` | `review` | — | SP-28 |
| SP-29 | `0001`–`0023` apply on a fresh scratch database through `migrate.sh`; a re-run applies nothing | `go:apps/notification-service:TestSP29_0023FreshAndRerun` | PG | SP-29 |
| SP-30 | Upgrading a populated database preserves every row; only the two constraints change | `go:apps/notification-service:TestSP30_0023UpgradePreservesData` | PG | SP-30 |
| SP-31 | Constraint behaviour; an unexpected definition aborts `0023` with no change | `go:apps/notification-service:TestSP31_0023ConstraintBehaviour` | PG | SP-31 |
| SP-32 | The reverse script restores the exact catalog; it refuses while Slack or PagerDuty dispatches exist | `go:apps/notification-service:TestSP32_0023Reverse` | PG | SP-32 |
| SP-33 | The harness touches only the scratch databases it created | `go:apps/notification-service:TestSP33_ScratchOnlyGuard` | PG | SP-33 |
| SP-34 | Every existing suite still passes | `job:go-all-modules`; `job:python-projects`; `job:web-dashboard` | PG TS RD | SP-34 |
| SP-35 | Tier R: a real alert reaches one verified Slack and one PagerDuty channel through real `alerts.triggered` and `notifications.dispatch`; exactly one delivery each, §8.2 content, 0 sentinels; lags 0 | `job:tier-r-SP-35` | PG KF | SP-35 |
| SP-36 | Tier R: a crash re-send carries the identical `dedup_key`; a 429 with `Retry-After` then 2xx → delivery on attempt 2; 0 quarantined | `job:tier-r-SP-36` | PG KF | SP-36 |
| SP-37 | Tier R: a confirmed broker outage while dispatching → full drain, 0 `failed_permanent`, 0 `dead_lettered` | `job:tier-r-SP-37` | PG KF | SP-37 |
| SP-38 | Tier R gate: SP-35 to SP-37 PASS, Task 20 NS-86 PASS (same run), isolation checks PASS (internal network, `FDDP_ENVIRONMENT=test` everywhere, 0 non-loopback connections, no credential in any log). Never provider verification | `job:tier-r-SP-38` | PG KF | SP-38 |
| SP-39 | Test-environment provider lock: loopback only, 0 non-loopback dials, no credential literal outside the synthetic-credentials helper | `go:packages/notification-delivery:TestSP39_ProviderLockAddressRule`; `go:packages/notification-delivery:TestSP39_ProviderLockRefusesPublicInTestEnv`; `go:packages/notification-delivery:TestSP39_NoCredentialLiteralsAndNoProviderEgress`; `go:apps/notification-service:TestSP39_NoCredentialLiteralsOutsideHelper`; `go:workers/notification-dispatch-worker:TestSP39_ProviderIsolation` | PG KF | SP-39 |
| T21-01 | ADR-0011 accepted or amended (currently Proposed) | `review` | — | §17 |
| T21-02 | Migration `0023` approved for deployment or not (currently not approved; disposable databases only) | `review` | — | OD-15 |
| T21-03 | The owner approves Task 21 completion (proposal §17 item 4) | `review` | — | §17 |
