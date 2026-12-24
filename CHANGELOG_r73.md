# r73 changelog (2026-12-24)

Built from r72 (checkpoint `635436f5…20d4`) by `build_r73.py`. New checkpoint `d05ad7ca3ccd194b17a43fcb3325b110444dde135582beaca82d930fe22ef759`, 718 files, 6 changed: `apps/ingestion-service` (`auth.go`, `main.go`, `handlers.go`, `ground_truth.go`, `r39e_person_upload_test.go`) and ADR-0033. The verification kits are unchanged.

**Why:** full run #70 had 31 FAIL of 607, all from one failing test, `TestGatewayE2E_DecisionsMatchTheServices` in the step `gateway-e2e`. Every other step passed, including `batch-upload-e2e`, `accounts-e2e`, `login-e2e` and Task 20.

**Cause:** the ingestion service recognised signed-in people only while batch upload was switched on; in `gateway-e2e` it is off. The gateway let an owner through and the service answered 401. On the real site a person would have been sent back to Sign in instead of reading that uploads are switched off.

**Fix:** people are recognised whenever `OIDC_ISSUER_URL` is set (as the README already said); with uploads off they get 503. For single predictions and labels a person now gets 401 from the service, as from the gateway (r72's service answered 403 while uploads were on; no run compared that).

**Harness** (verification repository): the quick test offers `gateway-e2e` (now the default); T39E-03 also names the comparison test; T38-10's wording mentions Task 39E.

## Local verification (2026-12-24)

- Ingestion service: gofmt and vet clean, all tests pass (72; 5 database tests skip here). New: uploads switched off, per role and operation; people recognised with an issuer and uploads off. Gateway tests pass.
- Docs lint 0 errors; links 171, 0 broken; structure 112 passed; the 55 static checklist commands pass.
- Build: the extracted checkpoint equals the working tree; tree manifest and package `SHA256SUMS` OK.
- Not run locally: `gateway-e2e` itself and every other end-to-end step.

## Expected in the next run

607 rows, 0 FAIL.
