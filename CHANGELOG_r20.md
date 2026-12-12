# r20 changelog (2026-12-12)

Built from r19 (checkpoint `6b7c8ad3…0ec7`) by `build_r20.py`. New checkpoint
`63645e3c6b4fd741cc05044f999fb727cb6200145fcdd210d55bdc63aae4cd78`,
**493 files** (9 changed, 0 added, 0 removed).

**Why:** run #19 (r19, Task 23) failed with 17 FAIL rows from four causes (REVIEW_PACK section Z). One cause was a design gap in how the 501 reaches clients; the other three were test or harness mistakes. The rest of the gateway worked in run #19: Envoy validated and started, and 221/221 gateway decisions matched the services.

## Product

| Area | Change |
|---|---|
| `apps/api-gateway/check.go` | **Contract-only operations:** after authentication the auth service now **allows** them (200, no rate-limit token), and Envoy answers 501. The reason: Envoy treats any 5xx from `ext_authz` as "auth service failed" (503), so the auth service never answers 5xx. All other outcomes are unchanged. |
| `apps/api-gateway/envoy/envoy.yaml` | A direct-response route answers the 20 contract-only operations (19 paths) with **501** and the contract's JSON `Error` body (`content-type: application/json`, `cache-control: no-store`). The final direct 404 also sets `content-type: application/json`. |
| `apps/api-gateway/routes.go`, `README.md`, ADR-0013 | Wording: how the 501 is produced, and why (the run #19 finding is recorded in ADR-0013 under G4). |
| Tests | **`check_test.go`:** contract-only requests are allowed without a rate-limit token; a wrong method on a contract-only path gives 405.<br>**`envoy_config_test.go`:** contract-only paths go to the direct 501, unknown paths to the direct 404, and direct responses carry JSON.<br>**`gateway_e2e_test.go`:** the path is corrected to `/v1/notification-channels/../models`, and a case checks that `../../models` gives 404.<br>**`ratelimit_test.go`:** clears the settings the harness exports, and never prints the config, which holds passwords. |

Callers see the same answers as owner decision G4: 401 without a credential, 501 with one.

## Harness

- **`db-checks.sh` `db-0025-gateway-role`:** the sequence-privilege query is guarded with `CASE`, so it is never evaluated on a non-sequence.
- **`checklists/Task_23_API_gateway.md`:** wording for T23-02, T23-03 and T23-04 (the 501 comes from Envoy). A copy is in `FDDP_Task20_Results\checklists\`. Lint: 0 errors.

## Package

The checkpoint hash is re-pinned; the tree manifest and `SHA256SUMS` are updated; `PACKAGE_MANIFEST.md` has an r20 note. There is no kit change.

## Local verification (2026-12-12)

- **`apps/api-gateway`:** `gofmt`, `go vet` and `go test` pass with 14 top-level tests. They pass in the working tree and in the extracted checkpoint, including with `POSTGRES_USER=fddp_app` set as in the harness.
- **Docs and checks:**
  - docs lint 0 errors;
  - relative links 82 checked, 0 broken;
  - structure 109 passed, 0 failed;
  - checklist lint 0 errors;
  - `bash -n` on the harness scripts.
- **Build:**
  - the extracted checkpoint equals the working tree;
  - package `SHA256SUMS` OK;
  - the old checkpoint hash appears in no file outside `inputs/`.

**Not verifiable locally (no Docker):** Envoy's direct responses, the remaining parts of `db-0025-gateway-role`, and the auth-service-down check.

## Expected in the next run

- **Task 20:** unchanged.
- **Tasks 0–22:** as in run #18.
- **Task 23 rows:** PASS, except T23-01, T23-10 and T23-15 (PASS + REVIEW) and T23-16 (REVIEW).
