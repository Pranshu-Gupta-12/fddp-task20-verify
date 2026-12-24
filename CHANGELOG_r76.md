# r76 changelog (2026-12-24)

Built from r75 (checkpoint `4ed28ae2…9565`) by `build_r76.py`. New checkpoint `3728ffd1bd2a34129527b604dc6efb106fb71a6361fa79d32a64bc2bf5df9bb3`, 779 files: 18 added, 55 changed. The verification kits are unchanged.

**What:** Task 43, model repair (ADR-0035; owner, 2026-12-24: way A, "Save r75, then build … no push").

- **Database:** migration `0042` (the training setting, repairs, model files, the login `fddp_repair`). **Not approved for deployment.**
- **Worker:** `python -m batch_worker repair-worker` trains a replacement for a yes/no, a group or a number model, compares it with the current model and a quick fix on the newest 20% of the rows, and writes an ONNX file that it checks against the trained model.
- **Model registry:** eight operations: the setting (off by default, owner and admin), ask, list, read, approve, reject, download. Audited.
- **Gateway, contract, roles:** the same eight operations; new resource type `training_setting`.
- **Dashboard:** the Repair page, reached also from Accuracy and from an open alert.
- **Demo:** the repair worker runs by default (24 parts, 29 with everything on) and there are three more invented models, one of each kind.
- **CI:** `python.yml` installs the training tools for the batch worker, so that its repair tests are not skipped.

**Harness** (verification repository, `harness-model-repair.patch`, on top of r75's `harness-demo-e2e-fix.patch`): step `db-0042-model-repair`; step `demo-repair` in the demo job; checklist `Task_43_Model_repair.md` (17 rows); the grant matrix, the logins and the numbers of running parts.

## Local verification (2026-12-24)

- Model registry 65 tests against a real PostgreSQL; audit 73 passed, 1 skipped; roles 17; seeder 15; gateway routes, Envoy and assertion tests; worker 82 tests; dashboard 180 of 180, type check and build. Docs lint 0 errors, 177 links, structure check.
- `db-0042-model-repair`, `db-0024-*` and twelve other database checks on a real PostgreSQL 17 (GitHub uses the development stack's version).
- `demo_e2e.py repair` against the real registry code, database and repair worker with archive files in the archival worker's layout: late payment macro F1 0.483 → 0.916, support topic 0.632 → 0.920, house price mean error 107,521 → 17,138 (invented data with a strong change).
- The Python packages resolve for Linux and Python 3.12.
- **Not run here:** Docker, so not the demo itself, the images, the real archive writer, MinIO, Envoy and Keycloak with this change.
- Windows only: `onnxruntime` crashes when it is loaded after `pyarrow` 18, which brings an old Microsoft C++ library. The worker runs on Linux.

## Expected in the next run

Quick test `demo-e2e`: 21 steps, 0 failed. Full run: 641 rows, 0 FAIL.
