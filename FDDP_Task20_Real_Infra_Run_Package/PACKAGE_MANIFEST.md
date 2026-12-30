# PACKAGE_MANIFEST — FDDP_Task20_Real_Infra_Run_Package

> **r90 (2026-12-30):** the gateway ends an unused connection before the program behind it does (see `CHANGELOG_r90.md`). Two settings and their tests are changed. The kits are unchanged. The checkpoint tree still has 906 files.

> **r89 (2026-12-30):** one test of the online version no longer disturbs another (see `CHANGELOG_r89.md`). Only this test file is changed. The kits are unchanged. The checkpoint tree still has 906 files.

> **r88 (2026-12-30):** what the first real runs of the online version and a search through all its files found (see `CHANGELOG_r88.md`). The launchers expect the MinIO build file as it is since r87. The kits are unchanged. The checkpoint tree still has 906 files.

> **r87 (2026-12-29):** Task 47, the online version on one server (`infra/single-server`), with its backups, its restore and migration `0044` (see `CHANGELOG_r87.md`). The notification kit follows the new texts of the e-mails; the other kits are unchanged. The checkpoint tree is now 906 files.

> **r86 (2026-12-25):** a test of the health program no longer depends on what other tests left in the database; the load test's measured numbers, and higher speed limits because of them (200 a second per API key, 400 per workspace); the approval of Task 40 (see `CHANGELOG_r86.md`). The verification kits are unchanged. The checkpoint tree is now 857 files.

> **r85 (2026-12-25):** a Health page for whoever runs the platform, and a load test (Task 42, see `CHANGELOG_r85.md`). The verification kits are unchanged. The checkpoint tree is now 857 files.

> **r84 (2026-12-25):** the demo's gateway starts after the services behind it, and the demo is ready only when all of them answer (Task 41, see `CHANGELOG_r84.md`). The verification kits are unchanged. The checkpoint tree is now 826 files.

> **r83 (2026-12-25):** the operator checks, suspends and resumes a workspace with a command on the server; outdated notes corrected (Task 40, see `CHANGELOG_r83.md`). The verification kits are unchanged. The checkpoint tree is now 826 files.

> **r82 (2026-12-25):** the Python library sends predictions, correct answers and files (Task 46); no service changes (see `CHANGELOG_r82.md`). The verification kits are unchanged. The checkpoint tree is now 821 files.

> **r81 (2026-12-25):** the Settings page manages API keys and the team (Task 45); the RBAC service lists keys and people (see `CHANGELOG_r81.md`). The verification kits are unchanged. The checkpoint tree is now 805 files.

> **r80 (2026-12-25):** the Alerts page sets alert limits and e-mail addresses (Task 44); the notification service lists its channels (see `CHANGELOG_r80.md`). The verification kits are unchanged. The checkpoint tree is now 794 files.

> **r79 (2026-12-24):** the site's texts are short and formal, the decorative picture is gone, and downloaded files and alert e-mails show Indian time too (see `CHANGELOG_r79.md`). The verification kits are unchanged. The checkpoint tree is now 783 files.

> **r78 (2026-12-24):** the site shows times in IST and has a dark mode; the demo's model with the alert can be repaired (see `CHANGELOG_r78.md`). The verification kits are unchanged. The checkpoint tree is now 784 files.

> **r77 (2026-12-24):** the repair worker's model tool does not report its use to its maker (see `CHANGELOG_r77.md`). The verification kits are unchanged. The checkpoint tree is now 779 files.

> **r76 (2026-12-24):** Task 43, model repair (see `CHANGELOG_r76.md`): a worker trains and tests a replacement for a model, a person approves it. Migration `0042`, eight API operations, a Repair page, three demo samples. The verification kits are unchanged. The checkpoint tree is now 779 files.

> **r75 (2026-12-24):** the website's new look (see `CHANGELOG_r75.md`): page layout, colours, drop-downs and charts of the dashboard, and the sign-in page's style. No service, database or API change. The verification kits are unchanged. The checkpoint tree is now 761 files.

> **r74 (2026-12-24):** Task 41 (see `CHANGELOG_r74.md`): the one-command local demo: a Dockerfile per component, its compose file, set-up and sample data; the development stack never looks for its MinIO image in a registry (its pinned compose hash is new). The verification kits are unchanged. The checkpoint tree is now 757 files.

> **r73 (2026-12-24):** Task 39E (see `CHANGELOG_r73.md`): the ingestion service recognises signed-in people also while uploads are off (Task 39E fix). The verification kits are unchanged. The checkpoint tree is now 718 files.

> **r72 (2026-12-24):** Task 39E (see `CHANGELOG_r72.md`): Models page, uploads by signed-in people, separate Sign in and Create account (ADR-0033). The verification kits are unchanged. The checkpoint tree is now 718 files.

> **r71 (2026-12-24):** Task 39D (see `CHANGELOG_r71.md`): the dashboard recognises a downloaded file under Node 22 as well (Task 39D fix). The verification kits are unchanged. The checkpoint tree is now 705 files.

> **r70 (2026-12-24):** Task 39D (see `CHANGELOG_r70.md`): the dashboard shows accuracy up to 90 days back and downloads the results as a CSV file (Task 39D). The verification kits are unchanged. The checkpoint tree is now 705 files.

> **r69 (2026-12-24):** Task 39C (see `CHANGELOG_r69.md`): a model version's stored drift and accuracy results can be downloaded as a CSV file (Task 39C). The verification kits are unchanged. The checkpoint tree is now 696 files.

> **r67 (2026-12-23):** Task 39B (see `CHANGELOG_r67.md`): a baseline may be a window of days that moves every night, and models that predict a number get error metrics (Task 39B). The verification kits are unchanged. The checkpoint tree is now 685 files.

