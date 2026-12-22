# RUNBOOK — Task 20 real-infrastructure verification

This runbook is for Linux, macOS and CI, and for Windows with Docker Desktop.

The design record is `Task_20_External_Verification_Kit_Proposal.md`,
approved with Q1–Q6. This package implements it outside the repository, and
nothing in the repository is changed. Use **disposable** machines and stacks only.

## 1. Before you start

1. Choose a machine whose Docker engine is local, with no `DOCKER_HOST` pointing elsewhere. A fresh CI runner or a throwaway VM is ideal.
2. Unpack the ZIP without converting line endings. On Windows, use Explorer's "Extract All" or `Expand-Archive`, and do not open and re-save the files.
3. Check the hashes:
   - Linux: `sha256sum -c SHA256SUMS.txt`
   - macOS: `shasum -a 256 -c SHA256SUMS.txt`

   The launchers also check every file listed there, plus the three pinned input archives:

   | Input | SHA-256 |
   |---|---|
   | `inputs/feature-drift-platform-task20-a2-applied-pending-verification.zip` | `058ee1db…d436` |
   | `inputs/alert-engine-real-infra-verification-kit.zip` | `5834299f…381d` |
   | `inputs/audit-real-infra-verification-kit.zip` | `786cf386…d5e5` |

## 2. Steps

| bash | PowerShell | What it does |
|---|---|---|
| `preflight` | `-Step Preflight` | Read-only checks: package hashes; local Docker engine 24 or later in Linux mode; Compose 2.24.4 or later; memory and disk; **no** `fddp-*` container and no `fddp-ae20` / `fddp-ns20` volume or network; the compose file extracted from the checkpoint ZIP (SHA-256 `3e34131f…`); and both merged configurations (no published host port, an internal network) |
| `build` | `-Step Build` | `docker build -f runner/Dockerfile -t fddp-task20-runner:1 .`, which verifies `SHA256SUMS.txt`, the inputs and the 624-file checkpoint tree. Then it pulls postgres:16-alpine, timescale/timescaledb:2.15.2-pg16, apache/kafka:3.7.0, axllent/mailpit:v1.31.3 (and, with AE-79, builds MinIO from its official source: `work/minio-build.log`) and records the Mailpit digest |
| `run-a` | `-Step RunA` | Fresh `fddp-ae20` → runner `run-a` → `down -v` |
| `run-b` | `-Step RunB` | Fresh `fddp-ns20` → runner `run-b` → `down -v`; computes NS-86 |
| `all` | *(default)* | preflight, build, run-a, run-b |
| `status` | `-Step Status` | What exists now |
| `down` | `-Step Down` | Removes the runner container and **only** the `fddp-ae20` / `fddp-ns20` containers, networks and volumes |
| `clean` | `-Step Clean` | `down`, then removes the runner image and `work/`. `results/` is kept. |

**Options:**

| bash (environment) | PowerShell | Meaning |
|---|---|---|
| `YES=1` | `-Yes` | Do not ask "type YES". Required in CI. |
| `INCLUDE_AE79=1` | `-IncludeAE79` | Also run the optional audit kit in Run A. AE-79 is reported separately and is never part of NS-86. |
| `AE55_FROM=<dir>` | `-AE55From <dir>` | For `run-b` alone: the `container-out` folder of an earlier **real** Run A, or of a Task 19 package run, used for NS-86 |
| `FDDP_NS20_MAILPIT_DIGEST=sha256:…` | `-MailpitDigest sha256:…` | Refuse any other Mailpit image |
| `RUN_TIMEOUT_MINUTES` | `-RunTimeoutMinutes` | Time limit per run (default 90) |

## 3. What each run does

**Isolation, for both runs:**

- The override (`compose/ae20-isolated.override.yml` or `compose/ns20-isolated.override.yml`) makes the project network `internal: true`.
- The override removes every host port (`ports: !reset []`).
- Passwords are random per run (28 letters and digits). They are passed to compose by interpolation and to the runner as `-e NAME` only. PostgreSQL receives them through `psql \getenv`, never on a command line.
- The runner container has no Docker socket. It runs with `--cap-drop ALL` and `no-new-privileges`, and its private files live on a tmpfs.
- Broker outages are requests (`runner/service-control.sh`). The launcher answers them, and only with `docker stop|start fddp-kafka` for a container of the current project.

**Run A** (`postgres`, `timescaledb`, `kafka`):

- The runner verifies its inputs and the freshness of the stack.
- It migrates the prep database `ae20_prep` and sets the passwords for `fddp_app`, `fddp_alert_relay`, `fddp_audit_relay`, `fddp_audit_writer` and `fddp_metrics_app`.
- It then runs `verify-alert-engine-real-infra.sh` **unchanged** against the Task 20 tree.
- On this tree, `migrate.sh` also applies `0020` to the kit's scratch database. The kit's log text "0001-0019" is cosmetic (proposal U-9).
- AE-55 = AE-65 to AE-68 all PASS, with AE-65's topic creation exercised.

