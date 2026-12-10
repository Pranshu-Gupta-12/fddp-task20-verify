# r9 changelog (2026-12-10)

Built from r8 (checkpoint `a70c00b7…b54f`) by `build_r9.py`. New checkpoint
`29407580…1ddb5`, 452 files (2 changed).

## Run #8 (r8, commit `e4b2c8e`, GitHub run 48472557864)

Artifacts: `FDDP_Task20_Results\2026-12-10_run8\` (SHA256SUMS there).

- Task 20 job: NS-86, NS-81…85, AE-55 PASS; AE-79 23 PASS / 0 FAIL.
- Tasks 0–18 job: 243 rows — 209 PASS, 26 REVIEW, 8 FAIL. Every r8 row
  passed on the real stack: T03-06, T05-02, AUD-11 (fixed by r7 and the r8
  harness), T06-05, T08-07, T13-11…14, T14-10…17; the stats worker ran 82
  tests with none skipped; `e2e-chain.sh` passed every step.
- All 8 FAILs (T02-02, T08-06, AC-45, AC-46, AUD-26, AUD-27, AUD-31, AUD-32)
  come from one test: `apps/baseline-service`
  `TestIntegration_Audit_BaselineCreated`. Its other rows fail because they
  depend on the whole-module steps `go-all-modules` and `go-hygiene`.

## Cause and fix

The test required the audit record's `after` payload to equal the create
response field for field. r8 added the server-managed `stats_status`
(`pending`) to the response; the audit DTO (`baselineAudit`, AUD-02
allowlist) leaves it out by design, because the stats worker sets it later,
not the create. The code is correct; the test was too strict.

- `apps/baseline-service/integration_test.go`: the test now also checks the
  response says `stats_status: pending`, then compares the audit payload with
  the response minus `stats_status`, `stats_error`, `stats_skipped`.
- `apps/baseline-service/repository_pgx.go`: the DTO comment records that the
  three fields are deliberately excluded.

No product behaviour changes. Local check: gofmt clean, `go vet` clean, unit
tests pass (the integration test needs PostgreSQL, so CI only).
