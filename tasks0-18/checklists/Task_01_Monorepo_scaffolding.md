# Task 1: Monorepo scaffolding (EDD §25)

Rebuilt from `README.md`, `tools/verify-structure.sh` and `Makefile`. Owner decision: ACCEPT (2026-12-10, review pack R-58)

| ID | Requirement | Check | Needs | Source |
|---|---|---|---|---|
| T01-01 | The directory layout matches EDD §25: every `apps/`, `workers/`, `packages/`, `sdks/`, `infra/`, `docs/`, `tools/` directory exists and has a README; required root files exist; Go/Node/Python manifests appear only in authorized paths | `cmd:bash tools/verify-structure.sh` | — | verify-structure.sh, EDD §25 |
| T01-02 | `make help` lists the targets, and `make verify-structure` runs the same check | `cmd:make help`; `cmd:make verify-structure` | — | Makefile |
| T01-03 | The root README describes the repo's current state (rewritten in r10 for Tasks 0–20 + r8; it previously still described the state after Task 2) | `review` | — | README.md |
| T01-04 | No service beyond EDD §25 was added at the top level | `review` | — | README.md "Repository Layout" |
