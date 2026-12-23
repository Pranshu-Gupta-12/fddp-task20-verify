# r71 changelog (2026-12-24)

Built from r70 (checkpoint `19574b61…1d57`) by `build_r71.py`. New checkpoint `e8e6924a4dab3a8b525287d527c2e8ad933649162f64500b15d148c1d277ecd1`, 705 files, 1 changed: `apps/web-dashboard/src/api/client.ts`. No harness change. The verification kits are unchanged.

**Why:** full run #68 had 20 FAIL, all from one failing dashboard test ("prepares, follows the job and downloads the file under a clear name"): the step `web-dashboard` failed, and 20 rows need it or that test file.

**Cause:** the dashboard recognised the downloaded file with `instanceof Blob`. Under Node 22 (CI) the test environment's page and its fetch have different `Blob` classes, so the check was false; under Node 24 (the local machine) they are the same, so the test passed there. A browser has one `Blob` class; the download worked in one on r70.

**Fix:** the file is recognised by its tag (`[object Blob]`), which is the same in both.

## Local verification (2026-12-24)

- Reproduced with Node 22.21.1: the same single test failed before the fix.
- After the fix: typecheck clean, 117 of 117 dashboard tests pass and the build is OK with Node 22.21.1; the component, client and guard tests (61) also pass with Node 24.
- Build: the extracted checkpoint equals the working tree; tree manifest and package `SHA256SUMS` OK.

## Expected in the next run

594 rows, 0 FAIL.
