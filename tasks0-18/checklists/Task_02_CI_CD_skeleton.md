# Task 2: CI/CD skeleton

Rebuilt from `.github/workflows/*.yml` and `infra/ci-cd/README.md`. Owner decision: ACCEPT / REJECT / CHANGE: ______

| ID | Requirement | Check | Needs | Source |
|---|---|---|---|---|
| T02-01 | All 8 workflow files are valid YAML | `job:yaml-lint` | — | yaml-lint.yml |
| T02-02 | The Go workflow passes: vet, build and test of every Go module (integration tests run against the stack, not skipped) | `job:go-all-modules` | PG TS RD KF S3 | go.yml |
| T02-03 | The Python workflow passes for `packages/drift-engine` and `sdks/python-sdk` | `job:python-projects` | — | python.yml |
| T02-04 | The web-dashboard workflow passes: generate, typecheck, test, build | `job:web-dashboard` | — | web-dashboard.yml |
| T02-05 | The schema-contracts workflow passes (OpenAPI and Protobuf) | `job:schema-contracts` | — | schema-contracts.yml |
| T02-06 | The docs-lint workflow passes (NS-05 fix in r4) | `job:docs-lint` | — | docs-lint.yml |
| T02-07 | The structure-verify workflow passes | `cmd:bash tools/verify-structure.sh` | — | structure-verify.yml |
| T02-08 | The node-sdk workflow passes | `job:node-sdk` | — | node-sdk.yml |
| T02-09 | `infra/ci-cd/README.md` describes what each workflow does (the root README sends readers there). **It is still the empty scaffold: "Status: Empty scaffold — not yet implemented (Phase 0, Task 2)"**, so the workflows are undocumented | `review` | — | infra/ci-cd/README.md |
| T02-10 | The Go workflow's path filters cover every Go module, for both push and pull requests. (The `packages/notification-delivery/**` gap, Task 20 audit O-1, was fixed in r7; r10 makes this an automated check.) | `cmd:for m in $(find apps workers packages sdks -maxdepth 2 -name go.mod \| xargs -n1 dirname \| sort); do [ "$(grep -cF "\"$m/**\"" .github/workflows/go.yml)" -ge 2 ] \|\| { echo "go.yml push/pull_request filters miss $m"; exit 1; }; done` | — | go.yml |
