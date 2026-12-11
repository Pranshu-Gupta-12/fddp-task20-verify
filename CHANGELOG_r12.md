# r12 changelog (2026-12-11)

**Harness and workflow only.** The package (`FDDP_Task20_Real_Infra_Run_Package/`)
and the checkpoint are unchanged: still r11, `5e262417…b5bf`, 452 files.

## Why

Run #11 (r11) was all green, but the `tasks-0-18` job had no sanitizer step, so
its artifact had no sanitizer report. Under R-77 (results are packaged or shared
only if their sanitizer report exists and flags nothing) it could not go into
the final combined Tasks 0–20 ZIP. Owner decision 2026-12-11: add a sanitizer to
that job and run #12.

## Changes

| File | Change |
|---|---|
| `tasks0-18/sanitize-results.py` | NEW. Copies exactly what the job uploads (RESULTS.md, results.json, steps.tsv, logs/, go/, py/, ts/) into its own folder; runs the package's unchanged `runner/sanitize.py` on it with every password the job uses (each `*_local_only` value in `tasks0-18/*.sh` and the repo's `tools/local-dev-stack`, found automatically, plus the e2e chain's per-run API key); writes `sanitize-report.txt` (last line in the Task 20 format). |
| `.github/workflows/fddp-task20-real-infra.yml` | `tasks-0-18` job: new step "Sanitize results (R-77)"; "Upload sanitized results" now uploads only that folder. The artifact layout is the same plus `sanitize-report.txt`. |
| `tasks0-18/e2e-chain.sh` | Keeps the per-run API key in `work/e2e/.api-key` (mode 600, never uploaded) for the sanitizer. |
| `tasks0-18/run-acceptance.sh` | Header comment only. |

### One known test fixture

`runner/sanitize.py` flags any line matching `password=\S`. The Go test
`TestCreate_InternalErrorDoesNotLeak` (baseline-service) passes in a fake DB
error that contains `password=hunter2`, on purpose, to check that it reaches the
server log but not the HTTP response; `go test -json` records that log line.
`sanitize-results.py` excuses exactly that line: same file
(`go/apps/baseline-service.json`), same test name, same fake value, and nothing
else credential-like left on the line. Each excused line is listed in the report
("known test fixture, not a credential: …"). Anything else still counts as
flagged.

## Local verification (2026-12-11)

- On a copy of run #11's Tasks 0–18 results: 9 placeholder passwords checked,
  0 found; the one fixture line listed; summary "0 file(s) flagged for review".
  The uploaded folder equals the run #11 artifact plus `sanitize-report.txt`;
  `work/` is not copied.
- With planted values (a dev password in a `postgres://` URL, another after
  `PGPASSWORD=`, an e2e key, an unknown `password=topsecret`, and a second
  password on the fixture line): all known values redacted, the URL password
  masked, the unknown value and the extended fixture line still flagged.
- `ruff check` / `ruff format --check` clean; `bash -n e2e-chain.sh`; workflow
  YAML parses.

## Expected in run #12

Same results as run #11 (Task 20: NS-86, AE-55 PASS, AE-79 23/0; Tasks 0–18:
218 PASS, 25 REVIEW, 0 FAIL, 0 NOT RUN), plus
`fddp-tasks0-18-results/sanitize-report.txt` ending "0 file(s) flagged for
review", with the e2e API key found.
