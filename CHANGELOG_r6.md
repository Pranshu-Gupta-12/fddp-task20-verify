# FDDP Task 20 real-infrastructure run package — r6 changelog

**Date:** 2026-12-08
**Built from:** r5 (repository commit `fa2ddfc`). All r5 `SHA256SUMS.txt` entries were verified before building.
**Built by:** Claude Code on the owner's laptop. Owner decision "Yes, build r6 (a)", 2026-12-08: fix the kit, not the product. Script: `build_r6.py` next to this file.
**Status:** not yet executed.

## Why r6 exists

Run 5 (r5, GitHub run `47998267780`, `INCLUDE_AE79=1`):
- **NS-86 PASS** and **AE-55 PASS**.
- MinIO, built from source, started and was identity-checked; the mode line reads `REAL INFRASTRUCTURE … fddp-local/minio:RELEASE.2024-07-16T23-46-41Z (MinIO built from official source)`.
- **AE-79: 22 PASS, 1 FAIL.** The failure was `S7 durable outbox delivered after recovery — pointer rows: 0`.

The cause comes from the audit kit's console and logs and from `service-control.log`:

| Time (UTC) | Event |
|---|---|
| 06:06:26–28 | `start kafka` → exit 0 |
| 06:06:28–31 | `start minio` → exit 0 |
| 06:06:31 | The kit runs `start_audit`; audit-service logs `kafka unreachable at [kafka:9092]: … connection refused` and exits |

`docker start` returns before the broker accepts connections. audit-service deliberately refuses to start without a reachable broker. The kit started it once and never again, so no record was delivered.

S2, the same Kafka recovery with audit-service left running, passed. The substitute dry run did not show the problem, because its in-process broker starts instantly.

**This is a timing defect in the test kit, not in the product.**

## What changed

| Item | Change |
|---|---|
| `inputs/audit-real-infra-verification-kit.zip` → `verify-audit-real-infra.sh` | New `start_audit_supervised`, used only in S7. It waits up to 60 s for Kafka to accept TCP connections, starts audit-service, and starts it again if it exits within 5 s (at most 10 attempts), the way a process supervisor would. S1–S6, S8, the log scan, the results format and every expectation are unchanged. Script `9b8bc647…` → `097d53c3…` |

The kit's other 7 entries are byte-identical, in the same order, with the same metadata. **The product, the checkpoint (`e5acee57…`, 417 files) and the alert-engine kit are unchanged.**

**Re-pinned:** the audit kit `ab4ccd296824839c2a7633989130bc28849d246035f8de2b02af7c412447abcc` → `db3d5f2d58f2ae7f9b263ed817c21c1ce1c623aea1fc48ffaded7a423a1cd97b`, in `runner/expected-inputs.sha256`, both launchers, `PACKAGE_MANIFEST.md` (plus an r6 note) and `RUNBOOK.md` (short form). `SHA256SUMS.txt` was regenerated.

**Checked on the laptop:**
- `sha256sum -c SHA256SUMS.txt`: OK.
- Expected inputs: 3/3 OK.
- The script extracted from the ZIP equals the reviewed patch.
- `bash -n`: OK; no CRLF.

## Also in this commit (repository, outside the package): harness fix for `tasks-0-18`

Run 5's `tasks-0-18` job exported the Go suites' variables (`POSTGRES_USER=fddp_app`, `POSTGRES_PASSWORD=…`, `TIMESCALE_*`) before `make dev-up`. Docker Compose interpolates those names, so the dev stack's Postgres was initialised with `fddp_app` as its superuser and `fddp_dev` did not exist. The effects:
- Every `db-*` check and most Go integration tests were refused or skipped.
- The RLS isolation tests failed, because a superuser bypasses RLS.

These were harness artifacts, not product results.

`tasks0-18/run-acceptance.sh` now clears those variables before the stack starts, and exports the test environment (`go_env`) only after the databases are prepared.

**One real finding from run 5 stands:** T03-06. A host client can't use the dev stack's Kafka, because the published port advertises `kafka:9092` (`java.net.UnknownHostException: kafka`). This is review-pack item R-19. It is a product change and has not been made.

**Re-run policy:** AE-79's FAIL in run 5 stays on record. Run 6 is a new attempt with a fixed kit, not a re-run.
