# r11 changelog (2026-12-10)

Built from r10 (checkpoint `deecfa2d…62b1`) by `build_r11.py`. New checkpoint
`5e262417…b5bf`, 452 files (16 changed, 0 added). Applies the owner's decisions
on review-pack sections A–G (`REVIEW_PACK.md` section O). **Documentation
only**: 16 Markdown files; all 396 other files are byte-identical to r10.

## Product changes by decision

| Item | Decision | Files |
|---|---|---|
| R-05 | ADR-0007 Accepted; its CI line says where the integration tests run | ADR-0007, architecture index |
| R-06 | ADR-0008 Accepted; Consequences/Verification updated (stats producer, notification delivery, AE-55 passed) | ADR-0008, index |
| R-07 | ADR-0009 Accepted; Task 20 externally verified; B-9 resolved; every README's "Proposed" / "pending external verification" for ADR-0004/0008/0009 and Tasks 19/20 updated | ADR-0009, index, notification-service, notification-delivery, notification-dispatch-worker, query-service, web-dashboard, rbac-policy, alert-engine, schema-contracts, stream-worker, audit READMEs |
| R-08 … R-10, B-21, B-22 | Migrations 0018–0022 **approved for deployment** (approval only; nothing deployed); new "Deployment approval" table (authoritative; SQL files unedited) | db-schema README |
| R-11 (AE-53) | alert-engine README Limitations brought up to date | alert-engine README |
| R-12 (NS-03) | OD-3 notes the approval | ADR-0009 |
| R-13 (NS-04) | notification-delivery README: Configuration and Guarantees-and-limits sections | notification-delivery README |
| R-14 (NS-68) | NS-68 superseded by the approvals; six "not approved" passages updated | notification-service README, ADR-0008, ADR-0009, index, db-schema README |
| R-15 (NS-74) | dispatch-worker README states all five isolation assumptions | notification-dispatch-worker README |
| R-35 (T09-06) | auth-middleware README: r7's 30 s negative cache and active-tenant check; scope example | auth-middleware README |

## Harness changes (`fddp-task20-verify/tasks0-18/checklists`)

- Owner decision recorded in the header of all 18 rebuilt checklists (Tasks 0–17, section F).
- Rows reworded to the current state: T00-02, T01-03, T02-01, T02-03, T02-09, T04-04,
  T13-09 (in-process stand-ins; Needs column), T16-09 (in-process `kfake`; Needs column),
  T17-01, T17-15, AUD-19 (R-23).
- Audit checklist header: AE-79 is a completion gate (R-75); "never run on real
  infrastructure" corrected.

No change to `run-acceptance.sh`, `db-checks.sh`, `e2e-chain.sh` or `checker.py`.

## Not changed

No migration deployed. The VM runbook r3 is retired (R-76) and not part of any
package. The sanitizer packaging rule (R-77) is applied when the final combined
Tasks 0–20 ZIP is built.

## Local verification

- All 396 non-Markdown files byte-identical to r10 (which passed the full local
  suite and CI run #10), so Go, Python and dashboard were not re-run.
- markdownlint-cli2 0.13.0 over the whole repo: 0 errors. Links: 69, 0 broken.
  `verify-structure.sh`: 108/108. EDD copies identical. No CRLF. No caches.
- Checklist lint: 0 errors; both checklist copies identical. Harness scripts
  parse. `checker.py` dry run of the updated checklists against run #10's
  results (every `cmd:` row re-run on the r11 tree, AE-79 results supplied):
  215 PASS, 25 REVIEW, 3 FAIL — the same as r10's dry run; the 3 need `make`
  and `protoc`, absent on this machine, and passed in CI.
- Package: ZIP identical to the source tree; SHA256SUMS and the 452-entry
  manifest verify; new checkpoint pinned, old one gone; structure check passes
  on the extracted tree.
