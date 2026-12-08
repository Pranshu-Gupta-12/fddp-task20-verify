# Task 0: Engineering Design Document and stack decision (ADR-0001)

Rebuilt from `Feature_Drift_Detection_Platform_EDD.md`, `docs/architecture/ADR-0001-stack-authority.md`
and the root `README.md`. Owner decision: ACCEPT / REJECT / CHANGE: ______

| ID | Requirement | Check | Needs | Source |
|---|---|---|---|---|
| T00-01 | The EDD is in the repo, and the root copy is byte-identical to `docs/architecture/` | `cmd:cmp Feature_Drift_Detection_Platform_EDD.md docs/architecture/Feature_Drift_Detection_Platform_EDD.md` | — | README.md |
| T00-02 | The EDD is signed off. **Its header still says "Draft for Review — Implementation blocked pending sign-off"**, although Tasks 1–20 were built on it | `review` | — | EDD header |
| T00-03 | ADR-0001 is Accepted and fixes the stack: Go services, a Python drift engine, Kafka, PostgreSQL, TimescaleDB, S3-compatible storage, and Redis for cache/rate-limit/dedup only | `cmd:grep -q '^\*\*Status:\*\* Accepted' docs/architecture/ADR-0001-stack-authority.md`; `review` | — | ADR-0001 |
| T00-04 | The earlier Node.js prototype (`apps/api`) is not part of the repo | `cmd:test ! -e apps/api` | — | README.md, ADR-0001 |
