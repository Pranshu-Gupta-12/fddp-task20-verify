# Task 41 — One-command local demo

Source: `Downloads\FDDP_Next\LOCAL_DEMO_SCOPE.md` (owner, 2026-12-24: "Build light demo", L1–L8) and ADR-0034 (D1–D9). Someone with only Docker runs one command and signs in to a working platform with sample data. The `job:demo-*` steps come from the workflow's `demo` job, which runs the README's command on a machine of its own. No change to the product's behaviour, database or API.

| ID | Requirement | Check | Needs | Source |
|---|---|---|---|---|
| T41-01 | ADR-0034 records the decisions and the limits | `cmd:test -f docs/architecture/ADR-0034-one-command-local-demo.md && grep -q 'ADR-0034' docs/architecture/README.md`; `review` | — | L1–L8 |
| T41-02 | Each of the 10 services, 5 Go workers, 2 Python workers and the dashboard has a Dockerfile, and none runs as root | `cmd:n=0; for f in apps/*/Dockerfile workers/*/Dockerfile; do grep -qE '^USER 65532\|nginx-unprivileged' "$f" \|\| exit 1; n=$((n+1)); done; test $n = 18` | — | D9 |
| T41-03 | The demo is its own file; the two development compose files are unchanged, except that the storage image built here is never looked for in a registry (owner, 2026-12-24) | `cmd:printf '%s  %s\n' 855ea4c71aa7e913eca0a19d86b95f9063e88e066a714e26a81b051f5bad9644 tools/local-dev-stack/docker-compose.yml 2b03a6b7f39e35b1ba4763331f620f4b7418f1cfba829cb451a858d257396b6b tools/local-dev-stack/keycloak/docker-compose.keycloak.yml \| sha256sum -c --quiet`; `job:demo-config`; `job:dev-stack-healthy`; `job:dev-stack-minio-version` | DK | D1 |
| T41-04 | On a clean machine the one command in the README builds and starts everything and says when the demo is ready; the 26 parts (24 before Tasks 42 and 47) keep running | `cmd:grep -qxF 'docker compose -f tools/local-dev-stack/docker-compose.demo.yml up' README.md`; `job:demo-first-start`; `job:demo-running` | DK | D1, D2 |
| T41-05 | Four ports, open to this computer only | `job:demo-config`; `job:demo-running` | DK | D7 |
| T41-06 | The demo user signs in with the real Keycloak at one address and owns the sample workspace; a wrong password does not sign in | `job:demo-signin` | DK | D3, D4 |
| T41-07 | One sample model, labelled as invented, with a ready baseline that holds all of its normal data; the sample fits the model's own schemas | `job:demo-model`; `go:tools/local-dev-stack/demo/seeder:TestSample_*`; `go:tools/local-dev-stack/demo/seeder:TestStore_RowsUsed` | DK | D5 |
| T41-08 | The drift chart shows a full day at once, computed by the real stream worker: no drift before the change, clear drift after it | `job:demo-drift`; `go:tools/local-dev-stack/demo/seeder:TestQueue_*` | DK | D5 |
| T41-09 | Predictions keep arriving through the gateway and reach the chart | `job:demo-live`; `go:tools/local-dev-stack/demo/seeder:TestSite_*` | DK | D5 |
| T41-10 | One open alert, and its e-mail in the demo's mailbox | `job:demo-alert` | DK | D5, D8 |
| T41-11 | Create account works: the form, the confirmation e-mail, choosing a password after it, an empty workspace of one's own; signing in again works | `job:demo-create-account` | DK | L4 |
| T41-12 | The light demo needs at most 3.5 GB of memory; disk and first-start time are measured | `job:demo-size` | DK | plan §4 |
| T41-13 | Stopped and started again: same data, nothing written twice | `job:demo-stop`; `job:demo-second-start`; `job:demo-kept`; `job:demo-stop-again` | DK | D6 |
| T41-14 | With everything on, 31 parts (29 before Tasks 42 and 47) run and Accuracy has results; reprocess jobs, usage and the audit log answer | `job:demo-full-start`; `job:demo-full`; `job:demo-full-running`; `job:demo-stop-full` | DK | D2 |
| T41-15 | No generated key in any output; `down -v` leaves nothing behind | `job:demo-no-keys`; `job:demo-gone` | DK | D6, D7 |
| T41-16 | Scripts keep Linux line endings on Windows; structure, bindings and every existing suite still pass; the READMEs describe the demo | `cmd:grep -qxF '*.sh text eol=lf' .gitattributes && bash tools/verify-structure.sh >/dev/null && grep -q 'Task 41' README.md && grep -q 'Task 41' tools/local-dev-stack/README.md`; `job:proto-regen-identical`; `job:structure-stray-gomod`; `job:go-all-modules`; `job:go-hygiene`; `job:python-projects`; `job:web-dashboard` | PG TS KF S3 RD DK | — |
| T41-17 | The owner approves Task 41 completion | `review` | — | L1 |
