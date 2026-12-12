# r21 changelog (2026-12-13)

Built from r20 (checkpoint `63645e3c…cd78`) by `build_r21.py`. New checkpoint
`8fe2a4bdfee95e95748a0368d2f32fff87a0839709a702f79cd71dbd21dc7bf9`,
**493 files** (4 changed, 0 added, 0 removed). Audit kit re-pinned:
`db3d5f2d…d97b` → `786cf386276ddb65763d8fc25ca5cea85185880de52e342b01277ecc37a2d5e5`.

**Why:** run #20 (r20) failed (REVIEW_PACK section AA) for two reasons.

1. Envoy refused to load `envoy.yaml`. The one regex for the 19 contract-only paths compiles to an RE2 program of size 228, and Envoy's default limit is 100. Envoy did not start, so `gateway-e2e` and `e2e-baseline-chain` stopped at `envoy --mode validate`.
2. The audit kit's S5 step counted the sink's rows 5 s after the relay marked the event published. The sink had not stored it yet (AE-79: 21 PASS, 2 FAIL). S6's count then rose by one.

The owner's decision on 2026-12-13 was "Fix both as r21".

## Product

| Area | Change |
|---|---|
| `apps/api-gateway/envoy/envoy.yaml` | The 501 route for the contract-only operations is split into **five** direct-response routes. Each carries the same JSON body and the same `content-type` and `cache-control` headers. Together they match the same 19 paths as before. By Go's count the five new regexes measure 44–64; the existing route regexes, which Envoy loaded in run #19, measure 38–62. |
| `apps/api-gateway/envoy_config_test.go` | **New `TestEnvoyConfig_RegexSize`:** every route regex must measure at most 80 instructions, using Go's `regexp/syntax`.<br>Go's count runs slightly above RE2's: the r20 regex is 237 in Go and 228 in Envoy. Envoy's limit is 100.<br>The test first confirms that the r20 regex measures above the limit, so it would have caught run #20's failure.<br>`TestEnvoyRoutes_MatchTheRouteTable` gains five more unknown paths that must get the direct 404: `/v1/users`, `/v1/reprocess-jobs`, `/v1/export`, `/v1/internal/tenants/x` and `/v1/models/a/versions/b/reprocess/x`. |
| ADR-0013, `apps/api-gateway/README.md` | Wording: the 501 comes from several direct-response routes, each regex under Envoy's size limit and checked by a unit test. |

Callers see the same answers as in r20.

## Package: audit kit (Task 19 kit, optional AE-79)

| File | Change |
|---|---|
| `inputs/audit-real-infra-verification-kit.zip` → `verify-audit-real-infra.sh` | **S5:** wait until the relay has marked the event published **and** the sink has stored it (`pointers ≥ 1`, up to `WAIT`), then 5 s more, then require exactly 1 row. Before, it waited only for the relay. The assertion itself, "stored exactly once", is unchanged. No other entry or ZIP attribute changed. |

**Re-pinned:**
- the audit kit, in `runner/expected-inputs.sha256`, both launchers, `PACKAGE_MANIFEST.md` and `RUNBOOK.md` (short form);
- the checkpoint, in the same files plus `runner/summarize.py`.

Also updated:
- `runner/checkpoint-tree.sha256` and `SHA256SUMS.txt`;
- `PACKAGE_MANIFEST.md`:
  - an r21 note;
  - the kit row now says "with the r6 (S7) and r21 (S5) waiting fixes" (it had said "unchanged" since r6).

This follows the r6 precedent, which fixed S7 the same way.

## Harness

- **`checklists/Task_23_API_gateway.md` T23-03:** adds "every route regex stays under Envoy's RE2 program-size limit" and `go:apps/api-gateway:TestEnvoyConfig_RegexSize`.
- A copy is in `FDDP_Task20_Results\checklists\`.

## Local verification (2026-12-13)

- **`apps/api-gateway`:**
  - `gofmt` clean; `go vet` and `go test` pass.
  - The new size test passes. It measures the r20 regex at 237, above its limit of 80.
- **Docs and checks:**
  - markdownlint 0 errors (the two changed docs);
  - relative links 82 checked, 0 broken;
  - structure 109 passed, 0 failed;
  - checklist lint 0 errors.
- **Audit kit:** `bash -n` OK; no CRLF. The script extracted from the ZIP equals the reviewed patch. The other 7 entries and every entry's attributes are unchanged.
- **Build:**
  - package `SHA256SUMS` OK;
  - expected inputs 3/3 OK;
  - the extracted checkpoint equals the working tree, and the tree manifest verifies;
  - the old checkpoint and kit hashes appear in no file outside `inputs/`.

**Not verifiable locally (no Docker):** that Envoy loads the five routes, its direct 501, the auth-service-down check, and the audit kit on real Kafka and MinIO.

## Expected in the next run

- **Task 20:** NS-86, AE-55 PASS. AE-79 23 PASS (S5 and S6 PASS).
- **Tasks 0–22:** as in run #18.
- **Task 23 rows:** PASS, except T23-01, T23-10 and T23-15 (PASS + REVIEW) and T23-16 (REVIEW).
