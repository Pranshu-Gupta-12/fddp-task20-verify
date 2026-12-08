# Task 18: Alert Rule Service (CRUD), original criteria AC-01…AC-50

Source: `Downloads\task18-implementation-prompt (1).md` (**Revision 2**, §10, 49 criteria, AC-29 unused). The older `task18-implementation-prompt.md` (45 criteria, no audit) is superseded by Revision 2, which the code was built against. Criterion IDs are the originals. Owner decision: ACCEPT / REJECT / CHANGE: ______

"**Proposed SUPERSEDED**" means the criterion measured a one-time change against the Task 17 baseline. Later tasks changed the same files, so it can't be re-run as written. The row says what replaces it; you approve or reject that.

| ID | Requirement | Check | Needs | Source |
|---|---|---|---|---|
| AC-01 | Creating a valid rule returns 201 with the 8-field `AlertRule`; the row's tenant is the principal's | `go:apps/alert-rule-service:TestAPI_CreateValid`; `go:apps/alert-rule-service:TestIntegration_CRUDAndAudit` | PG | §10 |
| AC-02 | List returns exactly the rules, ordered bytewise, byte-identical on repeat | `go:apps/alert-rule-service:TestAPI_List`; `go:apps/alert-rule-service:TestIntegration_CRUDAndAudit` | PG | §10 |
| AC-03 | Each missing required field or wrong JSON type → 400 naming the field; no repo or audit calls | `go:apps/alert-rule-service:TestAPI_RequiredFields`; `go:apps/alert-rule-service:TestValidateCreate` | — | §10 |
| AC-04 | Threshold domain per metric (psi ≥ 0, ks/js ≤ 1, finite) | `go:apps/alert-rule-service:TestAPI_ThresholdDomain` | — | §10 |
| AC-05 | Metric must suit the feature type; nothing stored for 400s | `go:apps/alert-rule-service:TestAPI_FeatureSuitability`; `go:apps/alert-rule-service:TestCheckFeature` | — | §10 |
| AC-06 | Invalid UTF-8 body → 400 "request body must be valid UTF-8", nothing stored; bad enums and name limits → 400 | `go:apps/alert-rule-service:TestAPI_EncodingEnumsNames`; `go:apps/alert-rule-service:TestReadBody` | — | §10 |
| AC-07 | Body hygiene (unknown fields, two objects, > 16 KiB) and suppression-window grammar | `go:apps/alert-rule-service:TestAPI_BodyHygieneAndSuppression` | — | §10 |
| AC-08 | PATCH changes only the supplied columns | `go:apps/alert-rule-service:TestAPI_PartialUpdate`; `go:apps/alert-rule-service:TestValidateUpdate` | — | §10 |
| AC-09 | Update restrictions (`{}`, immutable fields, out-of-domain threshold) → 400, row unchanged, no audit | `go:apps/alert-rule-service:TestAPI_UpdateRestrictions` | — | §10 |
| AC-10 | DELETE → 204 empty, then 404 | `go:apps/alert-rule-service:TestAPI_Delete` | — | §10 |
| AC-11 | Every authentication failure → 401 `unauthorized\n`, no handler/repo/audit calls | `go:apps/alert-rule-service:TestAPI_AuthenticationFailures` | — | §10 |
| AC-12 | Pagination limits, including overflow pages → 400, never a negative offset, SQL error or 500 | `go:apps/alert-rule-service:TestAPI_Pagination`; `go:apps/alert-rule-service:TestParseListParams`; `go:apps/alert-rule-service:TestIntegration_PaginationExtremes` | PG | §10 |
| AC-13 | Every JSON response decodes against the contract schemas, no extra fields | `go:apps/alert-rule-service:TestAPI_CreateValid`; `review` (confirm the decode helper covers 400/403/404/409/500 bodies) | — | §10 |
| AC-14 | Owner, Admin and ML Engineer may do all 4 operations | `go:apps/alert-rule-service:TestAPI_RoleMatrix` | — | §10 |
| AC-15 | Viewer: list only, others 403 with no repo/audit calls | `go:apps/alert-rule-service:TestAPI_RoleMatrix` | — | §10 |
| AC-16 | Billing Admin: 403 on all 4 | `go:apps/alert-rule-service:TestAPI_RoleMatrix` | — | §10 |
| AC-17 | Authorization is checked before validation (403, not 400) | `go:apps/alert-rule-service:TestAPI_AuthorizationBeforeValidation` | — | §10 |
| AC-18 | No API-key access; with key + bearer, the bearer wins | `go:apps/alert-rule-service:TestAPI_NoAPIKeyAccess` | — | §10 |
| AC-19 | The auth middleware is reused unchanged (no fork). **Proposed SUPERSEDED** for "byte-identical to the Task 17 baseline": replace with "the service uses `NewOIDCAuthenticator` from `packages/auth-middleware`, no copy" | `cmd:grep -q 'NewOIDCAuthenticator' apps/alert-rule-service/main.go apps/alert-rule-service/server.go`; `cmd:! grep -rq 'func NewOIDCAuthenticator' apps/alert-rule-service`; `review` | — | §10 |
| AC-20 | Tenant B can't list, patch or delete A's rules (404; A's rows unchanged; no audit) | `go:apps/alert-rule-service:TestIntegration_CrossTenantIsolation` | PG | §10 |
| AC-21 | Creating under another tenant's model/version → 404, no row anywhere | `go:apps/alert-rule-service:TestIntegration_CrossTenantIsolation` | PG | §10 |
| AC-22 | No inconsistent rows through the service (mixed-tenant or mismatched parent ids → 404) | `go:apps/alert-rule-service:TestIntegration_CrossTenantIsolation` | PG | §10 |
| AC-23 | Uniform 404 for every missing, foreign or wrong-path variant | `go:apps/alert-rule-service:TestIntegration_CrossTenantIsolation` | PG | §10 |
| AC-24 | The tenant can't be forged (body → 400; query and header ignored) | `go:apps/alert-rule-service:TestAPI_TenantNotForgeable` | — | §10 |
| AC-25 | RLS fails closed and is transaction-local | `go:apps/alert-rule-service:TestIntegration_RLSFailClosedAndTxLocal` | PG | §10 |
| AC-26 | SQL-injection-looking feature names are stored literally; table intact | `go:apps/alert-rule-service:TestIntegration_Injection` | PG | §10 |
| AC-27 | A malformed tenant claim → 500, no repo/audit calls | `go:apps/alert-rule-service:TestAPI_MalformedTenantClaim` | — | §10 |
| AC-28 | Isolation is documented accurately: all five §6 statements, nothing implying DB-enforced tenant consistency | `review` | — | §10, README, ADR-0007 |
| AC-30 | Stored values equal the request; suppression NULL when absent | `go:apps/alert-rule-service:TestIntegration_CRUDAndAudit` | PG | §10 |
| AC-31 | Deleting a rule referenced by an alert → 409; both remain; no audit | `go:apps/alert-rule-service:TestIntegration_ReferencedDelete` | PG | §10 |
| AC-32 | A forced DB timeout → 500 with no partial change, no audit | `go:apps/alert-rule-service:TestIntegration_AtomicTimeout` | PG | §10 |
| AC-33 | Rules can be created under a deprecated version | `go:apps/alert-rule-service:TestIntegration_CRUDAndAudit` | PG | §10 |
| AC-34 | Concurrent PATCHes both apply; PATCH racing DELETE → 404, never 500 | `go:apps/alert-rule-service:TestIntegration_Concurrency` | PG | §10 |
| AC-35 | Two identical creates give two rules with distinct ids | `go:apps/alert-rule-service:TestIntegration_CRUDAndAudit` | PG | §10 |
| AC-36 | A successful create writes exactly one `alert_rule.created` audit record | `go:apps/alert-rule-service:TestIntegration_CRUDAndAudit` | PG | §10 |
| AC-37 | A successful update writes exactly one `alert_rule.updated` record with before/after of the changed fields | `go:apps/alert-rule-service:TestIntegration_CRUDAndAudit` | PG | §10 |
| AC-38 | A successful delete writes exactly one `alert_rule.deleted` record | `go:apps/alert-rule-service:TestIntegration_CRUDAndAudit` | PG | §10 |
| AC-39 | Failures and lists write no audit; a forced audit failure → 500 and the mutation rolls back | `go:apps/alert-rule-service:TestIntegration_AuditAtomicity`; `go:apps/alert-rule-service:TestAPI_AuditFailureIs500` | PG | §10 |
| AC-40 | Audit coverage (FR-11) is claimed only because AC-36…AC-39 pass | `review` | — | §10 |
| AC-41 | OpenAPI is valid, and the alert-rule changes are confined to 4 operations + 3 schemas | `cmd:openapi-spec-validator packages/schema-contracts/openapi/openapi.yaml`; `review` | — | §10 |
| AC-42 | The generated dashboard client is deterministic and matches the contract | `ts:apps/web-dashboard:src/test/generated-sync.test.ts::*`; `job:web-dashboard` | — | §10 |
| AC-43 | The structure check passes, and a stray `go.mod` still makes it fail | `cmd:bash tools/verify-structure.sh`; `job:structure-stray-gomod` | — | §10 |
| AC-44 | Logs and audit records contain no token, Authorization value, body, feature name or DSN | `go:apps/alert-rule-service:TestAPI_LogsContainNoSecrets`; `go:apps/alert-rule-service:TestIntegration_SecretsNotLeaked` | PG | §10 |
| AC-45 | Build hygiene: `gofmt -l` empty, `go vet`, `go build -mod=readonly`, `go test -race` | `job:go-hygiene` | — | §10 |
| AC-46 | Frozen regression. **Proposed SUPERSEDED**: the Task 18-era test counts are out of date; replaced by "every suite of every module passes on the final code, none skipped" | `job:go-all-modules`; `job:python-projects`; `job:web-dashboard` | PG TS RD KF S3 | §10 |
| AC-47 | Scope: only allowlisted paths changed vs the Task 17 baseline. **Proposed SUPERSEDED**: can't be re-measured after Tasks 19–20; the Task 18 report is the record | `review` | — | §10 |
| AC-48 | The generated client diff was limited to alert-rule symbols. **Proposed SUPERSEDED** by AC-42 on the final code (Task 20 regenerated the client again) | `review` | — | §10 |
| AC-49 | The dashboard typechecks, tests and builds | `job:web-dashboard` | — | §10 |
| AC-50 | Docs lint: no findings (stricter than "no new findings", after the r4 fix); relative links resolve | `job:docs-lint`; `job:docs-links` | — | §10 |
