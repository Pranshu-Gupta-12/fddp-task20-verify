# r13 changelog (2026-12-11)

Built from r11 (checkpoint `5e262417…b5bf`; r12 changed only the verification
repository's harness) by `build_r13.py`. New checkpoint
`79bf2821039558fe44a3f98318a358da830326bbf4a5ffd9da612a629e12857a`,
**468 files** (28 changed, 16 added, 0 removed).

**Task 21 (Slack and PagerDuty channels) ported onto r11**, per the owner's
scope decisions D1–D7 (2026-12-11, `Downloads\FDDP_Task21_Port\TASK21_PORT_SCOPE.md`).
Source: `FDDP_Task21_COMPLETE_IMPLEMENTED_PENDING_VERIFICATION.zip`
(`f7e686a3…927e`), built on the A2 checkpoint `4e5ec041…` (= r2).

## Owner decisions applied

| # | Decision |
|---|---|
| D1 | Migration `0021_notification_slack_pagerduty.sql` → **`0023_…`**; ADR-0010 (Slack/PagerDuty) → **ADR-0011** (both numbers were taken by r7/r8) |
| D2 | `Task_21_Scope_Proposal.md` byte-identical (`6929330c…`), excluded from docs lint; ADR-0011, the migration header, the db-schema README and the architecture index state the renumbering |
| D3 | E-1 met (Task 20 accepted); the port is the re-baseline (proposal R-5); the 2026-11-04 code is kept |
| D4 | GovSlack (`slack-gov.com`) stays refused (OD-4 A unchanged) |
| D5 | Tier R SP-35–SP-38 built by extending the Task 20 Run B kit |
| D6 | SP-X-S / SP-X-P (real Slack / PagerDuty smoke) stay BLOCKED |
| D7 | Task 21 checklist graded by the CI job |

## Product (checkpoint)

**Added (16):** the Task 21 files, with renamed `packages/db-schema/migrations/0023_notification_slack_pagerduty.sql`,
`apps/notification-service/testdata/0023_reverse.sql` and `docs/architecture/ADR-0011-slack-pagerduty-channels.md`;
`packages/notification-delivery/{slack,pagerduty}.go` + 4 test files; `apps/notification-service/{api21,migration21,router21,provider_testcreds}_test.go`;
`workers/notification-dispatch-worker/{worker21,provider_testcreds}_test.go`; `docs/architecture/Task_21_Scope_Proposal.md`.

**Changed (28):**

| Group | Files | How |
|---|---|---|
| Untouched by r3–r11 (13) | notification-service `channels.go`, `event.go`, `handlers.go`, `router.go`, `api_test.go` (NS-11), `router_test.go` (NS-25), `helpers_test.go`; worker `config.go`, `dispatch.go`, `event.go`, `helpers_test.go`; `egress.go`; `sdk.gen.ts` | Task 21 version as is (then the renumbering) |
| Changed on both sides (10) | both `main.go`, `openapi.yaml`, `types.gen.ts`, 6 READMEs (notification-service, notification-delivery, dispatch-worker, schema-contracts, db-schema, architecture index) | 3-way merge; 7 clean, 3 README status conflicts resolved by hand; every r11 line kept (checked) |
| Renumbering | the 12 Task 21 Go/SQL files (69 occurrences; test names now `TestSP29_0023…` to `TestSP32_0023…`) | `0021`→`0023`, `ADR-0010`→`ADR-0011` only where they mean Task 21; r7's `0021` and r8's ADR-0010 untouched |
| Status text | ADR-0011 (E-1 met / D3, E-6 / D6, D-S6 / D4, numbering note, consequences); migration `0023` header; db-schema README Task 21 section + "Deployment approval" row `0023` = **Not approved**; architecture index; root README | Stale "Task 19/20 pending" and "0018–0021 not approved" text replaced |
| Lint | `.markdownlint-cli2.jsonc` | proposal added to `ignores` (D2) |
| Migration count | root README, model-registry, audit, auth-middleware READMEs | "up to `0022`" → "`0023`" |
| r11 misses | db-schema README | ADR-0006, ADR-0008, ADR-0009 shown as Proposed → Accepted (owner, 2026-12-10), as in the ADR files |

The dashboard client was regenerated from the merged OpenAPI with the pinned
generator: byte-identical to the merged files.

## Package (Task 20 run package)

| File | Change |
|---|---|
| `kit/…/verify-notification-real-infra.sh` | B0 seeds tenant D and `ownerD`; after every Task 20 check, a Task 21 Tier R phase on tenant D: `t21-*` processes with `FDDP_ENVIRONMENT=test` (worker with loopback `PAGERDUTY_EVENTS_URL`), loopback TLS contract receiver, connection watch; SP-35 (create/verify both channels, 1 real alert → exactly 1 Slack + 1 PagerDuty delivery, §8.2 content, sentinels, no link, lags), SP-36 (SIGKILL while a PagerDuty request is in flight → re-send with identical `dedup_key`; 429 `Retry-After: 3` → 2xx on attempt 2 for both), SP-37 (confirmed broker outage, NS-83 procedure → drain, 0 failed/dead-lettered), SP-38i isolation 38.1–38.4; results lines `SP-35`…`SP-38i` |
| `kit/…/tools/provider.go` (new) | `nskit provider-receiver`, `provider-report` (§8.2 texts re-implemented from the proposal, not taken from the shipped code; routing key compared, never printed), `conn-watch` |
| `kit/…/tools/main.go` | the three subcommands wired in |
| `runner/runner-entrypoint.sh` | passes `VERSIONS_FILE` (launcher `versions.txt`) to the kit |
| `runner/summarize.py` | parses SP-35–SP-37 and SP-38i with required sub-checks; SP-38 gate = SP-35–37 + SP-38i + NS-86 PASS; reported in a separate SUMMARY section; **never changes NS-86 or the exit code**; the stale "Migrations 0018-0020 still need separate deployment approval" sentence now points to the Deployment approval table |
| `kit/…/README.md`, `RUNBOOK.md`, `PACKAGE_MANIFEST.md` | Task 21 Tier R described; migration count |
| checkpoint ZIP, `runner/checkpoint-tree.sha256`, `runner/expected-inputs.sha256`, both launchers, `SHA256SUMS.txt` | re-pinned / regenerated (`provider.go` added) |

## Harness (`fddp-task20-verify`, outside the package)

- `tasks0-18/checklists/Task_21_Slack_PagerDuty_channels.md` (new, D7): SP-01–SP-39 + T21-01…03 (ADR-0011, migration 0023 approval, completion: review). Copy in `FDDP_Task20_Results\checklists\` byte-identical.
- `tasks0-18/checker.py`: `SP-nn` rows; `job:tier-r-SP-3x` from the Run B `summary.json` (5th argument).
- Workflow: the "Evaluate the checklists" step passes the Run B summary.
- `tasks0-18/sanitize-results.py`: no `__pycache__` written into the package when importing its sanitizer.
- `FDDP_Task20_Results\checklists\_tools\checklist_lint.py` (results folder only): accepts `SP-nn` rows.

## Local verification (2026-12-11; Windows, Go 1.24.7, Python venv, Node)

- Go, all 15 modules: gofmt 0; vet / build / test-compile OK except `apps/audit-service`
  (known Windows-only `syscall.Kill`, unchanged since r11).
- `notification-delivery` tests 44/44. `notification-service` 12 PASS, `dispatch-worker`
  9 PASS without a database (DB tests skip locally); 1 failure each = the known
  Windows-only startup tests (binary without `.exe`).
- Docs lint 0 errors (proposal excluded); links 75/0; structure 108/0; OpenAPI valid; 12 YAML files parse.
- Dashboard: client regenerated byte-identical; typecheck 0; 39/39 tests; build OK.
- Kit: `bash -n` OK; `nskit` builds (gofmt, vet clean). The shipped Slack and
  PagerDuty clients against `provider-receiver`: 429 + Retry-After 3 s → transient,
  then delivered; report `text_ok` / `fields_ok` / `routing_key_ok` true; wrong
  severity, wrong key, planted sentinels and unknown ids all detected; `plan_id`
  reset works; dial counters 4 loopback / 0 other.
- `summarize.py` on run #12's Run B output: no SP lines → SP-38 NOT RUN; all PASS
  → SP-38 PASS; a failing sub-check → SP-36 and SP-38 FAIL; NS-86 PASS and exit 0
  in every case.
- Checklist lint: 0 errors against the r13 tree (every Go test reference resolves).
  Checker dry run on run #12 data: 285 rows (243 + 42), Tasks 0–18 rows unchanged.
- Build verification: extracted ZIP == working tree; tree manifest 468/468;
  package SHA256SUMS OK; no old checkpoint hash outside `inputs/`.

**Not verifiable locally (no Docker):** every database test, the kit end to end
(Tier R), `conn-watch` (Linux `/proc`). First evidence = run #13.

## Expected in run #13

Task 20 as before (NS-86, AE-55 PASS, AE-79 23/0). New: SUMMARY "Task 21 Tier R"
section with SP-35–SP-38. Tasks 0–18 + Task 21: 285 rows; the 243 Tasks 0–18 rows
as before; Task 21 rows PASS except SP-28 and T21-01…03 (REVIEW).
