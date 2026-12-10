# Task 8: Authentication framework (EDD §22, §28)

Rebuilt from `packages/auth-middleware/README.md` (files tagged Task 8: principal.go, authenticator.go, middleware.go, context.go) and `middleware_test.go`. Owner decision: ACCEPT (2026-12-10, review pack R-65)

| ID | Requirement | Check | Needs | Source |
|---|---|---|---|---|
| T08-01 | Successful authentication puts the `Principal` into the request context for the handler | `go:packages/auth-middleware:TestMiddleware_SuccessfulAuthentication_PropagatesPrincipal` | — | middleware.go |
| T08-02 | Failed authentication returns 401 and never reaches the handler | `go:packages/auth-middleware:TestMiddleware_FailedAuthentication_Returns401`; `go:packages/auth-middleware:TestMiddleware_FailedAuthentication_NeverReachesHandler` | — | middleware.go |
| T08-03 | `FromContext` reports absent when no principal was set | `go:packages/auth-middleware:TestFromContext_AbsentWhenNeverSet` | — | context.go |
| T08-04 | `Principal.Role` values are compatible with the RBAC roles and the `users.role` constraint | `go:packages/auth-middleware:TestRoleValuesCompatibleWithRBAC` | — | README |
| T08-05 | The tenant comes only from the verified credential, never from a client-supplied value (EDD §28) | `go:packages/auth-middleware:TestOIDCAuthenticator_TenantSpoofing_*`; `go:packages/auth-middleware:TestAPIKeyAuthenticator_TenantIsolation_TwoKeysProduceDistinctTenants` | PG RD | README "Principal and context" |
| T08-06 | The whole module builds and vets cleanly | `job:go-all-modules` | — | go.yml |
| T08-07 | **r7/r8:** principals whose tenant is missing or suspended are refused (fail closed, 30 s cache), and all six HTTP services wire the check, including notification-service (r8) | `go:packages/auth-middleware:TestRequireActiveTenant_*`; `cmd:for s in model-registry-service baseline-service alert-rule-service ingestion-service query-service notification-service; do grep -q 'RequireActiveTenant(' apps/$s/main.go \|\| { echo "missing in $s"; exit 1; }; done` | — | tenant_guard.go; r8 notification-service README |
