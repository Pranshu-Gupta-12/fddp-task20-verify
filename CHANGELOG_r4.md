# FDDP Task 20 real-infrastructure run package — r4 changelog

**Date:** 2026-12-08
**Built from:** r3 (repository commit `4aed007`). All 26 r3 `SHA256SUMS.txt` entries were verified before building.
**Built by:** Claude Code on the owner's laptop, at the owner's request (fix approved 2026-12-07/08). Script: `build_r4.py` next to this file. It is reproducible: two builds gave the same checkpoint hash.
**Status:** not yet executed. This laptop has no Go or Docker, so **the code change has not been compiled or tested here**. Run 3 on GitHub Actions is its first build and test.

## Why r4 exists

Run 2 (r3, GitHub run `47886777209`, 2026-12-07) passed AE-55 and NS-81/82/84/85. It **failed NS-83 on sub-check 83.2 only**, and therefore failed NS-86: *"no worker transient_failure stage:fetch within 60 s"*.

The cause was confirmed from that run's `run-b/.../logs/worker.log`:
- The broker was stopped at 18:13:00 and restarted at 18:14:00.
- The worker logged **nothing** in that window.
- Its first `transient_failure stage:fetch` lines appeared at 18:14:02, after the restart.

franz-go retries failed broker dials inside the client, and `PollRecords` doesn't return those failures. So the worker's only fetch-error log (`fetches.EachError`) never fired during the outage.

Separately, the owner chose to fix **NS-05** (documentation lint: 57 inherited findings) instead of accepting it as a baseline failure.

**Re-run policy:** run 3 is a new attempt with new code, not a re-run of the run-2 FAIL. The run-2 result stays on record.

## What changed (checkpoint ZIP only)

| File in `feature-drift-platform/` | Change | SHA-256 old → new |
|---|---|---|
| `workers/notification-dispatch-worker/consumer.go` | New `brokerConnectLogger` (a franz-go `kgo.HookBrokerConnect`). On a failed dial it logs `WARN "broker connection failed"` with `event=transient_failure`, `stage=fetch` and `error` = `connection failed` or `timeout`. It logs at most once per 5 s, never logs a host, port or address (§8.4), and ignores successful and cancelled dials | `2ed12740…` → `60dee6e7…` |
| `workers/notification-dispatch-worker/main.go` | Passes `kgo.WithHooks(newBrokerConnectLogger(log))` to the consumer client (one line plus an import) | `77277b06…` → `b7aaad82…` |
| `workers/notification-dispatch-worker/broker_hook_test.go` | **New.** Three tests: (1) rate limit, ignoring success/cancel, no address or raw error in logs; (2) error classes; (3) against the pinned franz-go v1.18.0, a real dial to a closed local port must produce the log line. Test 3 settles that the hook fires on dial failure, which the library documentation doesn't state. No database or broker is needed | new → `c3700228…` |
| `.markdownlint-cli2.jsonc` | Adds the root `Feature_Drift_Detection_Platform_EDD.md` to `ignores`. It is a byte-identical duplicate of `docs/architecture/…EDD.md`, which was already ignored as the frozen upstream EDD. The EDD itself is unchanged | `8c5d0571…` → `3bc39886…` |
| `apps/baseline-service/README.md` | MD032: a blank line before a list | `6682c38e…` → `863771c7…` |
| `apps/model-registry-service/README.md` | MD040: code fence labelled `sh` | `019ca0cc…` → `b934bdfe…` |
| `packages/db-schema/README.md` | MD031: blank lines around a fenced block | `f5256cc8…` → `a21cac7b…` |

There are no wording changes in any document. No other checkpoint entry changed. The 495 existing ZIP entries keep their order, timestamps, permissions and compression, and the new entry is inserted before `config.go` with the same metadata as its sibling. **The tree is now 416 files.**

`markdownlint-cli2@0.13.0`, run exactly as `docs-lint.yml` runs it:

| Tree | Files | Findings |
|---|---|---|
| r3 | 53 | 57 (53 root EDD + the 4 above) |
| r4 | 52 | **0** |

## Re-pinned

| Item | Old → new |
|---|---|
| Checkpoint ZIP | `d4bf0744afc4377e280b84cc691a6bca60cb919149b461a6c09f2071039a2b74` → `4c6eb724ed9054d655b4cdb87c7ba9ba763c9d58189ce4fc951d5fc9fa63eef1` |

Where the new hash is pinned: `runner/expected-inputs.sha256`, `run-task20-verification.sh`, `run-task20-verification.ps1`, `runner/summarize.py:39`, `PACKAGE_MANIFEST.md` (plus an r4 note at the top, and "416 files"), `RUNBOOK.md:21` (short form) and `:30` ("416-file").

`runner/checkpoint-tree.sha256` has 6 entries updated and 1 added (416 lines, sorted). `SHA256SUMS.txt` was regenerated. The kit ZIPs are unchanged. The historical `SELF_TEST_RESULTS.txt` is unchanged on purpose.

## Checked on the laptop before commit

- `sha256sum -c SHA256SUMS.txt`: OK.
- `runner/expected-inputs.sha256` (from `inputs/`): 3/3 OK.
- The extracted checkpoint against `checkpoint-tree.sha256`: OK, with 416 files = 416 lines (the same two checks as `Dockerfile:56-57`).
- The 7 extracted files are byte-identical to the reviewed working copies.
- Every replaced file's r3 bytes equalled the copy the patch was made from (asserted by the build).
- No CRLF in any text file.

## Also in this commit (repository, outside the package)

- `.github/workflows/fddp-task20-real-infra.yml`:
  - `include_ae79` now defaults to **true** (owner, 2026-12-08), so the audit kit S1–S7 runs on real Kafka/MinIO. AE-79 still never affects NS-86.
  - A new job, `tasks-0-18`, runs every Tasks 0–18 checklist row and uploads `fddp-tasks0-18-results`.
- `tasks0-18/`: the checklists (rebuilt for Tasks 0–17, plus the original AC-xx and AUD-xx criteria), `run-acceptance.sh`, `db-checks.sh`, `checker.py`, `check_links.py`.
- **Test-harness deviations, recorded:** `tasks-0-18` follows the Task 19 `06_regression` recipe on the repo's own dev stack. It raises `max_connections` to 300, adds a password-less Redis on 6479 and a `fddp_go_test` database for `packages/auth-middleware`, and sets the documented `*_local_only` role passwords. None of this changes the stack definition under test.
