# Task 46 — Python library

Source: `Downloads\FDDP_Next\PYTHON_LIBRARY_SCOPE.md` (owner, 2026-12-25: "Yes, build it", L1–L11) and ADR-0038 (P1–P8). With a few lines beside its model, a company sends predictions, their correct answers and files. The whole way is proven in the workflow's `demo` job (`job:demo-library`), where an installed copy sends through the real gateway.

| ID | Requirement | Check | Needs | Source |
|---|---|---|---|---|
| T46-01 | ADR-0038 records the decisions and the limits | `cmd:test -f docs/architecture/ADR-0038-python-library.md && grep -q 'ADR-0038' docs/architecture/README.md`; `review` | — | P1–P8 |
| T46-02 | A prediction is sent and its receipt returned; the correct answer goes along or later; every problem with the data and every refusal is said in plain words | `py:sdks/python-sdk:tests/test_send.py::*` | — | L2, L3, L7; P1, P7 |
| T46-03 | The key is read from the environment only, sent encrypted or to the same computer only, never to the file store, and is in no error, log line or `repr` | `py:sdks/python-sdk:tests/test_send.py::*`; `py:sdks/python-sdk:tests/test_background.py::*`; `py:sdks/python-sdk:tests/test_upload.py::*` | — | L1; P3 |
| T46-04 | A busy or briefly unavailable site is asked again, after the time it asks for or a growing one, and given up after the chosen time; a closed connection is noticed before it is used | `py:sdks/python-sdk:tests/test_retry.py::*` | — | L6; P4 |
| T46-05 | In the background the caller never waits and never gets an exception; what waits is bounded, sent before the program ends, also after a fork, and given up when the site stays away | `py:sdks/python-sdk:tests/test_background.py::*` | — | L4; P5 |
| T46-06 | Async code sends, answers and uploads without stopping other work | `py:sdks/python-sdk:tests/test_async.py::*`; `py:sdks/python-sdk:tests/test_upload.py::*` | — | L8; P6 |
| T46-07 | A CSV or Parquet file is stored, registered and awaited; accepted and rejected rows are counted and the problems named | `py:sdks/python-sdk:tests/test_upload.py::*` | — | L5; P1 |
| T46-08 | No dependency, no other operation than an API key may call, and no service, contract or migration changed | `cmd:grep -qx 'dependencies = \[\]' sdks/python-sdk/pyproject.toml`; `job:demo-library`; `review` | DK | L10; P1, P2 |
| T46-09 | The Settings page shows the Python example of the selected version, without the key | `ts:apps/web-dashboard:src/lib/keys.test.ts::*`; `ts:apps/web-dashboard:src/components/Settings.test.tsx::*` | — | L9; P3 |
| T46-10 | Installed as a customer does, the library sends through the real gateway with a key made on the Settings page, waits at its speed limit without holding up the program, and uploads a file; the key is in no output | `job:demo-library`; `job:demo-no-keys` | DK | P3–P5, P8 |
| T46-11 | Every existing suite still passes; the READMEs describe Task 46 | `job:python-projects`; `job:web-dashboard`; `cmd:for f in README.md apps/web-dashboard/README.md sdks/python-sdk/README.md tools/local-dev-stack/README.md infra/ci-cd/README.md; do grep -q 'Task 46' "$f" \|\| exit 1; done` | TS | — |
| T46-12 | The owner approves Task 46 completion | `review` | — | — |
