# r32 changelog (2026-12-15)

Built from r30 (checkpoint `ef551418…416f`) by `build_r32.py`. New checkpoint
`b979a755f9c60e1d5126d27fff8daa88d0ce5fb43696888876ca73697218d43b`,
**554 files** (47 changed, 17 added). The kits are unchanged. **r31 is skipped
on purpose**, so package and GitHub run numbers line up again (GitHub #30 was an
extra run on r29).

**Why:** Task 27, ground truth and concept drift (EDD Phase 4, part 2). The owner's decisions C1–C7 of 2026-12-15 are in `FDDP_Next\P4_BATCH_CONCEPT_DRIFT_SCOPE.md` §9.4, the build plan §9.5. The owner said "Yes, build r32".

## Product

| Area | Change |
|---|---|
| Contract | **New** `events/v1/ground_truth_event.proto` (`GroundTruthEvent`). `openapi.yaml`: `event_id` required on `GroundTruthSubmission` (labels non-empty), 400 response; `performance_spec` (`PerformanceSpec`, `PerformanceTarget`) on model versions; PATCH changes status **or** spec; the drift endpoint's `metric_type` gains the concept names (only with `resolution=1d`). `schema-contracts` README topic table. |
| `apps/ingestion-service` | `POST /v1/ground-truth`: tenant and `ingest` scope, version is the tenant's under the model (else 404), `event_id` a UUID, labels declared prediction outputs of the same type (partial allowed; no `prediction_schema` → 400; deprecated version still accepted); `GroundTruthEvent` to `ground_truth.raw` (created at start-up, `KAFKA_GROUND_TRUTH_RAW_*`), predictions' partition key, 202 with the label's own id. Generated Go code for the new message (`gen/generate.sh` updated). 9 new tests. |
| `workers/archival-worker` | `ARCHIVE_SOURCE=ground_truth` (default `predictions` unchanged): topic `ground_truth.raw`, group `archive-ground-truth`, `labelRow` Parquet under `ground_truth/tenant_id=<t>/date=<arrival>/`; object keys and the retention purge scoped to the mode's root. Generated code updated. 6 new tests. |
| `apps/model-registry-service` | `performance_spec` on create and PATCH (one change per request), validated against `prediction_schema`, stored normalized; audit `model_version.performance_spec_updated`. 4 new unit tests, 1 integration test (real database, CI). |
| `apps/api-gateway` | `POST /v1/ground-truth` built (ingestion service, API key, scope `ingest`); Envoy routes it; 18 built, 19 contract-only operations; README counts. |
| `0028_performance_spec.sql` (new) | `model_versions.performance_spec` (JSONB, objects only); `list_concept_targets()` for `fddp_batch` only. |
| `timeseries/0007_concept_metrics.sql` (new) | `metrics_concept_replace` (one day, one kind, exact, tenant-checked, bounded) and `metrics_concept_series` (tenant-checked, ≤ 366 days) for `fddp_metrics_batch` only. |
| `workers/batch-worker` | `concept.py` (accuracy, F1, AUC with average ranks, Brier, ECE 10 bins, macro F1; standardized one-sided CUSUM), `concept_job.py` (the join: lookback, latest label wins, inline labels, affected days, CUSUM over 90 days), archive reader for labels and chosen columns, `ConceptStore` (one transaction per tenant), `ConceptDay` workflow (also in `NightlyBatch`, `concept_tenants` in its result), `concept-day` CLI, `BATCH_LABEL_LOOKBACK_DAYS` (30, 7–90) and `BATCH_CONCEPT_MIN_LABELS` (30). 15 new tests. |
| `apps/query-service` | Concept metric names accepted only with `resolution=1d` (else 400, before any database call). 2 new tests. |
| Dashboard | Generated client regenerated offline (same 0.99.0 generator, `node_modules` already on disk); type-check clean, 48/48 tests pass; UI unchanged. |
| Docs | **New** ADR-0017 (Proposed); READMEs of ingestion, archival worker, registry, batch worker, query service, db-schema (`0028`, `ts/0007` sections; approval rows "Not approved"), audit (action), root (Task 27 pending verification; Task 28 onward); architecture index. |