> **r66 (2026-12-23):** fix for run #64 (see `CHANGELOG_r66.md`): an audit-log export without an end time now includes entries of the current second (Task 36). The verification kits are unchanged. The checkpoint tree is now 676 files.

> **r65 (2026-12-23, owner-approved):** Task 39A, alert escalation (see `CHANGELOG_r65.md`): critical settings on alert rules, the alert engine, migration `0039`; ADR-0029; the Task 38 approvals in the docs. The verification kits are unchanged. The checkpoint tree is now 675 files.

> **r63 (2026-12-23, owner-approved):** Task 38, batch upload (see `CHANGELOG_r63.md`): the ingestion service's upload API and worker, migration `0038`, the gateway routes; ADR-0028; the Task 37 approvals in the docs. The verification kits are unchanged. The checkpoint tree is now 670 files.

> **r61 (2026-12-23, owner-approved):** Task 37, usage metering (see `CHANGELOG_r61.md`): the billing service, migration `0037`, the gateway route; ADR-0027; the Task 36 approvals in the docs. The verification kits are unchanged. The checkpoint tree is now 660 files.

> **r60 (2026-12-23, owner-approved):** Task 36, the audit log API and export (see `CHANGELOG_r60.md`): the audit service's API and export worker, migration `0036`, the policy resource `audit_log`, one audit action, the gateway routes; ADR-0026. The verification kits are unchanged. The checkpoint tree is now 641 files.

> **r59 (2026-12-22, owner-approved):** Task 35 close-out, docs only (see `CHANGELOG_r59.md`): ADR-0025 Accepted, `0035` approved for deployment, Task 35 complete. The checkpoint tree is still 634 files.

> **r58 (2026-12-22, owner-approved):** Task 35, workspace settings and API keys (see `CHANGELOG_r58.md`): the RBAC service's tenant and API-key operations, the auth middleware's rotation window, the policy resource `tenant`, four audit actions, migration `0035`, the gateway routes; ADR-0025. The verification kits are unchanged. The checkpoint tree is now 634 files.

> **r57 (2026-12-22, owner-approved):** Task 34 close-out, docs only (see `CHANGELOG_r57.md`): ADR-0024 Accepted, `0034` approved for deployment, Task 34 complete. The checkpoint tree is still 624 files.

> **r56 (2026-12-22, owner-approved):** fix for run #56's T34-11 (see `CHANGELOG_r56.md`): `setup_realm.py` gives the accounts client Keycloak's built-in client scope `kc-admin-api`, which the Admin REST API requires from Keycloak 26.8.2. The verification kits are unchanged. The checkpoint tree is still 624 files.

> **r55 (2026-12-22, owner-approved):** RBAC service diagnostics for run #55's T34-11 (see `CHANGELOG_r55.md`): its Keycloak errors name the step, the HTTP status and Keycloak's error code. The verification kits are unchanged. The checkpoint tree is still 624 files.

