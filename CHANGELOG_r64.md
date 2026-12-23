# r64 changelog (2026-12-23)

Harness only; package and checkpoint stay r63 (`4fe5ef69…eb76`). The owner said "Yes, fix and push".

**Why:** quick test #7 passed, but its sanitizer flagged one line: when the worker is killed on purpose, bash's "Killed" notice prints its start command, which had the login's local-only placeholder password written out.

**Fix:** `batch-upload-e2e.sh` keeps the worker's connection settings in an array, as `usage-e2e.sh` does. What the step runs and checks is unchanged.

## Expected in the next full run

As r63: 541 rows, 0 FAIL; sanitizer 0 redactions, 0 files flagged.
