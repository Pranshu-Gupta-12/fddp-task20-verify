# r43 changelog (2026-12-20)

**Harness only.** The package stays **r42** (checkpoint `c1ef35e2…6221`, 574 files); no product, SQL or kit change. Owner: "Yes, build r43".

**Why:** run #42 (REVIEW_PACK section BB) failed only at T30-09: `notify-e2e` joined three counts in one quoted string across continued lines, so the indentation became part of the compared value (`1    1    2`, never `1 1 2`). Both notifications had been delivered, each to its own tenant's channel.

| File | Change |
|---|---|
| `tasks0-18/notify-e2e.sh` | The routing check stores each count in its own variable and compares each (and names them on failure). The privilege-error log scan matches the logged forms only (`insufficient_privilege`, `SQLSTATE 42501`): a bare `42501` can occur inside a UUID or a timestamp |

## Local verification (2026-12-20)

- `bash -n notify-e2e.sh`; the failing comparison reproduced and the fixed one checked with the same values.
- The rest of the script (receiver requests, audit pointers, log scan), which run #42 did not reach, re-read against the services' code: header names, the webhook body's `alert_id`, the audit outbox and pointer columns, the logged error forms.
- **Not run locally:** `notify-e2e` itself (no Docker, Kafka or PostgreSQL here).

## Expected in the run

429 rows, 0 FAIL: as run #42 with T30-09 PASS.
