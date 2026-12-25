# r82 changelog (2026-12-25)

Built from r81 (checkpoint `a39ac896…3e65`) by `build_r82.py`. New checkpoint `b7c3b283e63838e5f1171705a684e67a83b87cbfaed988bde47864b1f36fca7a`; tree 805 -> 821 files; changed 13, added 16, removed 0. The verification kits are unchanged.

**Why (Task 46, ADR-0038):** a company had to write its own code to send predictions (EDD FR-13). The owner approved the list of functions first ("Yes, build it", 2026-12-25).

## The library (`sdks/python-sdk`)

- `Client`: `send` (returns a receipt; the correct answer may go along), `send_outcome` (later), `send_in_background` (never waits, never raises), `upload_file` (CSV or Parquet). `AsyncClient`: the same for async code.
- Tries again for 30 seconds when the site is busy or briefly away. Problems are said in plain words.
- The key comes from `FDDP_API_KEY` only and is in no error or log line.
- Standard library only; Python 3.11 or newer. Installed from GitHub, not PyPI.

## Site

- After an API key is created, Settings also shows a Python example with the version's IDs filled in.

No service, contract, migration or permission changes. `python.yml` also tests the library on Python 3.11.

**Harness** (verification repository, `harness-python-library.patch`): step `demo-library` after `demo-settings` (installs the library as a customer does); the library's own tests in `python-projects`; checklist `Task_46_Python_library.md` (12 rows).

## Local verification (2026-12-25)

- Library: 70 tests passed, 2 skipped (they need Linux); each part's tests were watched failing first.
- Against the ingestion service's real code, with stand-ins for Kafka, the database and the file store: predictions, answers, files, every refusal, an outage, 2,000 in the background.
- Encrypted connections with a test certificate: refused when unknown, one connection for 20 predictions when trusted.
- `demo-library` practised against the same code with the gateway's speed limit: it passes, and fails without the limit.
- Page tests 240 of 240, types, production build; docs lint 0 errors; structure 114 of 114; links 189, none broken. The example looked at in light, dark and at phone width.
- **Not run here:** the demo in Docker, the real gateway, Linux, Python 3.11 and 3.12.

## Expected in the next run

Quick test `demo-e2e`: 24 steps, 0 failed. Full run: 672 rows, 0 FAIL.
