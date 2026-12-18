# r34 changelog (2026-12-18)

Built from r32 (checkpoint `b979a755…d43b`) by `build_r34.py`. New checkpoint
`f2ca341aaee5da2b2c151af8672618fe074d8ad63b5a5402698afcd1c40a8210`, still
**554 files** (5 changed, nothing added; the build refuses added files). **r33
is skipped on purpose** so the package matches the next GitHub run number.

**Why:** GitHub run #33 (r32) failed (REVIEW_PACK section AP). The owner said "Yes, build r34".

| Run #33 cause | Fix |
|---|---|
| 1. The registry's create with a `performance_spec` answered 500 on the real database (`TestIntegration_PerformanceSpec_StoredPatchedAudited`, also under `-race`): `packages/audit`'s allowlist (AUD-02) had no `performance_spec` for `model_version.created` and no action `model_version.performance_spec_updated`, so the audit write was refused. 18 rows failed through `go-all-modules` / `go-hygiene`. | `packages/audit/schema.go`: `performance_spec` (nullable, checked like a schema map: string content scanned for credentials, nested key names checked) on `model_version.created`, and the action `model_version.performance_spec_updated` (before/after `{"performance_spec": … or null}`). `redaction_test.go` covers the new action (the test that requires every registered action to be covered). New registry unit test `TestPerformanceSpec_AuditPayloadsAccepted` runs `audit.ValidateEvent` on the exact payloads the database repository writes; against the old allowlist it fails with run #33's error (checked locally). |
| 2. `concept-e2e`: the harness's own checker (`conceptcheck.py`) read whole Parquet files; pyarrow cannot convert the nanosecond `observed_at` columns to Python datetimes. The product had already passed the steps before it (`ConceptDay`: 33 labels, 31 matched, 2 unmatched; nothing for U). | Harness only: the checker reads only the columns it needs (simulated locally with a nanosecond column: the old read fails with the same error, the new one works). |

Docs: ADR-0017's "Amends" line and the audit README name the allowlist change.

## Local verification (2026-12-18)

- Go: gofmt clean; every module vets and tests pass except the three known Windows-only failures (audit-service `syscall.Kill`; notification-service and dispatch-worker startup tests).
- Docs lint 0 errors; links 97, 0 broken; structure 110 passed; harness `bash -n` OK; no carriage return, cache or stray file.
- Build: the extracted checkpoint equals the working tree (554 files; tree manifest OK); package `SHA256SUMS` OK; expected inputs 3/3 OK; the old checkpoint hash appears nowhere outside `inputs/`.
- Before building, the working tree and `verify32` were checked file by file against the r32 checkpoint (complete). The local Go install had lost 3,477 more files; they were restored from its own archive (see r32's environment note).

## Expected in run #34

- The 15 Tasks 0–26 rows and T27-05 / T27-15 that failed through the Go steps pass again; Tasks 0–26 as in run #31.
- `concept-e2e` runs its remaining checks for the first time (metric equality, the correction, the CUSUM, re-run, the reader view, the nightly run, no label value in a log): T27-13 could still turn up a problem there.
- The audit-service race test that flaked once in run #30 may flake again (unrelated to this build).
