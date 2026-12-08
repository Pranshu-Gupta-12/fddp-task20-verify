# Rebuilt acceptance checklists, Tasks 0–17

The original acceptance criteria for Tasks 0–17 are not on disk. These checklists were
**rebuilt from the code, tests, READMEs, ADRs and the EDD** (decision of 2026-12-08). Each one
counts only after the owner approves it in the review pack.

Source tree: the r3 checkpoint (`feature-drift-platform/`), plus the r4 changes.

## Row format

| Column | Meaning |
|---|---|
| ID | `Tnn-kk` (task nn, item kk). Task 18 and the audit capability keep their original `AC-nn` / `AUD-nn` IDs |
| Requirement | What the task promised, in one line |
| Check | How the CI job proves it (grammar below) |
| Needs | Services the check needs: PG (Postgres 16), TS (TimescaleDB), RD (Redis), KF (Kafka), S3 (MinIO), — (none) |

**Note on KF and S3 in Go tests:** the Go test suites never use the real broker or MinIO. Kafka there is franz-go's in-process `kfake`, and S3 is an in-process fake, by design of the original tasks. Real Kafka and MinIO are exercised only by the kits: `job:audit-kit-*` here, and the Task 19/20 kits (AE-55, NS-81…NS-86). PG, TS and RD are the real containers of the dev stack.
| Source | Where the requirement comes from |

## Check grammar (parsed by the CI job's checker)

- `go:<module dir>:<TestName>`: the Go test must **PASS**; SKIP counts as NOT RUN. A name ending in
  `*` is a prefix: at least one test must match, and every match must PASS.
- `py:<project dir>:<file>::<test_name>`: pytest node id, relative to the project; `*` as the file means
  any test file, and a name ending in `*` is a prefix (same rules as `go:`).
- `ts:<project dir>:<file>::<test title>`: Vitest, same file and `*` rules as `py:`.
- `cmd:<shell command>`: run from the repo root; it must exit 0.
- `job:<step id>`: a named step of the CI job (for example `dev-stack-healthy`) must succeed.
  Used where a check is a whole workflow or needs the stack started first.
- `review`: the owner checks it by reading. It is listed in the review pack, not run.

Several checks in one cell, separated by `;`, must **all** pass.

## Results

Each row ends as PASS, FAIL, NOT RUN, SUPERSEDED (owner-approved, with the later task named), or
ACCEPTED / REJECTED (review rows).
