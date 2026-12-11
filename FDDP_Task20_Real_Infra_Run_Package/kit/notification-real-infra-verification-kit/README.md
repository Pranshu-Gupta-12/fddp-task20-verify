# notification-real-infra-verification-kit (Task 20, NS-81 to NS-85; Task 21, SP-35 to SP-38)

This kit is Run B of `FDDP_Task20_Real_Infra_Run_Package`. It implements
§3.2 and §3.3 of `Task_20_External_Verification_Kit_Proposal.md`, which the
owner approved with Q1–Q6. It is **not** part of the repository.

The runner container normally starts it (`runner/runner-entrypoint.sh run-b`).
Running it by hand needs every variable listed in the script header.

## What runs, and against what

All binaries are built from the pinned Task 20 checkpoint with
`-mod=readonly` and `GOPROXY=off`. Each process starts with a clean
environment (`env -i`), and only the variable **names** are recorded in
`env-names.txt`.

| Process | Built from | Role |
|---|---|---|
| `api` | `apps/notification-service` (`NOTIFICATION_API_ENABLED` only) | Channel API, OIDC, with `FDDP_ENVIRONMENT=test` and `NOTIFICATION_EGRESS_TEST_OVERRIDE=true` (Q1) |
| `router` | `apps/notification-service` (router only) | Group `notification-router` on real `alerts.triggered` |
| `relay` | `apps/notification-service` (relay only) | Creates and publishes to real `notifications.dispatch` (`NOTIFICATIONS_TOPIC_PARTITIONS=4`, RF 1; Q5) |
| `worker` | `workers/notification-dispatch-worker` | Group `notification-dispatch`; `NOTIFICATION_CLAIM_TTL=35s` (the minimum) |
| `ae-evaluator`, `ae-relay` | `workers/alert-engine` (Task 19, unchanged) | Real alerts from `drift.metrics.computed` to `alerts.triggered` |
| `api-noverride` | `apps/notification-service` | S-3 only: production egress mode (no override, no `FDDP_ENVIRONMENT`) |
| `oidc` | `nskit oidc` | Local test-only issuer on `127.0.0.1:18443` |
| `receiver` | `nskit https-receiver` | Real TLS receiver on `127.0.0.1:18444` (Q2): a standalone process, not `httptest` |
| `untrusted-receiver` | `nskit https-receiver` | S-2 only: a certificate from an unknown CA, on `127.0.0.1:18445` |

The real services are fixed by the runner: Kafka `kafka:9092`
(apache/kafka:3.7.0), PostgreSQL `postgres:5432` (postgres:16-alpine) and
Mailpit `mailpit:1025` (SMTP with STARTTLS required) plus `mailpit:8025`
(REST API).

**Trust.** The API and the worker trust only the run's ephemeral kit CA,
through `SSL_CERT_FILE` and `SSL_CERT_DIR`; that directory holds the CA
certificate alone. TLS verification is never disabled. Mailpit's
certificate (SAN `mailpit`) and the receiver's (SAN `127.0.0.1`,
`localhost`) are issued by that CA, whose private key exists only in
`nskit gen-pki`'s memory.

**SMTP.** The API and the worker run with `SMTP_REQUIRE_STARTTLS=true`,
and Mailpit runs with `MP_SMTP_REQUIRE_STARTTLS=true`. Neither setting is
ever relaxed.

## Order and PASS criteria

The order and the PASS criteria are exactly §3.2:

1. **B0 setup:** build; fresh topics; scratch database `nt_realinfra_<epoch>` with every migration in the checkpoint via `migrate.sh` (0001–0023 in r13); PKI; Mailpit probe; issuer; receivers; API.
2. NS-84.
3. NS-85.
4. NS-81.
5. NS-82.
6. NS-83.
7. S-1 to S-6.
8. NS-84.4, which depends on S-2.
9. r13: Task 21 Tier R, SP-35 to SP-38 (below).

If B0 fails, every NS sub-check is **NOT RUN**.

A criterion is **PASS** only if every one of its sub-checks passes (84.1–84.4, 85.1–85.4, 81.1–81.7, 82.1–82.4, 83.1–83.4). If any sub-check FAILs, the criterion is FAIL. Otherwise any sub-check that is NOT RUN makes the criterion NOT RUN.

S-1 to S-6 are reported only and never count towards a PASS.

**Task 21 Tier R (r13, owner decision D5, 2026-12-11).** After every Task 20
check, on its own tenant D (so no NS or S count changes), the kit:

- replaces the long-running processes with `t21-*` instances started with
  `FDDP_ENVIRONMENT=test` (the worker also gets a loopback
  `PAGERDUTY_EVENTS_URL`) and starts `nskit provider-receiver` on
  127.0.0.1:18446 (a TLS **contract receiver** for Slack and PagerDuty: it
  emulates FDDP's reading of the provider documentation, ADR-0011, and is
  never the provider) and `nskit conn-watch`;
- **SP-35:** creates and verifies one Slack channel (`send_test_message`: one
  fixed test message) and one PagerDuty channel (administrative
  confirmation: nothing sent); one real alert (sentinel values in every other
  alert and rule field) gives exactly one Slack and one PagerDuty dispatch,
  each delivered with exactly one request whose body equals the §8.2
  templates (re-implemented in `provider.go`, not taken from the shipped
  code), with 0 sentinels and no link; lags 0;
- **SP-36:** SIGKILLs the worker while a PagerDuty request is in flight: the
  re-send carries the identical `dedup_key`; then a 429 with `Retry-After: 3`
  followed by 2xx gives delivery on attempt 2 for both types; 0 quarantined;