> **r53 (2026-12-22, owner-approved):** Task 34, accounts and sign-up (see `CHANGELOG_r53.md`): the RBAC service (invite, role, remove, the gateway's sign-in lookup), migration `0034`, three audit actions, the gateway's lookup and routes, local Keycloak (realm script, theme, Mailpit), ADR-0024; and the dashboard redesign. The verification kits are unchanged. The checkpoint tree is now 624 files.

> **r52 (2026-12-21, owner-approved):** Task 33 close-out, docs only (see `CHANGELOG_r52.md`): ADR-0023 Accepted, `0033` approved for deployment, Task 33 complete. The checkpoint tree is still 596 files.

> **r51 (2026-12-21, owner-approved):** Task 33, the alerts inbox (see `CHANGELOG_r51.md`): `listAlerts` and `updateAlert` in the alert-rule service, migration `0033`, two audit actions, the gateway routes and the dashboard's Alerts view; ADR-0023. The verification kits are unchanged. The checkpoint tree is now 596 files.

> **r50 (2026-12-21, owner-approved):** Task 32 close-out, docs only (see `CHANGELOG_r50.md`): ADR-0022 Accepted, the deployment order approved, Task 32 complete. The checkpoint tree is still 586 files.

> **r48 (2026-12-21, owner-approved):** Task 32, the Reprocess jobs screen (see `CHANGELOG_r48.md`): the dashboard's Reprocess jobs view and a read-only `listBaselines` operation (contract, baseline service, gateway route); ADR-0022; no migration. The verification kits are unchanged. The checkpoint tree is now 586 files.

> **r46 (2026-12-20, owner-approved):** Task 31 close-out, docs only (see `CHANGELOG_r46.md`): ADR-0021 Accepted, `0032` approved for deployment, Task 31 complete. The checkpoint tree is still 577 files.

> **r45 (2026-12-20, owner-approved):** Task 31, narrow the alert engine login (see `CHANGELOG_r45.md`): migration `0032` gives `fddp_alert_engine` one definer function per evaluation step, including its own audit function, and removes its table privileges; ADR-0021. The verification kits run the changed alert engine as `fddp_app`, which may execute all ten functions. The checkpoint tree is now 577 files.

> **r44 (2026-12-20, owner-approved):** Task 30 close-out, docs only (see `CHANGELOG_r44.md`): ADR-0020 Accepted, `0031` approved for deployment, Task 30 complete. The checkpoint tree is still 574 files.

> **r42 (2026-12-19, owner-approved):** Task 30, narrow worker logins (see `CHANGELOG_r42.md`): migration `0031` gives the notification router, dispatch worker, stream worker (OLTP), audit sink and baseline-stats worker logins definer functions and removes their table privileges; ADR-0020. The verification kits run the changed router, dispatch worker, stream worker and audit sink: `fddp_app` may execute their functions (the audit sink runs as `fddp_audit_writer`). The checkpoint tree is now 574 files.

> **r41 (2026-12-19, owner-approved):** Task 29 close-out, docs only (see `CHANGELOG_r41.md`): ADR-0019 Accepted, `0030` approved for deployment, Task 29 complete. The checkpoint tree is still 572 files.

> **r40 (2026-12-19, owner-approved):** Task 29, alerting on concept drift (see `CHANGELOG_r40.md`): concept-drift alert rules, `concept_evaluation_queue` (`0030`) written by the batch worker and evaluated by the alert engine's concept loop, the contract and dashboard client, ADR-0019. The verification kits do not use the concept-alert path. The checkpoint tree is now 572 files.

> **r39 (2026-12-19, owner-approved):** Task 28 close-out, docs only (see `CHANGELOG_r39.md`): ADR-0018 Accepted, `0029` and `timeseries/0008` approved for deployment, Task 28 complete. The checkpoint tree is still 565 files.

> **r37 (2026-12-19, owner-approved):** Task 28, backfill and reprocessing (see `CHANGELOG_r37.md`): the model registry's reprocess endpoints and `reprocess_jobs` (`0029`), the batch worker's backfill pool, `drift_metrics_reprocess` (`timeseries/0008`), the drift endpoint's `reprocess_job_id`, the gateway routes, ADR-0018. The verification kits do not use the backfill path. The checkpoint tree is now 565 files.

> **r36 (2026-12-19, owner-approved):** Task 27 close-out, docs only (see `CHANGELOG_r36.md`): ADR-0017 Accepted, `0028` and `timeseries/0007` approved for deployment, Task 27 complete. The checkpoint tree is still 554 files.

> **r34 (2026-12-18, owner-approved):** fixes for GitHub run #33 (see `CHANGELOG_r34.md`): the audit allowlist accepts `performance_spec` and its update action; a registry test of the real audit payloads. The checkpoint tree is still 554 files.

> **r32 (2026-12-15, owner-approved):** Task 27, ground truth and concept drift (see `CHANGELOG_r32.md`): POST /v1/ground-truth and `ground_truth.raw`, the archival worker's `ground_truth` mode, `performance_spec` (`0028`), the batch worker's ConceptDay, `timeseries/0007`, concept metric names on the drift endpoint, ADR-0017. The verification kits do not use the label path. The checkpoint tree is now 554 files.

> **r30 (2026-12-15, owner-approved):** Task 26 close-out, docs only (see `CHANGELOG_r30.md`): ADR-0016 Accepted, `0027` and `timeseries/0006` approved for deployment, Task 26 complete. The checkpoint tree is still 537 files.

> **r29 (2026-12-15, owner-approved):** Task 26, batch reconciliation (see `CHANGELOG_r29.md`): a Python batch worker under Temporal (authoritative batch 5-min windows, hourly and daily rollups, purge), migrations `0027` and `timeseries/0006`, the drift endpoint's `resolution`, ADR-0016. The verification kits do not use the batch worker. The checkpoint tree is now 537 files.

> **r28 (2026-12-15):** documentation only (see `CHANGELOG_r28.md`): the owner's Task 25 decisions (ADR-0015 Accepted, `0026` and `timeseries/0005` approved for deployment with the corrected order, Task 25 complete). The checkpoint tree is still 517 files.

> **r27 (2026-12-14, owner-approved):** run #26 fixes (see `CHANGELOG_r27.md`): the test-only verifier check in `BeginTx`, no restrictive policy on the `drift_metrics` hypertable (`timeseries/0005`), and tests updated to tenant assertions. The checkpoint tree is now 517 files.

> **r26 (2026-12-14, owner-approved):** Task 25, tenant assertions (see `CHANGELOG_r26.md`): the gateway signs HMAC tenant assertions, the databases verify them (migrations `0026`, `timeseries/0005`), and the request-path logins and the metrics reader see only the verified tenant. ADR-0015. The verification kits keep `fddp_app` (owner decision A3). The checkpoint tree is now 516 files.

> **r25 (2026-12-14):** documentation only (see `CHANGELOG_r25.md`): the owner's Task 24 decisions (ADR-0014 Accepted, session defaults and deployment needs accepted, Task 24 complete). The checkpoint tree is still 503 files.

> **r24 (2026-12-13, owner-approved):** Task 24, browser login (see `CHANGELOG_r24.md`): OIDC sign-in with PKCE and server-side sessions at the API Gateway, the dashboard served on the same origin, ADR-0014. The verification kits do not use the gateway. The checkpoint tree is now 503 files.

> **r23 (2026-12-13):** documentation only (see `CHANGELOG_r23.md`): the owner's Task 23 decisions (ADR-0013 Accepted, `0025` approved for deployment, Task 23 complete). The checkpoint tree is still 493 files.

> **r22 (2026-12-13, owner-approved):** run #21 fix for Task 23 (see `CHANGELOG_r22.md`): Envoy's buffer filter (request bodies above 1 MiB, 413) now runs before `ext_authz`. The verification kits do not use the gateway. The checkpoint tree is still 493 files.

> **r21 (2026-12-13, owner-approved):** run #20 fixes (see `CHANGELOG_r21.md`): Envoy's 501 route for the contract-only operations is split into five, each regex under Envoy's RE2 program-size limit of 100 (checked by a new unit test); the audit kit's S5 now waits until the sink has stored the event before counting (kit re-pinned). The checkpoint tree is still 493 files.

> **r20 (2026-12-12):** run #19 fixes for Task 23 (see `CHANGELOG_r20.md`): Envoy answers the contract-only operations 501 itself (a 5xx from the auth service means 'auth service failed' to Envoy); test and harness fixes. The verification kits do not use the gateway. The checkpoint tree is still 493 files.

> **r19 (2026-12-12):** Task 23, the API Gateway (see `CHANGELOG_r19.md`, ADR-0013): Envoy plus a Go auth service in `apps/api-gateway`, and migration 0025 (the gateway's login, not approved for deployment). The verification kits do not use the gateway. The checkpoint tree is now 493 files.

> **r18 (2026-12-12):** documentation only (see `CHANGELOG_r18.md`): Task 22 complete, ADR-0012 Accepted, migrations 0024 and timeseries 0004 approved for deployment (approval only). The checkpoint tree is still 478 files.

> **r17 (2026-12-12):** run #16 fixes (see `CHANGELOG_r17.md`): migration 0024 also grants the alert-engine evaluator `UPDATE (tenant_id)` on alert_rules (lock-only, for its rule lock); three test fixes. The verification kits keep using fddp_app (unchanged). The checkpoint tree is now 478 files.

> **r16 (2026-12-12):** Task 22, database hardening H-1 (see `CHANGELOG_r16.md`, ADR-0012): one database login per service (migration 0024) and the stream worker's tenant-checking write functions (timeseries 0004). The verification kits keep using fddp_app (unchanged). The checkpoint tree is now 478 files.

> **r15 (2026-12-12):** documentation only (see `CHANGELOG_r15.md`): the owner's Task 21 decisions (SP-28 accepted; ADR-0011 Accepted; migration 0023 approved for deployment; Task 21 complete) recorded in 7 Markdown files of the checkpoint. The tree is still 468 files.

> **r14 (2026-12-11):** kit fix after run #13 (see `CHANGELOG_r14.md`): `nskit consume-dispatch` accepts Task 21's SLACK and PAGERDUTY channel types in its ids-only rule and prints them; Tier R check 35.4 also requires each record's type to equal its dispatch's. Product and checkpoint unchanged (r13).

> **r13 (2026-12-11):** Task 21 (Slack and PagerDuty channels, ADR-0011, migration 0023) ported onto r11 (owner decisions D1-D7, see `CHANGELOG_r13.md`). The Run B kit now also runs the Task 21 Tier R criteria SP-35 to SP-38 on its own tenant after every Task 20 check, against a loopback Slack/PagerDuty contract receiver (never the real providers); `summarize.py` reports them separately (never NS-86 or the exit code). The checkpoint tree is now 468 files.

> **r11 (2026-12-10):** the owner's decisions on review-pack sections A-G (see `CHANGELOG_r11.md`): ADR-0007, ADR-0008 and ADR-0009 Accepted; migrations 0018-0022 approved for deployment (approval only; recorded in the db-schema README's Deployment approval table); Task 19/20 documentation brought up to date. Documentation only; the tree is still 452 files.

> **r10 (2026-12-10):** the owner's 14 CHANGE decisions from the review of the 26 REVIEW rows (see `CHANGELOG_r10.md`): documentation brought up to date (EDD sign-off, root README, CI README, schema-contracts, db-schema, auth-middleware, model-registry, alert-rule and audit READMEs), ADR-0004, ADR-0006 and ADR-0010 Accepted, ADR-0005 accepted as future work, ADR-0007/0008 tenant-consistency wording, and one test comment. No code, migration or contract changes. The tree is still 452 files.

> **r9 (2026-12-10):** one test fix after run #8 (see `CHANGELOG_r9.md`): `TestIntegration_Audit_BaselineCreated` no longer expects the r8 server-managed stats fields in the audit payload, which leaves them out by design. No product behaviour changes. The tree is still 452 files.

> **r8 (2026-12-09):** the owner's decisions on the two open review items and the notification-service tenant check (see `CHANGELOG_r8.md`): migration 0022 (baseline statistics lifecycle, retention-policy format, two least-privileged worker roles and their discovery functions), the new `workers/baseline-stats-worker` (ADR-0010), a tenant-isolated raw-archive retention purge in the archival worker, baseline API status fields (OpenAPI and dashboard client), the active-tenant check in notification-service, and gofmt fixes to two r7 files. The tree is now 452 files.

> **r7 (2026-12-09):** fixes from the Tasks 0-18 code review (22 tickets; see `CHANGELOG_r7.md`): CI path filters and validation loops, a DB-schema/RBAC CI workflow, Kafka reachable from the host, atomic migrations, migration 0021 (tenant-consistent foreign keys, per-tenant SSO subjects, API keys only for active tenants), an active-tenant check for logins, model-registry hardening, ingestion scope and deprecated-version checks, an archival memory cap, baseline fixes, and 400 instead of 500 for credential-like text. The tree is now 431 files.

> **r6 (2026-12-08, owner-approved, option a):** the audit kit's S7 restarted audit-service before Kafka accepted connections (run 5: AE-79 22 PASS, 1 FAIL). `verify-audit-real-infra.sh` now restarts it in S7 the way a supervisor would (wait for Kafka, restart on an early exit). Product code and the checkpoint are unchanged. See `CHANGELOG_r6.md`.

> **r5 (2026-12-08, owner-approved):** `minio/minio:RELEASE.2024-07-16T23-46-41Z` is no longer distributed (Docker Hub repository removed; quay.io gated; dl.min.io 410 Gone), which stopped run 3 at `docker pull`. The checkpoint's Task 3 dev stack now builds the same release from MinIO's official source (`tools/local-dev-stack/minio/Dockerfile`, commit `3535197f`) as `fddp-local/minio:RELEASE.2024-07-16T23-46-41Z`; the launchers build it (instead of pulling) when AE-79 is requested and pin both the compose file and the Dockerfile. The tree is now 417 files. See `CHANGELOG_r5.md`.

> **r4 (2026-12-08, owner-approved):** the checkpoint ZIP now carries two fixes, so the repository rows below that say it is unmodified describe r1–r3 only. (1) NS-83.2 / NS-86: `workers/notification-dispatch-worker` logs broker connection failures as `transient_failure` `stage:fetch` (`consumer.go`, `main.go`; new `broker_hook_test.go`). (2) NS-05: four markdownlint findings fixed in three READMEs (formatting only) and the root duplicate of the EDD added to `.markdownlint-cli2.jsonc` ignores. The tree is now 416 files. See `CHANGELOG_r4.md` at the repository root for hashes.

> **Revision r3 (2026-12-07, owner-approved).** Built from r2 to fix an image-build
> failure: the invalid `replace gopkg.in/yaml.v3 => github.com/go-yaml/yaml v3.0.1+incompatible`
> was removed from the 14 checkpoint `go.mod` files, the two Task 19 kit templates and the NS
> kit template, and the matching `go.sum` lines now name `gopkg.in/yaml.v3 v3.0.1`
> (sum.golang.org values). No Go source changed. Where this manifest says a kit is
> **unchanged**, read: unchanged except that one template line. Also in r3: the dispatch
> snapshot query, the admin password no longer on a `bash -c` command line, and
> `runner/service-control.sh` comments. Full list: `CHANGELOG_r3.md` next to this package.

| Field | Value |
|---|---|
| Purpose | External real-infrastructure verification of Task 20: NS-81 to NS-85, NS-86 (with Task 19 AE-55), optional AE-79, supplementary S-1 to S-6 |
| Design record | `Task_20_External_Verification_Kit_Proposal.md`, SHA-256 `bedd0c1cdbb101822c5e98e7cfe228b51d54121c25dc822489d5e24ec2875bb6`. Approved by the owner with Q1–Q6 and conditions 1–10. Preserved unchanged and **not** copied into this package. |
| Status | **Implemented; not executed on real infrastructure.** NS-81 to NS-86, AE-55 and AE-79 are **NOT RUN**. Task 20 remains **implemented; pending external verification**. |
| Repository | **Not modified.** No application, test, migration, compose, workflow or document file was changed. The checkpoint is used read-only, and its 415-file tree is re-verified before and after every run. |
| Prepared | 2026-10-21; audited and corrected 2026-10-21 (§8) |

## 1. Pinned inputs (verified by both launchers and inside the runner image)

| File | SHA-256 | Origin |
|---|---|---|
| `inputs/feature-drift-platform-task20-a2-applied-pending-verification.zip` | `99acfcd1b19c79cb157b6ec8ad97c0a2bef7886acb506ec62f00ff1ce7e33b39` | Task 20 checkpoint after Amendment A2 (452 files in r8; tree pinned in `runner/checkpoint-tree.sha256`) |
| `inputs/alert-engine-real-infra-verification-kit.zip` | `5834299fdea28d3a09321c7e3b5a699ae8d71ed44e83ceab4bcef50ed63b381d` | Task 19 alert-engine kit, **unchanged** (Run A: AE-65 to AE-68 → AE-55; `aekit` also used by Run B) |
| `inputs/audit-real-infra-verification-kit.zip` | `786cf386276ddb65763d8fc25ca5cea85185880de52e342b01277ecc37a2d5e5` | Task 19 audit kit with the r6 (S7) and r21 (S5) waiting fixes (optional AE-79 only) |

The compose base file is `tools/local-dev-stack/docker-compose.yml`. It is
extracted from the pinned checkpoint ZIP at run time, and its SHA-256
`855ea4c71aa7e913eca0a19d86b95f9063e88e066a714e26a81b051f5bad9644`.
It differs from the Task 19 checkpoint's copy by the changes of r5, r7 and r74.

The previous checkpoint
`feature-drift-platform-task20-implemented-pending-verification.zip`
(`dee29c80…c5a2`) and `FDDP_Task19_Real_Infra_Run_Package.zip` (`dd3fcdef…0cbe`)
remain unchanged in the outputs folder. They are not inputs.

## 2. Files (all new, outside the repository; hashes in `SHA256SUMS.txt`)

The package contains exactly the files allowed by proposal §6.

| Path | Purpose | Origin |
|---|---|---|
| `START_HERE.md` | One-page entry: prerequisites, the commands, where results land | New |
| `RUNBOOK.md` | Steps for Linux, macOS, CI and Windows; isolation; troubleshooting; cleanup; evidence handling | New (replaces Task 19's `WINDOWS_SETUP_AND_RUN.md`) |
| `PACKAGE_MANIFEST.md`, `SHA256SUMS.txt` | This file; the SHA-256 of every other package file | New |
| `run-task20-verification.sh` | Linux, macOS and CI launcher: `preflight`, `build`, `run-a`, `run-b`, `all`, `status`, `down`, `clean`. It also serves the runner's stop/start requests. | New |
| `run-task20-verification.ps1` | Windows launcher with the same steps | New, adapted from the Task 19 PowerShell launcher |
| `compose/ae20-isolated.override.yml` | Run A: internal network; every host port removed (`!reset []`) | New |
| `compose/ns20-isolated.override.yml` | Run B: the same isolation, plus the `mailpit` service (STARTTLS required; its certificate comes from a volume the runner fills) | New |
| `runner/Dockerfile` | Runner image: Go 1.24.7, Python 3.12 with `drift-engine`, `psql`, `curl`. It verifies `SHA256SUMS.txt` (runner and kit files), the inputs and the checkpoint tree. | New, adapted from Task 19 |
| `runner/expected-inputs.sha256`, `runner/checkpoint-tree.sha256` | Pins the three inputs and the 906-file checkpoint tree | New |
| `runner/runner-entrypoint.sh` | `run-a` and `run-b`, steps 0–9: secrets, inputs, services and freshness, prep, identity, kit, tree, sanitize, summary | New, adapted from Task 19 |
| `runner/warm-build.sh` | Builds every Go binary of both runs once, at image build | New, adapted from Task 19 |
| `runner/service-control.sh` | Stop/start allowlist through signal files | **Verbatim** from the Task 19 package, SHA-256 `6e812eef606a7ab67b4ee480250685f9659092d8b42cf5c90ffc06a7845aae99` |
| `runner/sanitize.py` | Redacts every per-run value in the output | **Verbatim** from the Task 19 package, SHA-256 `29e7240b676c682c85386198aca59be4c1484ca7353348fc6935e05e1d0abdbd` |
| `runner/summarize.py` | Computes AE-55 (Run A) and NS-86 (Run B plus Run A); r13: SP-35 to SP-37 and the SP-38 gate, reported separately (never NS-86 or the exit code). Writes `summary.md` and `summary.json`. Never upgrades a result. | New; r13 extended |
| `kit/notification-real-infra-verification-kit/verify-notification-real-infra.sh` | Run B: NS-81 to NS-85 and S-1 to S-6, as in proposal §3.2 and §3.3; r13: Task 21 Tier R SP-35 to SP-38 (tenant D, after every Task 20 check) | New; r13 extended |
| `kit/notification-real-infra-verification-kit/tools/provider.go` | r13: `nskit provider-receiver` (loopback TLS Slack/PagerDuty contract receiver), `provider-report` (§8.2 content re-implemented, sentinels, no secret printed), `conn-watch` (`/proc/net/tcp` connection watch) | New in r13 |
| `kit/notification-real-infra-verification-kit/tools/main.go`, `go.mod.in` | `nskit` (the subcommands are listed in its header). It uses the **shipped** `delivery.VerifySignature`, `DispatchRecordKey`, `DispatchEventID` and `Mailer`, and the dispatch-event protobuf types, from the checkpoint through `replace`. | New |
| `kit/notification-real-infra-verification-kit/README.md` | Processes, order, PASS rule, procedure readings, evidence files, self-test notice | New |
| `inputs/` | The three pinned archives (§1) | Copied unchanged |
| `results/RESULTS_TEMPLATE.md`, `results/runs/README.txt` | The report form; the layout of a run folder | New |
| `ci/github-actions-example.yml` | Example `workflow_dispatch` job for a **separate disposable repository**. It is not added to the FDDP repository, whose `.github/workflows/**` is frozen. | New |
| `SELF_TEST_RESULTS.txt` | Kit self-tests against substitutes, labelled **KIT SELF-TEST ONLY — NOT EVIDENCE** | New |

**Not shipped**, because they are not in the §6 allowlist:

- **A `.dockerignore`.** The build context is the whole package (about 2 MB); the image copies only `SHA256SUMS.txt`, `runner/`, `kit/` and `inputs/`.
- **Optional 127.0.0.1 troubleshooting ports.** No host port is ever published; use `docker logs` or `docker exec`.

## 3. Isolation and safety

| Concern | Mechanism |
|---|---|
| Network | `networks.default.internal: true` and `ports: !reset []` for every service. Both launchers check the merged configuration before starting anything, and refuse a published port or a non-internal network. Images and modules are fetched during `build` only. |
| Targets | The runner hard-codes `postgres`, `timescaledb`, `kafka`, `mailpit` and `minio`, and no environment variable can override them. Each name must resolve to the IP of this project's container (recorded by the launcher in `versions.txt`). Otherwise the mode is "UNVERIFIED STACK (NOT EVIDENCE)", and `summarize.py` turns every result into NOT RUN. |
| Freshness | The launcher refuses existing `fddp-*` containers and existing `fddp-ae20` / `fddp-ns20` volumes and networks, and checks for pre-existing topics. The runner refuses unexpected databases, a non-empty `fddp`, and (Run B) a pre-existing `alerts.triggered` or `notifications.dispatch`. |
| Credentials | Passwords are 28 random letters and digits per run, held only by the launcher process. Containers receive them as `-e NAME` and PostgreSQL through `psql \getenv`. The kit's own values (keyring key, signing secrets, OIDC tokens, code, private keys) live in the runner's tmpfs and are deleted before the output is copied. There is no parameter for an external credential or host. |
| Docker control | The runner has no Docker socket; it runs with `--cap-drop ALL` and `no-new-privileges`. The launcher executes only `docker stop` / `docker start` on `fddp-kafka` (and `fddp-minio` for AE-79), and only for a container of the current project. |
| Migrations | `migrate.sh` runs only inside the disposable PostgreSQL container, on `ae20_prep` / `ae_realinfra_*` (Run A) and `ns20_prep` / `nt_realinfra_*` (Run B). Migrations `0018`–`0020` are never applied elsewhere. |
| Cleanup | `down -v` per project after each run; `down` and `clean` steps; the launchers refuse any other project name |

## 4. Run B dependencies (owner condition 2) — from the code

**Question.** Do NS-81's real alert-engine evaluator and relay need
TimescaleDB, or any service beyond PostgreSQL and Kafka?

**Answer: no.** Run B needs only **postgres + kafka + mailpit**, and Run A
keeps TimescaleDB because AE-65's stream-worker writes there. The
acceptance criteria are unchanged. The evidence comes from the pinned
checkpoint:

1. **Configuration** (`workers/alert-engine/config.go`, `loadConfig`). It reads only:
   - `POSTGRES_HOST`, `POSTGRES_PORT`, `POSTGRES_DB`, `POSTGRES_USER`, `POSTGRES_PASSWORD`;
   - `ALERT_RELAY_POSTGRES_USER`, `ALERT_RELAY_POSTGRES_PASSWORD` (the relay role, on the **same** host and database);
   - `KAFKA_BOOTSTRAP_SERVERS`, `KAFKA_OPERATION_TIMEOUT`;
   - `ALERT_ENGINE_EVALUATOR_ENABLED`, `ALERT_ENGINE_RELAY_ENABLED`, `ALERT_ENGINE_MAX_POLL_RECORDS`, `ALERT_ENGINE_DEFAULT_SUPPRESSION_WINDOW`;
   - `ALERT_RELAY_POLL_INTERVAL`, `DB_OPERATION_TIMEOUT`, `ALERTS_TOPIC_PARTITIONS`, `ALERTS_TOPIC_REPLICATION_FACTOR`.

   There is no `TIMESCALE_*`, Redis, S3/MinIO or bridge variable.
2. **Startup** (`main.go`, `run`). The evaluator opens one pgx pool (`cfg.Postgres`) and one Kafka consumer (`drift.metrics.computed`, group `alert-engine`). The relay opens one pgx pool (`cfg.Relay`) and one producer, and ensures `alerts.triggered`.
3. **Tables** (`repository_pgx.go`, `relay.go`): `alert_rules`, `model_versions`, `alert_rule_evaluations`, `alerts`, `alert_event_outbox` and `alert_engine_quarantine`, plus `audit_outbox` written by `packages/audit` `Recorder.Record` inside the same transaction. These are all OLTP tables from migrations 0001–0019, with no TimescaleDB hypertable. `audit_outbox` delivery to MinIO is a separate relay (AE-79) that Run B does not run.
4. **Measurement source.** NS-81.4 produces `DriftMetricsComputedEvent` records directly with `aekit produce-measurements` (the Task 19 kit's own tool, also used by AE-66 to AE-68). No stream-worker, Python bridge or TimescaleDB is involved. Only AE-65 uses the stream-worker, and that is in Run A.
5. **Other Run B components.** A search of every non-test, non-generated Go file in these modules for `TIMESCALE`, `REDIS`, `MINIO`, `S3_`, `drift_metrics` and `BRIDGE_` finds 0 files:
   - `apps/notification-service`
   - `workers/notification-dispatch-worker`
   - `workers/alert-engine`
   - `packages/notification-delivery`
   - `packages/audit`
   - `packages/auth-middleware`
   - `packages/rbac-policy`
6. **Executed.** In the Run B kit self-test (substitutes, not evidence), the real evaluator and relay produced the 3 NS-81 alerts using only one PostgreSQL 16 cluster and a broker.

**Effect on the design:**

- Run B's stack is postgres, kafka and mailpit. The override still neutralizes the ports of the other base services, which Run B never starts.
- The runner skips step 4 (TimescaleDB prep) in Run B.
- Identity is checked for `postgres`, `kafka` and `mailpit`.

## 5. Mailpit verification (owner condition 3)

**Pin:** `axllent/mailpit:v1.31.3`. That is source tag `v1.31.3`, commit
`ae3d9e20e410bf2af1c1b7292bc3b8491b41b30a`, committed 2026-09-27, more than
two weeks before this package.

**What was verified:**

- **Source** (cloned from `github.com/axllent/mailpit`, tag `v1.31.3`):
  - **STARTTLS configuration:** `--smtp-tls-cert`, `--smtp-tls-key` and `--smtp-require-starttls`, and their environment forms `MP_SMTP_TLS_CERT`, `MP_SMTP_TLS_KEY` and `MP_SMTP_REQUIRE_STARTTLS` (`cmd/root.go`). Also `MP_SMTP_BIND_ADDR`, `MP_UI_BIND_ADDR`, `MP_MAX_MESSAGES` and `MP_DISABLE_VERSION_CHECK`.
  - **Refusal without a certificate:** `config/config.go:459` — "STARTTLS cannot be required without an SMTP TLS certificate and key".
  - **Enforcement:** `internal/smtpd/main.go:284` sets `srv.TLSRequired = config.SMTPRequireSTARTTLS`. `internal/smtpd/smtpd.go:433/497/543` answer "530 5.7.0 Must issue a STARTTLS command first".
  - **REST routes** (`server/server.go`):
    - `GET api/v1/messages` (221)
    - `DELETE api/v1/messages` (223)
    - `GET api/v1/search` (224)
    - `GET api/v1/message/{id}/headers` (233)
    - `GET api/v1/message/{id}/raw` (234)
    - `GET api/v1/info` (242)
  - **Image build:** the image is built by `.github/workflows/build-docker.yml` from the same tag (an Alpine base with `/bin/sh`, entrypoint `/mailpit`, healthcheck `/mailpit readyz`).
- **Release binary, executed here.** The official release asset `mailpit-linux-amd64.tar.gz` of v1.31.3:
  - tarball SHA-256 `e98b9a8d9622417a6988b736f7d3246e94bad4fed48ad3c604e60d72569f8cc7`;
  - `mailpit` binary SHA-256 `7e901e56db7008598963ac590b2f7c9f2b35ae4f36e1fba0285003964ebae21d`; it reports `v1.31.3`;
  - arm64 tarball, downloaded but not executed: `4dc59d428dd94fb9840326ecdff4f49f3f795b3616657fed592436b1a240bb2e`;
  - the project publishes no checksum file.

  Run with a kit-CA certificate and `MP_SMTP_REQUIRE_STARTTLS=true`:
  - it refused to start when STARTTLS was required without a certificate;
  - EHLO advertised STARTTLS;
  - `MAIL FROM` before STARTTLS was answered `530 5.7.0 Must issue a STARTTLS command first`;
  - STARTTLS verified against the kit CA (TLS 1.3);
  - the message was accepted;
  - `GET /api/v1/messages`, `/message/{ID}/raw`, `/message/{ID}/headers`, `/search` and `DELETE /api/v1/messages` all answered as used by the kit.

  The kit self-tests then ran this binary as the SMTP sink, with the FDDP API and worker set to `SMTP_REQUIRE_STARTTLS=true`.
- **Not verifiable here: the image itself.** Docker Hub and ghcr are unreachable from this environment, so the image's registry digest could not be resolved and the image was not run. Mitigations:
  1. The launchers record the pulled image's `RepoDigests` in `versions.txt`.
  2. `FDDP_NS20_MAILPIT_DIGEST` / `-MailpitDigest` makes them refuse any other digest.
  3. Every run executes a **runtime capability probe** (`nskit mailpit-probe`) **against the actual container** before NS-85. The probe checks that STARTTLS is advertised, that plaintext `MAIL` is refused with 530, that STARTTLS verifies with the kit CA, and that the API answers. If the probe fails, B0 fails and every NS result is NOT RUN; 85.1 additionally requires all of them.

`SMTP_REQUIRE_STARTTLS=true` is never relaxed: the kit has no option to change it.

## 6. Procedure readings and adaptations (no acceptance criterion changed)

Details are in `kit/notification-real-infra-verification-kit/README.md`.

1. **NS-83.1–83.2.** The relay ensures its topic at startup and exits when the broker is down, so "stop kafka; start the relay" is impossible as written. The kit:
   - stops the relay;
   - routes the 8 rows (83.1);
   - holds those rows back with `available_at` (now + 1 h), the column the retry schedule uses;
   - starts the relay with the broker up;
   - stops the broker and confirms it is unreachable (`aekit kafka-check` must fail within 15 s);
   - only then releases the rows (`available_at` = now), so they come due during the outage.

   If the outage cannot be confirmed, 83.2 and 83.3 are NOT RUN: a simulated or failed outage is never reported as real.

   The 83.2 checks are unchanged: within 60 s of the stop, attempts ≥ 1, relay `stage:"publish"`, worker `stage:"fetch"`, nothing published while down.
2. **NS-82.2.** "4 new alerts (2 rules × 2 channels)" is read as 4 alerts from 4 new rules, giving 8 dispatches, 8 events and lag 8. Migration 0019 allows one open alert per rule.
3. **NS-82.4.** 2 alerts (4 dispatches); a 5 s receiver delay; D is read after the SIGKILL. If no dispatch is seen in flight, 82.4 is NOT RUN, never PASS.
4. **85.1's "refused by the client".** Shown with the shipped `delivery.Mailer` against a loopback SMTP listener without STARTTLS, in addition to Mailpit's 530.
5. **`smtp-substitute`** (a self-test helper) was not implemented: the pinned Mailpit release binary served as the self-test SMTP sink.

## 7. Checks that remain NOT RUN

Every one of these needs the package to run on a disposable Docker host with registry access.

| Item | Status | Needs |
|---|---|---|
| NS-81, NS-82, NS-83, NS-84, NS-85 | **NOT RUN** | Run B on real apache/kafka:3.7.0, postgres:16-alpine, axllent/mailpit:v1.31.3 |
| NS-86 | **NOT RUN** | NS-81 to NS-85 PASS **and** AE-55 PASS |
| AE-65, AE-66, AE-67, AE-68 → AE-55 (on the Task 20 checkpoint) | **NOT RUN** | Run A on real Kafka, PostgreSQL and TimescaleDB |
| AE-79 (optional; never part of NS-86) | **NOT RUN** | Run A with `INCLUDE_AE79=1` (real MinIO) |
| S-1 to S-6 (supplementary) | **NOT RUN** on real infrastructure | Run B |
| Runner image build and digest of `axllent/mailpit:v1.31.3` | **NOT RUN** | `build` with Docker Hub access |
| Launchers end to end (up, run, signals, down) against a real engine | **NOT RUN** | A Docker daemon (only preflight logic was exercised, with a stand-in `docker` CLI) |

## 8. Audit corrections (2026-10-21)

An independent audit of the delivered package (ZIP SHA-256 `bfc9404a05ea4813417f9da9caa2e38659caad469270c28cb35e482cd9f688d0`) found four defects. All were corrected inside this package; no acceptance criterion changed.

| # | File | Defect | Affected | Correction |
|---|---|---|---|---|
| F1 | `kit/…/verify-notification-real-infra.sh` | The 8 NS-83 rows came due on a fixed timer (40 s after deferral). A slow `docker stop` could let them publish **before** the outage, giving a false 83.2 FAIL. No check proved the broker was actually down. | NS-83 (83.2, 83.3) | The rows are held back, the outage is **confirmed** (`aekit kafka-check` fails within 15 s), and only then are they released. Without a confirmed outage, 83.2 and 83.3 are NOT RUN, never PASS. |
| F2 | `runner/summarize.py` | It trusted the kit's criterion line. A results file saying "NS-8x PASS" with a missing or failing sub-check would have been counted as PASS. | NS-81–NS-85, NS-86 | A criterion is PASS only if the kit line says PASS **and** every required sub-check (81.1–81.7, 82.1–82.4, 83.1–83.4, 84.1–84.4, 85.1–85.4) is present and PASS. Otherwise it is FAIL or NOT RUN. |
| F3 | `run-task20-verification.sh` | Ctrl-C was handled only while the runner ran. A [STOP] or an unexpected error after `compose up` (for example a failed `docker create`) left the stack running, with no cleanup instruction. | Cleanup / isolation | Global INT/TERM trap. An EXIT trap removes the runner and the **active project only** (`fddp-ae20` or `fddp-ns20`) and prints the `down` command. |
| F4 | `run-task20-verification.ps1` | After an error or Ctrl+C, nothing told the user which package resources might remain. | Cleanup guidance | When the launcher does not finish, the `finally` block lists any remaining `fddp-ae20` / `fddp-ns20` / runner resources and the `-Step Down` command. |

The re-validation results are in `SELF_TEST_RESULTS.txt` §9 (KIT SELF-TEST ONLY — NOT EVIDENCE).
