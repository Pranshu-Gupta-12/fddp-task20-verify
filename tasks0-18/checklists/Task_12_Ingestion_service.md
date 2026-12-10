# Task 12: Ingestion Service (`POST /v1/predictions`)

Rebuilt from `apps/ingestion-service/README.md` and its tests. Owner decision: ACCEPT (2026-12-10, review pack R-69)

| ID | Requirement | Check | Needs | Source |
|---|---|---|---|---|
| T12-01 | Auth is `X-Api-Key` only (missing, invalid or revoked → 401); the tenant comes only from the Principal | `go:apps/ingestion-service:TestAuth_*` | — | README "API" |
| T12-02 | Request validation: exactly one event, valid UUIDs, body ≤ 1 MiB, values match the registered schema → otherwise 400 | `go:apps/ingestion-service:TestHTTP_BadRequests`; `go:apps/ingestion-service:TestHTTP_OversizedBody`; `go:apps/ingestion-service:TestHTTP_SchemaValidationFailureIs400`; `go:apps/ingestion-service:TestHTTP_UnsupportedRegisteredSchemaIs400`; `go:apps/ingestion-service:TestValidateEvent*`; `go:apps/ingestion-service:TestParse*` | — | README "API" |
| T12-03 | The schema format consumed matches what the Model Registry stores | `go:apps/ingestion-service:TestSchemaCompatibility_ModelRegistryFormat` | — | README "Schema format consumed" |
| T12-04 | Missing, cross-tenant and wrong-model versions all return the same 404; a client can't override the tenant | `go:apps/ingestion-service:TestTenant_*` | — | README "API" |
| T12-05 | Schema cache: tenant-scoped Redis key, Postgres on miss, Redis down or corrupt entry falls back to Postgres | `go:apps/ingestion-service:TestSchemaCache_*` | PG RD | README "Pipeline" 1 |
| T12-06 | Postgres reads use RLS with `SET LOCAL` as `fddp_app` | `go:apps/ingestion-service:TestIntegration_RepositoryRLS` | PG | README "Pipeline" 2 |
| T12-07 | `PredictionEvent` is built per the mapping (number/string/bool/array), server-generated ids, partition key = SHA-256 of `tenant_id:model_id` | `go:apps/ingestion-service:TestFeatureValueConversion`; `go:apps/ingestion-service:TestBuildPredictionEvent_*`; `go:apps/ingestion-service:TestPartitionKey`; `go:apps/ingestion-service:TestEventIDAndTraceID`; `go:apps/ingestion-service:TestDecode_UUIDsAreCanonicalLowercase` | — | README "Pipeline" 3–4 |
| T12-08 | Kafka: 202 only after the broker acknowledges; a producer failure or schema-store failure is never 202 (503); the topic is created once and never altered; no auto-create on produce | `go:apps/ingestion-service:TestKafka_*`; `go:apps/ingestion-service:TestHTTP_SchemaLookupFailureIsNot202` | KF | README "Pipeline" 4 |
| T12-09 | End to end on real services: an accepted prediction lands on `predictions.raw` | `go:apps/ingestion-service:TestIntegration_EndToEnd` | PG RD KF | integration_test.go |
| T12-10 | No API key or token is ever logged | `go:apps/ingestion-service:TestSecurity_NoAPIKeyOrTokenLogging` | — | README |