**Run B** (`postgres`, `kafka`, `mailpit`; no TimescaleDB, Redis or MinIO — see `PACKAGE_MANIFEST.md` §4):

- The runner checks the stack and migrates `ns20_prep`.
- It sets passwords for `fddp_app`, `fddp_alert_relay` and `fddp_notification_relay`.
- It then runs `kit/notification-real-infra-verification-kit/verify-notification-real-infra.sh` (NS-81 to NS-85, S-1 to S-6), which:
  - generates the run's CA and certificates in tmpfs;
  - writes Mailpit's key pair into the `fddp-ns20_mailpit-tls` volume, which Mailpit waits for before it starts;
  - creates `nt_realinfra_<epoch>` with every migration in the checkpoint (23 in r13);
  - r13: then runs Task 21 Tier R (SP-35 to SP-38) on its own tenant against a loopback Slack/PagerDuty contract receiver (never the real providers), including a second broker outage.
- NS-86 = NS-81 to NS-85 PASS and AE-55 PASS (Run A). Task 21 results never change NS-86 or the exit code; SP-38 = SP-35 to SP-37 PASS, NS-86 PASS and the isolation checks PASS.

**Results count only in REAL INFRASTRUCTURE mode.** The launcher records
each container's image and IP address in `versions.txt`. The runner checks
that `postgres`, `kafka`, `mailpit` (or `timescaledb`) resolve to exactly
those containers of this project. If not, the mode is "UNVERIFIED STACK
(NOT EVIDENCE)" and every criterion becomes NOT RUN.

## 4. Reading the results

`results/runs/<timestamp>/SUMMARY.md` shows:

- NS-86;
- NS-81 to NS-85, with every sub-check;
- AE-55, with its source;
- S-1 to S-6;
- AE-79;
- r13: Task 21 Tier R — SP-38, SP-35 to SP-37 and the isolation checks SP-38i (reported separately).

`summary.json` has the same content. Behind every line is evidence in `run-b/container-out/notification-kit/`. The kit README lists the files.

| Status | Meaning |
|---|---|
| PASS | Every listed check passed against the real services |
| FAIL | At least one check failed: a defect or a real environment problem. Read the sub-check note and the service logs. |
| NOT RUN | A precondition was missing (for example a reused broker, an unverified stack, or no Run A). It is **never** evidence of a defect, and never a PASS. |

## 5. Troubleshooting

| Symptom | What to do |
|---|---|
| "a container named fddp-… already exists" | Another local stack (for example `fddp-local-dev`) uses the fixed container names. Stop and remove it yourself (keep its volumes if you need them), or use another machine. This package never touches it. |
| "volumes of fddp-ns20 already exist" | A previous run was interrupted: `bash run-task20-verification.sh down` |
| Build fails while downloading | `build` needs Docker Hub, `proxy.golang.org`, `sum.golang.org`, GitHub and PyPI. Runs need no network. |
| `fddp-mailpit` exits 70 | The runner never wrote the certificate within 30 minutes (the runner failed early). See `run-b/console.log`. |
| 83.2 FAIL "no worker transient_failure stage:fetch within 60 s" | The broker outage did not surface in the worker's fetch loop within the approved 60 s window. Attach `logs/worker.log`. This is a real result and is not retried silently. |
| 83.2 / 83.3 NOT RUN "the broker was still reachable after the stop request" | The launcher answered the stop request, but `kafka:9092` still answered. Check `run-b/service-control-host.log` and `notification-kit/kafka-check-during-outage.txt`, then re-run Run B. |
| 82.4 NOT RUN "no dispatch was observed in_flight" | The 5 s receiver delay did not overlap the poll. Re-run Run B. |
| Windows: garbled characters | Use Windows Terminal; the launcher sets UTF-8 output |

Never debug by publishing ports or by attaching to shared services. For a
live look during a run, use `docker logs fddp-task20-runner` or
`docker exec fddp-kafka …` from the host.

## 6. Cleanup guarantees

- `down -v` runs at the end of each run. It removes only that project's containers, network and volumes, including the scratch databases and the Mailpit key volume.
- The launchers refuse any other project name.
- `down` removes the runner container only if it carries the label `fddp-task20=runner`.
- The runner image stays until `clean`.
- `results/` is the only thing that survives on the host.

## 7. Evidence handling

The runner sanitizes its output before the host copies it:

- every per-run password, the keyring key, the webhook signing secrets, the OIDC tokens, the verification code, the synthetic recipient and the receiver's response marker are replaced by `[REDACTED:<NAME>]` (see `sanitize-report.txt`);
- the host launcher re-checks all password values.

No request or response body, private key or certificate key is ever written to the results.

Review `SUMMARY.md` before sharing, then send the whole timestamped folder
and the filled-in `results/RESULTS_TEMPLATE.md` to the owner.
