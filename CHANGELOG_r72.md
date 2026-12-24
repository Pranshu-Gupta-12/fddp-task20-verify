# r72 changelog (2026-12-24)

Built from r71 (checkpoint `e8e6924a…ecd1`) by `build_r72.py`. New checkpoint `635436f51ea1c7ce40265b4ba7332de04bad798fe8a47e928fb5ddc5076b20d4`, **718 files** (was 705): 47 changed, 13 added. No migration. The verification kits are unchanged.

**Why:** Task 39E, the Models page. The owner asked for a page to add a model and upload files, and for separate sign-in and create-account options, and on 2026-12-24 said to complete it, after being told that signed-in owners, admins and ML engineers will be able to upload (N1, N2; `FDDP_Next\MODELS_PAGE_SCOPE.md`, ADR-0033).

| Area | Change |
|---|---|
| Model registry | new `GET /v1/models/{id}/versions` |
| Ingestion service | signed-in owners, admins and ML engineers may use the three batch-upload operations; single predictions and labels stay with API keys; a finished job names where its rows are archived (`archive_prefix`) |
| Gateway | 45 built operations; `/auth/register` opens the provider's sign-up form; the page may also connect to `UPLOAD_STORAGE_ORIGIN` |
| Dashboard | Models tab (add a model and a version, upload normal data, then new data); models picked by name on every view; Sign in and Create account; twenty generated operations |
| Contract and docs | contract, regenerated client, ADR-0033 (Proposed), READMEs |

**Harness** (verification repository): `batch-upload-e2e.sh` also starts the model registry, the baseline service and the statistics worker, turns on person uploads, runs `TestModelsPageE2E_NormalDataFromAPerson` and requires it to pass; `login-e2e.sh` checks the page policy with an upload store; `gw_start_envoy` takes extra `docker run` arguments; accounts are created through `/auth/register`; the quick test's default is `batch-upload-e2e`; checklist `Task_39E_Models_page.md` (13 rows).

## Local verification (2026-12-24)

- Go: gofmt and vet clean, unit tests pass in the gateway, the model registry and the ingestion service. Database and end-to-end tests skip here.
- Dashboard with Node 22.21.1: typecheck clean, 147 of 147 tests pass, production build OK.
- Browser: the built page against a local mock with made-up data and a strict page policy: added a model and a version, sent a file to a second address, normal data became ready, new data was held back; phone width and the signed-out page looked right; no console messages. The upload of new data was tested in the unit tests only.
- Docs lint 0 errors; links 171, 0 broken; structure 112 passed; the 55 static checklist commands pass on r72 (T39E-01 and T39E-12 fail on r71, as expected).
- Build: the extracted checkpoint equals the working tree (718 files; tree manifest OK); package `SHA256SUMS` OK.
- Not run locally: the OpenAPI validator, database tests, every end-to-end step, Task 20.

## Expected in the next run

607 rows (594 plus 13 for Task 39E): T39E-02…T39E-12 PASS, T39E-01 PASS + REVIEW, T39E-13 REVIEW; 0 FAIL. Most likely to need a fix: `batch-upload-e2e` (three more processes and a new test, first execution; it also shows whether the store accepts a browser's cross-origin upload) and `accounts-e2e` (first sign-up through `prompt=create`).
