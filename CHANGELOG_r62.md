# r62 changelog (2026-12-23)

Workflow only. The package and its checkpoint stay r61 (`aef47bc7…fe7f`); no test, checklist or product file changes.

**Why:** the owner asked for a faster full run ("Yes, make it faster").

| File | Change |
|---|---|
| `.github/workflows/fddp-task20-real-infra.yml` | `tasks-0-18` no longer waits for `verify` to finish before it starts; both jobs run at the same time on their own machines. Before the evaluation it waits for `verify` and then reads its results, as before. New permission `actions: read`, to see that job's status |
| `tasks0-18/wait-for-job.sh` | new: waits until the named job has completed, passed or failed; after 60 minutes it fails the job, and rows that need the missing results are NOT RUN, never PASS |

Expected: about 31 minutes instead of 42 (run #61: `verify` 11.2 min, then `tasks-0-18` 31.1 min). Same rows and same checks.

Checked locally: the wait script against a stand-in for `gh` (passed, failed after waiting, never finishing, API down) and the workflow's YAML. Not run on GitHub yet.
