# r10 changelog (2026-12-10)

Built from r9 (checkpoint `29407580…1ddb5`) by `build_r10.py`. New checkpoint
`deecfa2d…62b1`, 452 files (18 changed, 0 added). Applies the owner's 14 CHANGE
decisions from the review of the 26 REVIEW rows (`REVIEW_PACK.md` section M).
**No code, migration or API-contract change**: 17 Markdown files and one Go
test comment.

## Changes by decision

| Row | Decision | Files |
|---|---|---|
| T00-02 (R-01) | EDD status → "Approved — signed off by the owner on 2026-12-10" | both identical EDD copies |
| T01-03 (R-16) | Root README "Current Status" and "What Is Explicitly NOT Here Yet" describe Tasks 0–20 + r8; `tools/` comment | `README.md` |
| T01-04 (R-25) | Root README no longer claims an exact §25 match; lists the six added folders and where each was decided | `README.md` |
| T02-09 (R-17) | Real CI README: 9 workflows, triggers, skip behaviour; deploy stages not built; root README links it | `infra/ci-cd/README.md`, `README.md` |
| T02-10 (R-18) | Row is now an automated `cmd:` check that every `go.mod` folder is in `go.yml`'s push and pull-request filters | harness checklist only |
| T04-03 (R-27) | Table names the nested `GroundTruth`; `predictions.archived` marked planned (no producer, topic or DLQ) | `packages/schema-contracts/README.md` |
| T05-08 (R-29) | "Known gaps": `notification_channels` got `created_at` in 0020; three tables still lack timestamps | `packages/db-schema/README.md` |
| T05-09 (R-30) | "Current state (r10)" under the security model: auth exists, six extra roles, three SECURITY DEFINER functions, ADR-0005 limit | `packages/db-schema/README.md` |
| T10-08 (R-36) | `sso_subject` unique per tenant since 0021; "no schema change" limited to Tasks 9/10 | `packages/auth-middleware/README.md` |
| T11-07 (R-38) | Migration note: later migrations to 0022, only 0021 touches the registry's tables | `apps/model-registry-service/README.md` |
| T17-15 (R-20, R-03) | ADR-0005 accepted as future work, scheduled after Tasks 0–20, design not chosen; decision recorded in ADR-0004's limitations | ADR-0005, ADR-0004, architecture index, db-schema README |
| AC-28 (R-44) | Tenant-consistent foreign keys exist since r7 (0021); statements 1 and 5 corrected | alert-rule README, ADR-0007, ADR-0008, db-schema README, `apps/alert-rule-service/integration_test.go` (comment) |
| AC-40 (R-45) | "Evidence" paragraph: FR-11 rests on AC-36…AC-39 (named tests); delivery covered by the AUD rows and AE-79 | `apps/alert-rule-service/README.md` |
| AUD-35 (R-49) | Worked example builds its payload from an audit DTO (rule 5); Tests note covers all migrations | `packages/audit/README.md` |

ACCEPT decisions that changed a status line: T17-01 → ADR-0004 Accepted;
AUD-34 → ADR-0006 Accepted (row wording corrected to G-1…G-10); T14-18 →
ADR-0010 Accepted. Index entries in `docs/architecture/README.md` match.

## Not changed (as instructed)

No migration was deployed. The open review-pack items not tied to the 26
rows (ADR-0007/0008/0009 status, migration deployment approval in section B,
sections C, E, F and G) are untouched. r8's stats-worker writes stay unaudited.

## Local verification (Go 1.24.7, Python 3.13 venv, Node 24; no Docker)

- `gofmt -l`: clean. `go vet` and `go build`: all 15 modules pass. `go test`:
  all pass except three Windows-only artefacts in modules byte-identical to r9
  (which passed them on Linux in run #9): `syscall.Kill` in audit-service, and
  two startup tests that exec a binary without `.exe`.
- drift-engine: ruff clean, 155 passed. baseline-stats-worker: ruff clean,
  76 passed, 6 skipped (PostgreSQL tests; CI only).
- Dashboard: regenerated client identical to committed; typecheck; vitest
  39/39; build; no development token UI in `dist`.
- markdownlint-cli2 0.13.0 over the whole repo (CI command): 0 errors. Link
  check: 69 links, 0 broken. YAML: 12 files parse. OpenAPI: valid.
  `verify-structure.sh`: 108/108. EDD copies identical. No CRLF.
- Harness: checklist lint 0 errors; `run-acceptance.sh`, `db-checks.sh`,
  `e2e-chain.sh` syntax OK. `checker.py` dry run against run #9's results with
  every `cmd:` row re-run on the r10 tree: 215 PASS, 25 REVIEW, 3 FAIL — the 3
  need `make` and `protoc`, absent on this machine; the Makefile and `.proto`
  files are unchanged since r9, where those rows passed. T02-10 is now PASS.
- Package: ZIP identical to the source tree; SHA256SUMS and the 452-entry
  tree manifest verify; new checkpoint hash pinned in all 5 places, old one
  gone; extracted tree passes the structure check.

Not run locally: PostgreSQL/TimescaleDB/Redis tests, `go test -race`, the DB
checks and `e2e-chain.sh` (no Docker). The final CI run covers them.
