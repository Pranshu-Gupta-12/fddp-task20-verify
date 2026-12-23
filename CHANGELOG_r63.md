# r63 changelog (2026-12-23)

Built from r61 (checkpoint `aef47bc7…fe7f`; r62 changed only the workflow) by `build_r63.py`. New checkpoint `4fe5ef69a0f2fe6c4268577763a3456917e1fc0801402449bf4611708f7aeb76`, **670 files** (was 660): 25 changed, 10 added. One migration (`0038`). The verification kits are unchanged.

**Why:** Task 38, batch upload. Owner decision B1 (2026-12-23): files go to the platform's own storage. Everything else from the EDD and earlier decisions (`FDDP_Next\BATCH_UPLOAD_SCOPE.md`, B2–B10). The owner said "Yes, build r63". The owner's Task 37 approvals (ADR-0027, `0037`, completion) are also marked in the docs.

| Area | Change |
|---|---|
| Migration `0038_batch_upload.sql` | table `batch_upload_jobs` (RLS and the restrictive tenant assertion); `fddp_ingestion` reads its tenant's jobs and inserts six columns; login `fddp_batch_upload` with four definer functions only; attempts fence each other; fail-closed; self-check |
| Ingestion service | `POST /v1/predictions/batch-upload/files` (signed link, one object, exact size, 15 minutes), `POST /v1/predictions/batch-upload`, `GET /v1/predictions/batch-upload/{batch_job_id}`; the worker (CSV and Parquet, the rules of single predictions, blocks of 500, resume after a crash, deletion of uploads); off by default (503); graceful shutdown; new dependencies: the AWS S3 SDK and parquet-go at the versions the other modules use |
| Contract | the three operations and their schemas; client regenerated |
| Gateway | three routes built (41 built, 3 contract-only), API key, scope `ingest`; Envoy route; end-to-end `TestBatchUploadE2E_FilesCrashAndIsolation` |
| Docs | ADR-0028 (Proposed), architecture index, READMEs of the root, ingestion service, gateway, contract and db-schema ("Not approved" row) |

**Harness** (verification repository): new step `batch-upload-e2e.sh` (gateway, MinIO, the worker killed with SIGKILL in the middle of a 200000-row file, Kafka, archive, usage), registered in `run-acceptance.sh` and `checker.py`; `db-0038-batch-upload`; one more expected grant in `db-0024-grant-matrix`; the new login's password; the quick test offers `batch-upload-e2e`, now the first and default step; checklist `Task_38_Batch_upload.md` (T38-01…T38-15).

## Local verification (2026-12-23)

- Go: every module vets (the audit service's test file only on Linux, as before); gofmt clean; unit tests pass for the ingestion service and the gateway (the other modules are unchanged since r61 and were not re-run). Database and end-to-end tests skip here.
- Dashboard: client regenerated; typecheck clean; 92 tests pass.
- Docs lint 0 errors; links 144, 0 broken; structure 112 passed; the 45 static checklist commands pass on r63 (T38-01 and T38-13 fail on r61, as expected).
- Build: the extracted checkpoint equals the working tree (670 files; tree manifest OK); package `SHA256SUMS` OK.
- Not run locally: `0038` (no PostgreSQL here, so its SQL has not been executed yet), uploads to a real object store, the worker against real services, `db-0038-batch-upload`, `batch-upload-e2e`, Task 20.

## Expected in the next run

541 rows (526 plus 15 for Task 38): T38-02…T38-13 PASS, T38-01 PASS + REVIEW, T38-14 and T38-15 REVIEW; 0 FAIL. Most likely to need a fix: `0038` and `batch-upload-e2e` (first execution). It is also the first run of the parallel workflow (r62).
