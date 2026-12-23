# r66 changelog (2026-12-23)

Built from r65 (checkpoint `4fb124e4…43e2`) by `build_r66.py`. New checkpoint `036afcfde26a0050334c88c9aff37c7553cd4e4dc2df1cda74fbaf3e6a281fd3`, **676 files** (was 675): 1 changed, 1 added. No migration. The verification kits and the harness are unchanged.

**Why:** full run #64 (r65) had 3 FAIL rows (T36-09, T37-11, T38-12), all from one step, `auditlog-e2e`: the export completed with 0 rows although the list had just shown the entries. Cause (a Task 36 bug, not Task 39A): without `to`, the export's end was the current time cut to the whole second, so entries recorded in the second of the request were left out. The step passed or failed by timing.

| Area | Change |
|---|---|
| Audit service `api.go` | the default end of an export is the moment of the request, not cut to the second (as the contract says: "`to` to now") |
| Test `r36_export_end_test.go` | `TestR36_ExportEndsNow`: fails on r65, passes on r66; covered by T36-06 |

## Local verification (2026-12-23)

- The new test fails before the fix and passes after it; the audit service's other unit tests pass (its Linux-only `integration_test.go` left out here); vet for Linux and gofmt clean.
- Build: the extracted checkpoint equals the working tree; tree manifest and `SHA256SUMS` OK.
- Not run locally: `auditlog-e2e` and every step that needs the real stack.

## Expected in the next run

554 rows, 0 FAIL.
