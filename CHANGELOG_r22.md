# r22 changelog (2026-12-13)

Built from r21 (checkpoint `8fe2a4bd…7bf9`) by `build_r22.py`. New checkpoint
`00cffb86bd95d21431f04a005bc576ca309706f9b53708d1394bc86bec74deee`,
**493 files** (5 changed, 0 added, 0 removed). The audit kit is unchanged
(`786cf386…d5e5`).

**Why:** run #21 (r21) failed with 3 FAIL rows (REVIEW_PACK section AB). Both r21 fixes worked. The one failing check posted a 1.5 MiB body to `/v1/predictions`. It got no response headers within the client's 20 s, where run #19 got the gateway's 413. That failure stopped `gateway-e2e` before its auth-service-down check.

Envoy ran `ext_authz` before the buffer filter, so the body arrived while the auth call was pending. Envoy's log was not uploaded, so the run holds no Envoy-side record of the request.

The owner's decision on 2026-12-13 was "Yes, build r22".

## Product

| Area | Change |
|---|---|
| `apps/api-gateway/envoy/envoy.yaml` | **The buffer filter (`max_request_bytes` 1 MiB, 413) now runs before `ext_authz`.** The order is buffer → ext_authz → router. A body above 1 MiB is refused before the auth service is called, with or without a credential. Requests without a body pass the buffer filter at once. |
| `apps/api-gateway/envoy_config_test.go` | `TestEnvoyConfig_Safety` checks the filter order buffer < ext_authz < router. Before, it checked only ext_authz < router. |
| `apps/api-gateway/gateway_e2e_test.go` | `TestGatewayE2E_PathAndHeaderSafety` also sends the 1.5 MiB body **without a credential** and expects 413 from the gateway. The existing case with an ingest key stays. |
| ADR-0013 | G4: every request is authenticated first, except a body above 1 MiB, which gets 413 before authentication. The order of checks notes the 413 before the auth service. The Envoy section records the filter order and the run #21 finding. |
| `apps/api-gateway/README.md` | The 413 comes before the auth call. |

**What callers see:**
- A body above 1 MiB without a credential now gets 413, where it would have got 401.
- Nothing else changes.

Envoy reads at most 1 MiB of a body before refusing it. While the auth call was pending, it already held up to about 1 MiB per request (its default connection buffer).

## Harness

- **`gateway-e2e.sh` and `e2e-chain.sh`:** on exit, Envoy's log is copied to the results.
  - It holds Envoy's warnings and the access log (method, path, status, response flags, duration; no credential header).
  - The files are `logs/gateway-e2e-envoy.log` and `logs/e2e-baseline-chain-envoy.log`.
  - The workflow uploads `logs/` only after the sanitizer (R-77), as for every other log.
- **`run-acceptance.sh`:** passes the two log paths.
- **`checklists/Task_23_API_gateway.md` T23-08:** "bodies over 1 MiB are refused with 413 before authentication (with or without a credential)". A copy is in `FDDP_Task20_Results\checklists\`.

## Package

The checkpoint hash is re-pinned; the tree manifest and `SHA256SUMS` are updated; `PACKAGE_MANIFEST.md` has an r22 note. There is no kit change.

## Local verification (2026-12-13)

- **`apps/api-gateway`:** `gofmt` clean; `go vet` and `go test` pass. That is 15 local tests, plus the 6 end-to-end tests, which skip outside the harness.
- **Docs and checks:**
  - markdownlint 0 errors (the two changed docs);
  - relative links 82 checked, 0 broken;
  - structure 109 passed, 0 failed;
  - checklist lint 0 errors;
  - `bash -n` on the harness scripts.
- **Build:**
  - package `SHA256SUMS` OK;
  - expected inputs 3/3 OK;
  - the extracted checkpoint equals the working tree, and the tree manifest verifies;
  - the old checkpoint hash appears in no file outside `inputs/`.

**Not verifiable locally (no Docker):** Envoy with the new filter order, both 413 cases, the auth-service-down check, and the new Envoy log files.

## Expected in the next run

- **Task 20:** NS-86, AE-55 PASS; AE-79 23 PASS.
- **Tasks 0–22:** as in run #18.
- **Task 23 rows:** PASS, except T23-01, T23-10 and T23-15 (PASS + REVIEW) and T23-16 (REVIEW).
- **Results:** two new Envoy log files under `logs/`, with 0 flagged by the sanitizer.
