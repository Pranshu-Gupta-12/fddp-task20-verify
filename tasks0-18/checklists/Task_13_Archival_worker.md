# Task 13: Raw archival worker (ADR-0002)

Rebuilt from `workers/archival-worker/README.md`, ADR-0002 and the worker's tests. Owner decision: ACCEPT / REJECT / CHANGE: ______

| ID | Requirement | Check | Needs | Source |
|---|---|---|---|---|
| T13-01 | ADR-0002 is Accepted: archival is a separate worker consuming `predictions.raw` as group `archive`; the ingestion service is unchanged | `cmd:grep -q '^\*\*Status:\*\* Accepted' docs/architecture/ADR-0002-archival-worker.md`; `review` | — | ADR-0002 |
| T13-02 | Tenant and date come only from the event (`metadata.tenant_id`, `occurred_at` in UTC); invalid events are rejected | `go:workers/archival-worker:TestDecodeEvent_*` | — | README "Object layout" |
| T13-03 | Object keys follow `tenant_id=…/date=…/predictions.raw-p…-<first>-<last>.parquet`, are deterministic, and cannot be steered by path characters | `go:workers/archival-worker:TestPathComponentsAndObjectKey` | — | README "Object layout" |
| T13-04 | Parquet is lossless (round trip rebuilds the event), and a file never holds more than one tenant | `go:workers/archival-worker:TestParquetRoundTrip_AllVariants`; `go:workers/archival-worker:TestParquet_RefusesMixedTenants`; `go:workers/archival-worker:TestWorker_MixedTenantsSplitIntoSeparateFiles` | — | README "Parquet representation" |
| T13-05 | Buffers flush on size and on time, per partition | `go:workers/archival-worker:TestWorker_SizeTriggeredFlush`; `go:workers/archival-worker:TestWorker_TimeTriggeredFlush`; `go:workers/archival-worker:TestWorker_MultiplePartitionsAndBuffers` | — | README "Buffering and flushing" |
| T13-06 | At-least-once: offsets are committed only after a successful upload; upload or commit failures never cause an unsafe commit; undecodable records stop the worker loudly without committing | `go:workers/archival-worker:TestWorker_Upload*`; `go:workers/archival-worker:TestWorker_UndecodableRecord_FailsLoudlyWithoutCommit`; `go:workers/archival-worker:TestWorker_CommitFailureIsRetriedNextCycle`; `go:workers/archival-worker:TestWorker_ShutdownWithStorageDown_NoUnsafeCommit` | — | README "Offset commit semantics", "Failure semantics" |
| T13-07 | Clean shutdown flushes and commits; partition revoke flushes, partition loss drops without committing | `go:workers/archival-worker:TestWorker_CleanShutdownFlushesAndCommits`; `go:workers/archival-worker:TestWorker_RevokeFlushesAndForgets_LostDropsWithoutCommit` | — | README |
| T13-08 | Object storage: bucket created only if absent; put success and failure handled; a bucket check failure is an error | `go:workers/archival-worker:TestS3_*` | — | README "Object storage" |
| T13-09 | On real Kafka + MinIO: end-to-end archival, restart doesn't reprocess, replay is deterministic, a storage outage recovers and commits only after upload, an unreachable Kafka fails within a bound | `go:workers/archival-worker:TestIntegration_*` | KF S3 | integration_test.go |
| T13-10 | Config defaults and validation; credentials and payloads never appear in errors, summaries or logs | `go:workers/archival-worker:TestConfig_*`; `go:workers/archival-worker:TestWorker_LogsNeverContainCredentialsOrPayloads` | — | README "Configuration" |
