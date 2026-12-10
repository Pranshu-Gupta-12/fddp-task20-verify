# Task 4: Schema contracts (OpenAPI and event schemas)

Rebuilt from `packages/schema-contracts/README.md`, its files, and `schema-contracts.yml`. Owner decision: ACCEPT (2026-12-10, review pack R-61)

| ID | Requirement | Check | Needs | Source |
|---|---|---|---|---|
| T04-01 | `openapi/openapi.yaml` is a valid OpenAPI document | `cmd:openapi-spec-validator packages/schema-contracts/openapi/openapi.yaml` | — | schema-contracts.yml |
| T04-02 | All 7 `.proto` files under `events/v1/` compile | `cmd:for f in packages/schema-contracts/events/v1/*.proto; do protoc --proto_path=packages/schema-contracts -o /dev/null "$f" \|\| exit 1; done` | — | schema-contracts.yml |
| T04-03 | The README table lists every event message with its topic and producer | `review` | — | README |
| T04-04 | The OpenAPI document covers the EDD §24 API list as far as built (later changes in Tasks 17, 18, 20 and r8 are additive) | `review` | — | EDD §24 |
| T04-05 | The generated Go code in modules that use the events matches the `.proto` files (byte-identical regeneration) | `job:proto-regen-identical` | — | Task 19/20 audit |
