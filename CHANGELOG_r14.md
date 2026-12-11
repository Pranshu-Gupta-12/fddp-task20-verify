# r14 changelog (2026-12-11)

Built from r13 by `build_r14.py`. **Verification kit only**: the product and
the checkpoint are unchanged (r13, `79bf2821…857a`, 468 files). 4 package
files differ from r13: 2 kit files, `PACKAGE_MANIFEST.md` (r14 note) and
`SHA256SUMS.txt`.

## Why

Run #13 (r13, `a4cd4f8`): Task 20 all PASS (NS-86, AE-55, AE-79 23/0); Task 21
Tier R SP-36, SP-37 and the isolation checks PASS; **SP-35 FAIL via 35.4 only**
(so the SP-38 gate FAIL); every Task 21 Tier L row PASS (REVIEW_PACK.md section R).

35.4 reused the Task 20 kit reader `nskit consume-dispatch`. Its "ids only"
rule accepted only `NOTIFICATION_CHANNEL_TYPE_EMAIL` and `_WEBHOOK` (Task 20 had
only those), so tenant D's correct SLACK and PAGERDUTY records (SP-13) were
reported `ids_only=false`, although their decode, record key, event id and
every id field passed.

## Changes

| File | Change |
|---|---|
| `kit/…/tools/main.go` | `consumeDispatch`: the ids-only rule also accepts `NOTIFICATION_CHANNEL_TYPE_SLACK` and `_PAGERDUTY`; `type=` prints `slack` / `pagerduty` (was `other`). UNSPECIFIED and unknown types still fail |
| `kit/…/verify-notification-real-infra.sh` | 35.4 also requires each record's `type=` to equal its dispatch's `channel_type` (read from the database) |
| `PACKAGE_MANIFEST.md`, `SHA256SUMS.txt` | r14 note; regenerated |

NS-81.6 reads only email and webhook records, so its checks are unchanged.

## Local verification (2026-12-11)

- `nskit` builds; gofmt and `go vet` clean; `bash -n` on the kit.
- The fixed reader against the kit's in-memory broker (`nskit kfake`, self-test
  only): 4 records built with the shipped `DispatchRecordKey` / `DispatchEventID`
  → SLACK, PAGERDUTY, EMAIL `ids_only=true` with `type=slack|pagerduty|email`;
  UNSPECIFIED `ids_only=false type=other`.
- r14 `SHA256SUMS` OK; diff to r13 = exactly the 4 files above; checkpoint hash
  asserted unchanged.

## Expected in run #14

As run #13, with SP-35 PASS and the SP-38 gate PASS: Task 21 rows all PASS
except SP-28 and T21-01…03 (REVIEW); 285 rows, 0 FAIL, 0 NOT RUN.
