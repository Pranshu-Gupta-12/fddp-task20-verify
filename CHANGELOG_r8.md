# r8 changelog (2026-12-09)

Built from r7 (checkpoint `1162885f…e778`) by `build_r8.py`. Scope: the owner's
decisions of 2026-12-09 on the two open Tasks 0–18 review items, plus the
notification-service tenant check. Run 7's findings are folded in once its
results are reviewed (see the last section).

## Owner decisions implemented

| # | Decision | Where |
|---|---|---|
| Q2 | Fill `baselines.computed_stats` with a stats job | `workers/baseline-stats-worker` (new), ADR-0010 |
| Q6 | A separate Python worker reusing drift-engine | `workers/baseline-stats-worker`, `tools/verify-structure.sh` |
| Q7 | Poll for pending baselines | `list_baselines_pending_stats()` (0022) |
| Q8 | Ten equal-frequency (decile) bins | `stats.py` `decile_edges` |
| Q13 | Narrow SECURITY DEFINER discovery function, not BYPASSRLS | 0022, role `fddp_baseline_stats` |
| Q14 | `stats_status` pending/ready/failed + `stats_error`; failed not retried | 0022, worker, baseline API |
| Q15 | Skip `number-array`, record the reason | `stats_skipped` column (format 1 allows no extra keys) |
| Q16 | At most 1,000,000 rows, fixed order | `stats.py` `MAX_ROWS` |
| Q20 | Show the status in the API | OpenAPI `Baseline`, baseline-service, regenerated dashboard client |
| Q3, Q9 | Retention: archival worker deletes the raw archive only | `workers/archival-worker/retention.go` |
| Q10 | `{}` keeps data forever; explicit `{"version":1,"raw_archive_days":N}` deletes | 0022 CHECK, retention.go |
| Q11 | Policies set by SQL only | archival README |
| Q17 | Archival worker reads policies through `list_retention_policies()` | 0022, role `fddp_archive_retention` |
| Q18 | Purge every 24 h, whole `date=` folders, on by default | `ARCHIVE_RETENTION_*` |
| Q4 | Active-tenant check in notification-service | `apps/notification-service/main.go` |
| Q19, Q21 | Checklist rows in Tasks 13/14; full real-infra chain | harness `e2e-chain.sh`, rows T13-11…14, T14-10…18 |

Owner-required checks: retention never deletes another tenant's folder
(`TestRetention_NeverDeletesAnotherTenantsObjects_EvenIfListingLeaks` and
three more unit tests, plus e2e step 6 on real MinIO); the one-million-row cap
and histograms are deterministic and tested (golden output, byte-identical
reruns, 1,000,001-row test).

## Files

- **New:** `packages/db-schema/migrations/0022_baseline_stats_and_retention.sql`;
  `workers/baseline-stats-worker/**` (worker, tests, README, pyproject);
  `workers/archival-worker/retention.go`, `r8_retention_test.go`;
  `apps/baseline-service/r8_stats_status_test.go`;
  `docs/architecture/ADR-0010-baseline-stats-worker.md`.
- **Changed:** archival-worker `config.go`, `main.go`, `object_store.go`,
  `config_test.go`, `helpers_test.go` (S3 fake: list + delete), `go.mod`/`go.sum`
  (pgx v5.5.5, same versions and hashes as stream-worker), README;
  baseline-service `repository.go`, `repository_pgx.go`, `validation.go`, README;
  notification-service `main.go`, README; `openapi.yaml`; dashboard
  `src/api/generated/{index,types.gen}.ts`; `.github/workflows/python.yml`;
  `tools/verify-structure.sh`; db-schema README; docs/architecture README;
  ADR-0003 (r8 note).
- **r7 fixes found locally:** `gofmt` was not clean in
  `apps/baseline-service/r7_baseline_test.go` and
  `workers/archival-worker/config.go` (constant alignment) — run 7's
  `go-hygiene` step would fail on them.

## Harness (`fddp-task20-verify/tasks0-18`)

- `db-checks.sh`: `db-0022-stats-columns`, `db-0022-retention-format`, `db-0022-roles`.
- `run-acceptance.sh`: role passwords for the two new roles,
  `TEST_ARCHIVE_RETENTION_PASSWORD`, stats-worker venv install, ruff + pytest
  (`py/stats-junit.xml`), step `e2e-baseline-chain`.
- `e2e-chain.sh` (new): the real-infra chain.
- `checker.py`: second junit file; new steps need the stack.
- Checklists: T06-05, T08-07, T13-11…T13-14, T14-09 (reworded), T14-10…T14-18.

## Local verification (this laptop, no Docker)

Go 1.24.7 (CI's version), Python 3.13 venv, Node 24:

- `gofmt -l`: clean (after fixing the two r7 files above).
- `go vet` and `go build`: all 17 modules pass.
- `go test`: all pass except three Windows-only artefacts: audit-service's
  integration test uses `syscall.Kill` (Unix only), and two startup tests
  exec a built binary without `.exe`. Not reproducible on Linux CI.
- Stats worker: `ruff` clean; pytest 76 passed, 6 skipped (real-Postgres
  tests; CI only). Found and fixed locally: `pq.read_table(path)` inferred
  Hive partitions from `tenant_id=…/date=…/` and failed on every real
  archive file; files are now read one by one with `ParquetFile`.
- Dashboard: regenerated client committed; typecheck, vitest 39/39, build OK.
- markdownlint 0.13.0, link check, YAML parse, OpenAPI validation, structure
  check (108/108), checklist lint (0 errors): clean.
- Package: ZIP contents identical to the source tree; SHA256SUMS and the
  452-entry tree manifest verify; the old checkpoint hash appears nowhere.

Not run locally (no Docker): every PostgreSQL/TimescaleDB/Redis test, the
`go test -race` pass, the 0022 DB checks and `e2e-chain.sh`.

## Run 7 findings

GitHub run #7 (48222073684, 2026-12-09 03:35Z) ran commit `236baaa` = **r6**,
before r7 was pushed; no run has executed r7 yet. Artifacts:
`FDDP_Task20_Results\2026-12-09_run7\` (SHA256SUMS there).

- Task 20 job: launcher exit 0 (Run A 0, Run B 0); NS-86, NS-81…85, AE-55
  PASS; AE-79 audit kit 23 PASS / 0 FAIL (the r6 S7 fix holds); S-1…S-6 PASS.
- Tasks 0–18 job: 228 rows — 200 PASS, 25 REVIEW, 3 FAIL:
  - T03-06 (`dev-stack-kafka-from-host`, exit 124): the known host-listener
    defect, fixed in r7 (not yet run).
  - T05-02 and AUD-11 (`db-migrate-rerun`): the re-run applied nothing, but the
    before/after `pg_dump -s` hashes differed. Cause: the stack's PostgreSQL is
    16.16, and pg_dump ≥ 16.10 (CVE-2025-8714) writes `\restrict <random key>`
    / `\unrestrict <key>` lines with a new key on every dump. Harness bug, not
    a schema change. Fixed in `tasks0-18/db-checks.sh`: those two lines are
    dropped and the dumps are diffed (a real change now prints the diff).
    Runs 4–5 never reached this comparison (role error, fixed in r6).
- No product-code fix came out of run 7; the harness fix needs no package
  rebuild (the harness is outside the checkpoint).
