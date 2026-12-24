# r77 changelog (2026-12-24)

Built from r76 (checkpoint `3728ffd1…9bb3`) by `build_r77.py`. New checkpoint `ba2a4a0b5b85d953a69bcef558791d571df9394bd5799d04332fee20f4d09972`, 779 files: 5 changed. The verification kits are unchanged.

**Why:** quick test #16 (r76) passed all 21 steps, but the repair worker's log showed that `onnxruntime` 1.32 had its usage reports to Microsoft on, which is its default. They hold the computer's processor, memory and system, and the model's names and hashes, not rows of data. The platform must not do that (ADR-0035 R10).

- `ORT_DISABLE_TELEMETRY=1` in `batch_worker/repair.py`, before `onnxruntime` is loaded, and in the batch worker's image.
- Test `test_onnxruntime_does_not_report_its_use`; ADR-0035 and the worker's README say so.

**Harness** (verification repository): `demo-repair` fails if the worker's log shows that `onnxruntime` reports its use (the line of quick test #16); T43-09 names both checks.

## Quick test #16 (r76), measured

First start 345 seconds; 12,670 MB of disk space with the build cache; 1,688 MB of memory for the 24 parts (limit 3,584). All three kinds repaired: macro F1 0.483 → 0.916 and 0.632 → 0.920, mean error 107,521 → 17,138.

## Local verification (2026-12-24)

- Worker tests 83 of 83, ruff, docs lint. With the setting, a program that loads a repaired model opens no connection.
- **Not run here:** Docker; the demo job checks the worker's log.

## Expected in the next run

Quick test `demo-e2e`: 21 steps, 0 failed. Full run: 641 rows, 0 FAIL.