- **SP-37:** stops the real broker while Slack/PagerDuty dispatches are due
  (the NS-83 procedure: rows held back until the outage is confirmed); after
  recovery everything drains, 0 `failed_permanent`, 0 `dead_lettered`;
- **SP-38 isolation (SP-38i: 38.1–38.4):** internal network (launcher
  `versions.txt`), `FDDP_ENVIRONMENT=test` for every process of the phase,
  0 connections to anything but loopback and the stack's containers
  (conn-watch), no Task 21 credential in any service log.

`runner/summarize.py` computes the SP-38 gate (SP-35 to SP-37 PASS, NS-86
PASS, SP-38i PASS). Task 21 results never change NS-86 or the exit code. The
Slack URL, its path, the routing key and tenant D's token are per-run values
in tmpfs, redacted from the evidence by the runner. Nothing here contacts
Slack or PagerDuty, and SP-38 is never provider verification (SP-X stays
BLOCKED, owner decision D6).

The kit writes `results.txt`. `runner/summarize.py` turns it into the summary. Results count only in REAL INFRASTRUCTURE mode, which requires that the service names resolve to this project's containers.

## Procedure readings and adaptations

None of these changes a PASS criterion. Each is recorded in the evidence.

| Item | What the proposal says | What the kit does | Why |
|---|---|---|---|
| NS-82.2 | "M = 4 new alerts (2 rules × 2 channels → 8 dispatches)" | 4 alerts from 4 new rules → 8 dispatches, 8 events, lag 8 | Migration 0019 allows one open alert per rule. The binding numbers are 8 / 8 / lag 8. |
| NS-82.4 | "≥ 1 dispatch in flight" at SIGKILL | 2 new alerts (4 dispatches) with a 5 s receiver delay. D = the `in_flight` set read **after** the kill. The delay is removed before the restart. | If no dispatch is seen in flight within 90 s, 82.4 is NOT RUN, never PASS. |
| NS-83.1–83.2 | "Stop the relay; route 8 rows; stop kafka; start the relay" | Stop the relay, then route the 8 rows (83.1, as written). Hold the 8 rows back (`available_at` = now + 1 h). **Start the relay while the broker is up.** Stop kafka and **confirm the broker is unreachable** (`aekit kafka-check` must fail within 15 s). Only then release the rows (`available_at` = now), so they come due during the outage however long the stop takes. If the outage cannot be confirmed, 83.2 and 83.3 are NOT RUN, so a simulated or failed outage is never reported as a real one. | The relay ensures `notifications.dispatch` at startup and exits if the broker is unreachable, so it cannot be *started* during an outage. `available_at` is the column the retry schedule itself uses. 83.2's checks (attempts ≥ 1, relay `transient_failure` `stage:"publish"`, worker `stage:"fetch"`, nothing published while down, all within 60 s) apply unchanged. |
| 85.1 | "a send without STARTTLS is refused by the client" | `nskit starttls-refusal-check` runs the **shipped** `delivery.Mailer` with `RequireSTARTTLS=true` against a loopback listener that offers no STARTTLS. It must answer `smtp_starttls_unavailable` with no `MAIL FROM`. Mailpit itself must refuse plaintext `MAIL` with 530. | Proves both sides of the requirement. |
| Receiver log | — | Each request is logged **on receipt**, before any scripted delay | So that a send cut off by the SIGKILL still counts as a delivery attempt |
| `smtp-substitute` | Listed as a self-test helper | Not implemented | The self-test used the pinned Mailpit v1.31.3 release binary instead, which is the closer substitute |

## Evidence written to `$WORK`

The following are written to `$WORK`. Bodies, secrets, tokens, codes and recipients stay in the private tmpfs directory (`$PRIV`).

| File | Content |
|---|---|
| `results.txt` | Results (mode line, criteria, sub-checks, S-1 to S-6) |
| `logs/*.log` | Every service log |
| `env-names.txt` | Environment variable names per process |
| `api-calls.txt` | Method, path (ids masked) and status of each API call |
| `receiver-*.txt` | Per-request header, TLS, key and signature report. Bodies are not included; body SHA-256s appear only in the intermediate files. |
| `mail-*.txt`, `mailpit-messages.txt` | Per-message report. Recipient and sender appear as SHA-256 only; a code is reported only as present. |
| `dispatch-*.txt` | Each `notifications.dispatch` record: key check, event-id check, ids-only check |
| `alerts-81.txt` | Real `alerts.triggered` events |
| `db-*.txt`, `topics-*.txt`, `lags-after.txt` | Counts and offsets only |
| `mailpit-probe.txt`, `starttls-refusal.txt`, `pki.txt` | Capability probes and certificate fingerprints |
| `kafka-check-during-outage.txt` | NS-83: the stop's exit code and proof that the broker was unreachable during the outage |
| `binaries.sha256`, `build.log`, `migrate.log` | Build and migration records |

The runner's `sanitize.py` also replaces every per-run value (passwords,
the keyring key, signing secrets, tokens, the code, the synthetic recipient
and the receiver's response marker) wherever it appears in `$WORK`.

## Self-test notice

Runs against substitutes are **KIT SELF-TEST ONLY — NOT EVIDENCE**: kfake,
local PostgreSQL clusters, a Mailpit binary outside its container, or a stack
whose identity is not confirmed. They label themselves "UNVERIFIED STACK
… (NOT EVIDENCE)", and `summarize.py` turns every such result into NOT RUN.

Only a real run of this package on a disposable Docker stack can produce
NS-81 to NS-85 evidence (approved scope §15).
