# Platform Audit Capability (between Tasks 17 and 18), original criteria AUD-01…AUD-36

Source: `Downloads\audit-capability-prompt.md` §11. Criterion IDs are the originals. Real-infrastructure scenarios S1–S7 come from the audit kit (`audit-real-infra-verification-kit`). The CI job runs them as `audit-kit-S1`…`S7` (AE-79) on real Kafka and MinIO; they have passed 23/0 in runs #7–#10 (before that, only a dry run against substitutes existed). **AE-79 is a completion gate** for the audit capability (owner, 2026-12-10, review pack R-75): a FAIL blocks acceptance of the capability and its AUD rows; it stays separate from Task 20's NS-86. Owner decision: ACCEPT / REJECT / CHANGE: ______

"**Proposed SUPERSEDED**" has the same meaning as in the Task 18 checklist.

| ID | Requirement | Check | Needs | Source |
|---|---|---|---|---|
| AUD-01 | `Record` validates input and returns `ErrInvalidEvent` before any SQL | `go:packages/audit:TestRecord_ValidationBeforeSQL` | — | §11 |
| AUD-02 | The redaction guard rejects credential-like content, including nested and through the services | `go:packages/audit:TestAUD02_*`; `go:packages/audit:TestSensitiveKeyName`; `go:packages/audit:TestSensitiveText`; `go:apps/model-registry-service:TestIntegration_Audit_UnsafePayloadRollsBack`; `go:apps/baseline-service:TestIntegration_Audit_BaselinePayloadIsAllowlistedDTO` | PG | §11 |
| AUD-03 | The canonical payload and its SHA-256 don't depend on key order | `go:packages/audit:TestRecord_CanonicalPayload` | — | §11 |
| AUD-04 | A principal/`app.tenant_id` mismatch → `ErrTenantMismatch`, no row | `go:packages/audit:TestRecord_TenantMismatch`; `go:packages/audit:TestIntegration_TenantMismatch` | PG | §11 |
| AUD-05 | Commit writes exactly one outbox row | `go:packages/audit:TestIntegration_RecordCommitWritesOneRow` | PG | §11 |
| AUD-06 | Rollback writes none | `go:packages/audit:TestIntegration_RecordRollbackWritesNothing` | PG | §11 |
| AUD-07 | An outbox failure rolls back the mutation | `go:packages/audit:TestIntegration_OutboxFailureRollsBackMutation` | PG | §11 |
| AUD-08 | `fddp_app` can only INSERT its own tenant's outbox rows | `go:packages/audit:TestIntegration_ProducerLeastPrivilege` | PG | §11 |
| AUD-09 | `audit_log_pointers` is append-only for every role, owner included | `go:packages/audit:TestIntegration_AuditLogPointersAppendOnly` | PG | §11 |
| AUD-10 | The role migration fails closed on unsafe pre-existing roles | `go:packages/audit:TestIntegration_Migration0016RolesFailClosed` | PG | §11 |
| AUD-11 | Migrations apply once, re-runs skip, frozen migrations unchanged | `go:packages/audit:TestIntegration_MigrationRunner`; `job:db-migrate-rerun` | PG | §11 |
| AUD-12 | The relay publishes: object with SHA-256 metadata, Kafka message keyed by tenant with trace header, `published_at` set | `go:apps/audit-service:TestRelay_PublishesEvent`; `job:audit-kit-S1` | PG KF S3 | §11 |
| AUD-13 | Relay crash safety (after object put, after produce) → exactly one final record | `go:apps/audit-service:TestRelay_CrashSafety`; `job:audit-kit-S4`; `job:audit-kit-S5` | PG KF S3 | §11 |
| AUD-14 | Two relays on one backlog store every event exactly once | `go:apps/audit-service:TestRelay_Concurrency` | PG KF S3 | §11 |
| AUD-15 | Kafka or MinIO outages: producers unaffected, the backlog drains, no loss | `go:apps/audit-service:TestRelay_OutageTolerance`; `job:audit-kit-S2`; `job:audit-kit-S3` | PG KF S3 | §11 |
| AUD-16 | The sink stores one complete row per event, under the event's tenant | `go:apps/audit-service:TestSink_StoresRecordAndAttributesActor` | PG KF | §11 |
| AUD-17 | The sink is idempotent (3 deliveries → 1 row) | `go:apps/audit-service:TestSink_Idempotent`; `job:audit-kit-S6` | PG KF | §11 |
| AUD-18 | The sink commits offsets only after the DB commit (kit S8 is unit-only) | `go:apps/audit-service:TestSink_OffsetsAfterCommit` | PG KF | §11 |
| AUD-19 | Malformed events: no row, offset advances, sanitized log. **Changed by migration 0018**: such events are now written to `audit_sink_quarantine` (durably, before the offset commit) instead of only being skipped. Owner decisions 2026-12-10: the changed behaviour accepted (R-23) and 0018 approved for deployment (R-08) | `go:apps/audit-service:TestSink_MalformedEventsQuarantined`; `go:apps/audit-service:TestSink_QuarantineDurableBeforeOffsetCommit`; `go:apps/audit-service:TestDecodeAuditEvent_Malformed`; `go:packages/audit:TestIntegration_QuarantinePrivileges`; `review` | PG KF | §11, 0018 |
| AUD-20 | The stored object's SHA-256 equals the row and the object metadata | `go:apps/audit-service:TestRelay_PublishesEvent` | PG KF S3 | §11 |
| AUD-21 | The relay refuses to overwrite a different existing object and does not mark it published | `go:apps/audit-service:TestRelay_RefusesToOverwriteDifferentObject` | PG KF S3 | §11 |
| AUD-22 | Tenant B can't read A's audit pointers | `go:apps/audit-service:TestSink_TenantIsolation` | PG | §11 |
| AUD-23 | Actor attribution for OIDC and API-key principals; `actor_id` only on a `users.sso_subject` match | `go:apps/audit-service:TestSink_StoresRecordAndAttributesActor`; `go:packages/audit:TestRecord_InsertArgumentsAndActorTypes` | PG KF | §11 |
| AUD-24 | Secrets are never stored or logged anywhere | `go:apps/audit-service:TestSecretsNeverStoredOrLogged`; `go:apps/audit-service:TestConfigSummaryHasNoSecrets` | PG KF S3 | §11 |
| AUD-25 | End to end: registry `POST /v1/models` on real PG + Kafka + MinIO → exactly one `model.created` record in pointers and storage | `go:apps/audit-service:TestRun_EndToEnd`; `job:audit-kit-S1` | PG KF S3 | §11 |
| AUD-26 | Retrofit: each existing registry/baseline mutation audits once on success, never on failure | `go:apps/model-registry-service:TestIntegration_Audit_*`; `go:apps/baseline-service:TestIntegration_Audit_*` | PG | §11 |
| AUD-27 | The retrofit left registry and baseline behaviour unchanged. **Proposed SUPERSEDED** for "same pass counts as baseline": replaced by "both suites pass in full on the final code" | `job:go-all-modules` | PG | §11 |
| AUD-28 | With Kafka, MinIO and audit-service down, mutations still succeed and outbox rows accumulate | `go:apps/audit-service:TestProducerAvailability`; `job:audit-kit-S7` | PG KF S3 | §11 |
| AUD-29 | `gen/generate.sh` reproduces the committed generated code byte for byte | `job:proto-regen-identical` | — | §11 |
| AUD-30 | `audit_event.proto` evolved additively and validates | `cmd:protoc --proto_path=packages/schema-contracts -o /dev/null packages/schema-contracts/events/v1/audit_event.proto`; `review` | — | §11 |
| AUD-31 | Build hygiene in every Go module | `job:go-hygiene` | — | §11 |
| AUD-32 | Frozen regression. **Proposed SUPERSEDED**: replaced by "every suite passes on the final code" | `job:go-all-modules`; `job:python-projects`; `job:web-dashboard` | PG TS RD KF S3 | §11 |
| AUD-33 | The structure check passes. **Proposed SUPERSEDED** for the scope diff vs the pre-audit baseline (can't be re-measured) | `cmd:bash tools/verify-structure.sh`; `review` | — | §11 |
| AUD-34 | ADR-0006 and the READMEs describe guarantees G-1…G-10 as tested and state the `fddp_app` forgery limitation. ADR-0006 Accepted by the owner on 2026-12-10 | `review` | — | §11 |
| AUD-35 | `packages/audit/README.md` publishes the integration contract with a worked example | `review` | — | §11 |
| AUD-36 | Docs lint: no findings after the r4 fix; links resolve | `job:docs-lint`; `job:docs-links` | — | §11 |
