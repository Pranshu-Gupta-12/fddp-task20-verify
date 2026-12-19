# r40 changelog (2026-12-19)

Built from r39 (checkpoint `e4ef5efd…c194`) by `build_r40.py`. New checkpoint
`6742e5d5628c059ba1a718543c8c8a03ab40db305394ee5af9df058cb530d61f`,
**572 files** (25 changed, 7 added). No downloads.

**Why:** Task 29, alerting on concept drift. The owner scoped it on 2026-12-19 (decisions M1–M8, `FDDP_Next\ALERTING_BATCH_CONCEPT_SCOPE.md`) and said "Yes, build r40".

## Product (checkpoint)

| Area | Change |
|---|---|
| `0030_concept_alerting.sql` (new) | `concept_evaluation_queue` (RLS; no table privilege for any login); `concept_enqueue` for `fddp_batch`; `concept_queue_claim` and `concept_queue_finish` for `fddp_alert_engine` |
| Alert-rule service | concept metrics (13 names) with the label checked against the version's `performance_spec`, metric suited to the target's task and score, domains; `suppression_window` in days (1d–30d) for concept rules only, also on PATCH (against the stored metric); `r29_concept_rules_test.go`, `r29_concept_rules_integration_test.go`; `validation_test.go` adjusted (`1d` is now valid statically) |
| Alert engine | `concept.go`: a loop claiming queued target-days every `ALERT_ENGINE_CONCEPT_POLL_INTERVAL` (30 s) and evaluating them through `store.process` (rule locking, alert, audit, outbox); concept days ignore the watermark, windows never move back (`GREATEST`), days outside `ALERT_ENGINE_CONCEPT_LOOKBACK_DAYS` (30) are finished without evaluation; `ALERT_ENGINE_DEFAULT_CONCEPT_SUPPRESSION` (7d), `ALERT_ENGINE_CONCEPT_ENABLED`; unit and integration tests |
| Batch worker | `ConceptDay` queues every written target-day inside the label lookback (metrics and CUSUM) through `concept_enqueue` after the metrics commit; `enqueued` in the result and log; test |
| Contract | alert-rule `metric_type` enum + 13 names; `suppression_window` pattern and descriptions with days. Dashboard client regenerated |
| Docs | ADR-0019 (Proposed); READMEs: root, architecture index, alert-rule service, alert engine, batch worker, dispatch worker, db-schema (approval row "Not approved") |

## Harness (verification repository)

- `concept-alert-e2e.sh` (new): Temporal by digest (port 17533), ingestion on 18680, the real batch worker and alert engine (own logins set explicitly); the checks of T29-10.
- `db-checks.sh`: `db-0030-concept-queue`; `db-0027-batch-role`'s function list adds `concept_enqueue`.
- `run-acceptance.sh` (check and step), `checker.py`, `sanitize-results.py` (API keys); `checklists/Task_29_Concept_alerting.md` (T29-01…T29-15).

## Local verification (2026-12-19)

- Before the build: the working tree started from r39 (`verify39`), checked file for file.
- Go: vet and tests of every module pass except the three known Windows-only failures; new tests `TestConceptRules_*` (3), `TestConcept_*` (4); the database integration tests skip locally.
- Python (batch worker): 33 passed, 2 skipped; ruff clean; all modules compile.
- Dashboard: client regenerated offline, typecheck 0 errors, vitest 48/48.
- Docs lint 0 errors; links 106, 0 broken; structure 110/0; the new checklist commands (T29-01, T29-02, T29-12) pass; the other checklist commands give the same results as on r39.
- Build: the extracted checkpoint (`verify40`) equals the working tree (572 files; tree manifest OK); package `SHA256SUMS` OK; expected inputs 3/3 OK; the old checkpoint hash appears in no file outside `inputs/`.
- **Not run locally:** SQL (`0030`), Kafka, MinIO, Temporal, `concept-alert-e2e`.

## Risks to watch in the run

- `0030`'s SQL and its functions run for the first time.
- `concept-alert-e2e` is the first harness step that runs the alert engine binary in the tasks job (its consumer group also reads earlier steps' stream events, as no-ops for these tenants).
- The engine's evaluator, relay and concept loop share its connection pool (4 connections).
