# Task 14: Baseline Service (static baselines)

Rebuilt from `apps/baseline-service/README.md` and its tests. The audit tests in this service belong to the Platform Audit Capability. Owner decision: ACCEPT / REJECT / CHANGE: ______

| ID | Requirement | Check | Needs | Source |
|---|---|---|---|---|
| T14-01 | Only two operations exist: POST and GET a baseline under a model version (no list, update or delete) | `go:apps/baseline-service:TestOnlyTwoOperations` | — | README "Endpoints" |
| T14-02 | Creating a static baseline returns 201 with `computed_stats` left out while it is NULL; the tenant comes from the Principal | `go:apps/baseline-service:TestCreate_StaticSucceeds_ComputedStatsOmitted_TenantFromPrincipal` | — | README "Response" |
| T14-03 | `type: rolling` returns 501 and stores nothing | `go:apps/baseline-service:TestCreate_RollingIs501_NothingStored` | — | README "Errors" |
| T14-04 | Validation → 400: unknown or server-managed fields, body over 64 KiB, bad UUIDs, bad `type` or `reference_pointer` | `go:apps/baseline-service:TestCreate_ValidationErrors`; `go:apps/baseline-service:TestDecodeCreateRequest_Outcomes`; `go:apps/baseline-service:TestIsValidUUID` | — | README "Request" |
| T14-05 | `reference_pointer` must be a strict `s3://` URI (≤ 1,024 bytes, no whitespace, control or invisible formatting characters, no query, fragment or percent-encoding); it is stored, never dereferenced | `go:apps/baseline-service:TestReferencePointer_*` | — | README "reference_pointer" |
| T14-06 | Auth: 401 for missing, invalid or role-less JWTs; RBAC matrix; API-key principals are denied | `go:apps/baseline-service:TestAuth_Unauthenticated401`; `go:apps/baseline-service:TestRBAC_*` | — | README "Authentication and RBAC" |
| T14-07 | One identical 404 for missing, other-tenant, wrong-model and wrong-version cases; internal errors don't leak details | `go:apps/baseline-service:TestCreate_NotFoundCasesAreIdentical`; `go:apps/baseline-service:TestCreate_InternalErrorDoesNotLeak`; `go:apps/baseline-service:TestGet_SucceedsAndHonoursHierarchy` | — | README "Errors" |
| T14-08 | On real Postgres: create then get, tenant isolation and hierarchy, database-layer guarantees, security rejections | `go:apps/baseline-service:TestIntegration_EndToEnd_CreateThenGet`; `go:apps/baseline-service:TestIntegration_TenantIsolationAndHierarchy`; `go:apps/baseline-service:TestIntegration_DatabaseLayerGuarantees`; `go:apps/baseline-service:TestIntegration_SecurityRejections` | PG | integration_test.go |
| T14-09 | Rolling baselines and computed statistics are out of Phase 1 scope, as recorded | `review` | — | README "Not in this service" |
