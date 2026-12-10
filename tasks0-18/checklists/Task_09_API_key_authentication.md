# Task 9: API-key authentication (EDD §22)

Rebuilt from `packages/auth-middleware/README.md` ("Task 9"), migration `0015_add_api_key_lookup_function.sql` and the `apikey_*_test.go` files. Owner decision: ACCEPT (2026-12-10, review pack R-66)

| ID | Requirement | Check | Needs | Source |
|---|---|---|---|---|
| T09-01 | Keys are 32 random bytes, base64url without padding, and unique; the stored form is a deterministic hex SHA-256 | `go:packages/auth-middleware:TestGenerateKey_*`; `go:packages/auth-middleware:TestHashKey_*` | — | apikey_hash.go |
| T09-02 | A valid `X-Api-Key` yields the right principal; missing, unknown, malformed or revoked keys fail without panicking | `go:packages/auth-middleware:TestAPIKeyAuthenticator_ValidKey_ProducesCorrectPrincipal`; `go:packages/auth-middleware:TestAPIKeyAuthenticator_MissingHeader_Fails`; `go:packages/auth-middleware:TestAPIKeyAuthenticator_UnknownKey_Fails`; `go:packages/auth-middleware:TestAPIKeyAuthenticator_MalformedInput_FailsWithoutPanic`; `go:packages/auth-middleware:TestAPIKeyAuthenticator_RevokedKey_Fails` | PG RD | apikey_authenticator.go |
| T09-03 | Error messages do not reveal why authentication failed; the hash comparison is constant-time | `go:packages/auth-middleware:TestAPIKeyAuthenticator_ErrorMessagesDoNotDistinguishFailureReasons`; `go:packages/auth-middleware:TestAPIKeyAuthenticator_ConstantTimeComparisonRejectsHashMismatch` | PG RD | README |
| T09-04 | Postgres lookup goes through the SECURITY DEFINER function: it returns only the expected columns, unauthorized roles cannot execute it, and it cannot be used to bypass RLS on other tables | `go:packages/auth-middleware:TestPgxAPIKeyLookup_*`; `go:packages/auth-middleware:TestSecurityDefinerFunction_*` | PG | 0015 |
| T09-05 | Redis cache: cache-first, 5-minute TTL, key derived from the hash, the raw key is never stored, and a cache error falls back to Postgres | `go:packages/auth-middleware:TestAPIKeyCache_*`; `go:packages/auth-middleware:TestAPIKeyAuthenticator_Cache*` | RD PG | apikey_cache.go |
| T09-06 | After revocation, a cached key keeps working only until its TTL expires (bounded staleness, EDD §22) | `go:packages/auth-middleware:TestAPIKeyAuthenticator_BoundedStalenessAfterRevocation_DocumentedBehavior`; `go:packages/auth-middleware:TestAPIKeyAuthenticator_RevokedResult_IsCached`; `review` | RD PG | README |
