# Task 1: Monorepo scaffolding (EDD §25)

Rebuilt from `README.md`, `tools/verify-structure.sh` and `Makefile`. Owner decision: ACCEPT / REJECT / CHANGE: ______

| ID | Requirement | Check | Needs | Source |
|---|---|---|---|---|
| T01-01 | The directory layout matches EDD §25: every `apps/`, `workers/`, `packages/`, `sdks/`, `infra/`, `docs/`, `tools/` directory exists and has a README; required root files exist; Go/Node/Python manifests appear only in authorized paths | `cmd:bash tools/verify-structure.sh` | — | verify-structure.sh, EDD §25 |
| T01-02 | `make help` lists the targets, and `make verify-structure` runs the same check | `cmd:make help`; `cmd:make verify-structure` | — | Makefile |
| T01-03 | The root README describes the repo's current state. **It still says "Task 1 and Task 2 are complete … no application code, no database"**, which is out of date since Task 3 | `review` | — | README.md |
| T01-04 | No service beyond EDD §25 was added at the top level | `review` | — | README.md "Repository Layout" |