## Harness (repository, outside the package)

- **`concept-e2e.sh` (new):** pinned Temporal dev server; tenants T and U with specs; predictions (10 with inline labels) and 33 delayed labels through the real ingestion service (partial, a correction, an unknown event, U's event with T's key) plus 3 refused at intake; both archive modes; `ConceptDay` for T: metrics equal an independent computation, 2 unmatched, no write for U, re-run unchanged, today's accuracy 0.5, CUSUM ≥ 5 today and < 5 on 20 seeded days; the reader only through the view with T's assertion; `NightlyBatch` runs ConceptDay for both tenants; no label value in a log. The spec is set by SQL here; the registry's PATCH and audit are proven by its integration test. A label older than the lookback is covered by the unit tests (a 31-day-old archive cannot be made through the real services). The gateway path of `POST /v1/ground-truth` is in gateway-e2e's T23 decision matrix.
- **`db-checks.sh`:** new `db-0028-performance-spec` and `ts-0007-concept`; `db-0027-batch-role` and `ts-0006-batch` now expect the Task 27 functions in their exact lists.
- **`run-acceptance.sh`** (new checks, `concept-e2e` step), **`checker.py`**, **`sanitize-results.py`** (concept-e2e's API keys).
- **Checklists:** new `Task_27_Ground_truth_concept_drift.md` (T27-01…T27-19, lint 0 errors); `Task_23` T23-02 and T23-06 wording notes the Task 27 counts.

## Downloads (owner-approved)

- `protoc-21.12-win64.zip` (2,278,456 bytes, sha256 `71852a30cf62975358edfcbbff93086e8857a079c8e4d6904881aa968d65c7f9`) from the protobuf GitHub release v21.12, used only to generate the Go code locally; it matches the version the committed code and CI use (3.21.12). `protoc-gen-go` v1.34.2 was built from the local module cache.

## Local verification (2026-12-15)

- Go: gofmt clean; every module vets and tests pass except the three known Windows-only failures (audit-service `syscall.Kill`; notification-service and dispatch-worker startup tests), none touched by this build.
- Batch worker: 26 tests pass, 1 skipped (Temporal import, not installed locally); ruff clean.
- Protobuf: regenerating all 7 modules' bindings with protoc 3.21.12 is byte-identical; every proto compiles; OpenAPI valid.
- Dashboard: type-check clean, 48/48 tests.
- Docs lint 0 errors (61 files); links 97, 0 broken; structure 110 passed; checklist lint 0 errors; the cmd checks of T23-14, T24-01, T24-14, T25-01, T25-14, T26-01, T26-13, T27-01, T27-02, T27-16 pass; no carriage return, cache or stray file.
- Build: the extracted checkpoint equals the working tree (554 files; tree manifest OK); package `SHA256SUMS` OK; expected inputs 3/3 OK; the old checkpoint hash appears nowhere outside `inputs/`.
- **Not run locally:** any SQL, Kafka, MinIO, Temporal. `0028`, `timeseries/0007`, the label topic, the archival label mode, `ConceptDay` and `concept-e2e` run first in run #32.

## Environment note

Files in the older session scratchpad (`…\s\275193561088\scratchpad`) are being deleted over time on this machine: the extracted `protoc` lost 11 of 14 files within the session, and the local Go install had lost about 7,000 standard-library files (restored from its own archive). The working tree and `verify30` were checked complete against the r30 checkpoint before this build; the build's own checks would refuse a tree with missing files.

## Expected in run #32 (first run: CI-only issues likely)

- Task 20 and Task 21 Tier R as before (the kits apply `0028` and `timeseries/0007` to their own databases and use neither).
- Tasks 0–26 rows as in run #31 (T23-02/T23-06 now count 18 built operations); Task 27 adds 19 rows.
- Likely issues: the new topic and consumer group in CI; the archival label mode; `concept-e2e` timing; the exact-list database checks; join details with corrections.
