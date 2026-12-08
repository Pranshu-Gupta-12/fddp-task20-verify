# FDDP Task 20 real-infrastructure run package — r5 changelog

**Date:** 2026-12-08
**Built from:** r4 (repository commit `77465a6`). All 26 r4 `SHA256SUMS.txt` entries were verified before building.
**Built by:** Claude Code on the owner's laptop, at the owner's request ("Yes, build r5", 2026-12-08). Script: `build_r5.py` next to this file.
**Status:** not yet executed. This laptop has no Docker, so **the MinIO source build has not been run here**. Run 5 on GitHub Actions is its first build.

## Why r5 exists

Run 3 (r4, GitHub run `47990831956`) stopped in the launcher's build step, before Run A:

```
Error response from daemon: pull access denied for minio/minio, repository does not exist or may require 'docker login'
  [STOP]  docker pull minio failed
```

That image is no longer distributed anywhere official. Checked on 2026-12-08:

| Source | Result |
|---|---|
| Docker Hub `minio/minio` | repository and tag: 404 "object not found" |
| quay.io `minio/minio` | anonymous pull refused (401); the same method returns 200 for a public control repository |
| `dl.min.io` release binary, signature and checksum for this release | **410 Gone** ("The open-source MinIO Server … projects are archived and no longer maintained … These files are no longer served") |
| github.com/minio/minio | **source still available** (repository archived): tag `RELEASE.2024-07-16T23-46-41Z` → commit `3535197f993dea840dcb96302ba4d883dc619097`, AGPL-3.0 |

The same image also blocks the Task 3 dev stack (`make dev-up`), which is why the `tasks-0-18` job could not start the stack in runs 3 and 4.

Run 4 (r4, box unticked, GitHub run `47992853410`) passed **NS-86** and **AE-55** with AE-79 NOT RUN. That result stands. r5 changes nothing that Run A or Run B use without AE-79, apart from the compose file's hash pin.

## What changed

### Checkpoint ZIP (Task 3 dev stack; product change)

| File in `feature-drift-platform/` | Change | SHA-256 old → new |
|---|---|---|
| `tools/local-dev-stack/minio/Dockerfile` | **New.** It builds MinIO from `github.com/minio/minio` at commit `3535197f…`, and checks the fetched commit. The build follows upstream `make build` (`CGO_ENABLED=0 go build -tags kqueue -trimpath`, ldflags from `buildscripts/gen-ldflags.go` with `MINIO_RELEASE=RELEASE`), so `minio --version` reports the release. Builder `golang:1.22.12-bookworm`; runtime `debian:bookworm-slim` + `curl` (for the existing healthcheck). The license is copied into the image. Header: local and test use only, no security updates | new → `1a809b6e…` |
| `tools/local-dev-stack/docker-compose.yml` | `minio`: `image: fddp-local/minio:RELEASE.2024-07-16T23-46-41Z` and `build: context: ./minio`, so `up` builds it once if it is missing. Everything else is unchanged | `3e34131f…` → `522dd01f…` |
| `tools/local-dev-stack/README.md` | The image table says how MinIO is built, and why | `4d364f2b…` → `c01efa83…` |

A distinct image name is used so that a source build is never mistaken for the official image. The ZIP entry order is kept, with `minio/` and its `Dockerfile` placed after `docker-compose.yml`. **The tree is now 417 files.**

Checks on r5:
- markdownlint 0.13.0: 0 findings.
- Relative links: 0 broken.
- `verify-structure.sh`: 104 passed, 0 failed.

### Package

| File | Change |
|---|---|
| `run-task20-verification.sh` | `COMPOSE_SHA` → `522dd01f…`. New `MINIO_DF_ENTRY` / `MINIO_DF_SHA` (`1a809b6e…`). `extract_compose` also extracts and checks the Dockerfile into `work/compose-base/minio/`. `build`: with `INCLUDE_AE79=1` it runs `docker build -t fddp-local/minio:… work/compose-base/minio` (log `work/minio-build.log`) instead of `docker pull minio/minio:…`. `CIMAGE[minio]` is the new name |
| `run-task20-verification.ps1` | The same three changes for Windows. It parses with 0 errors |
| `runner/runner-entrypoint.sh` | The AE-79 identity check expects `fddp-local/minio:…`, and the mode line says it was built from official source |
| `compose/*-isolated.override.yml` | Comment only: the base compose SHA |
| `PACKAGE_MANIFEST.md`, `RUNBOOK.md` | The r5 note, hashes and "417-file" |

The audit kit ZIP is unchanged: it names the image only in comments, and at run time it needs only a `fddp-minio` container with `minio` on `PATH`. The alert-engine kit is unchanged.

**Re-pinned:** checkpoint `4c6eb724ed9054d655b4cdb87c7ba9ba763c9d58189ce4fc951d5fc9fa63eef1` → `e5acee57a3eb811830dec3455f80c46248771567abf276d10ca069534b4cbd5a`, in `runner/expected-inputs.sha256`, both launchers, `runner/summarize.py`, `PACKAGE_MANIFEST.md` and `RUNBOOK.md` (short form). `runner/checkpoint-tree.sha256` has 2 entries updated and 1 added. `SHA256SUMS.txt` was regenerated.

## Checked on the laptop before commit

- `sha256sum -c SHA256SUMS.txt`: OK.
- Expected inputs: 3/3 OK.
- The extracted checkpoint against its tree: OK, 417 files = 417 lines.
- The compose file and Dockerfile in the ZIP match the pins in both launchers.
- `bash -n` passes for the launcher and the runner entrypoint, and the PowerShell parser finds 0 errors.
- No CRLF in the new files.
- `minio/minio` remains only in explanatory comments.

## Also in this commit (repository, outside the package)

- `tasks0-18/checker.py`:
  - Steps that need the dev stack become **NOT RUN (blocked)** when `dev-stack-healthy` fails; before, they were counted as FAIL.
  - Pytest parametrized cases now count toward their test.
  - New option `CHECKER_REUSE_CMD`, for offline re-evaluation.
  - Re-evaluating run 4 with the fixes gives PASS 125, FAIL 2 (T03-01/02, the stack can't start), NOT RUN 75 and REVIEW 25.
- `tasks0-18/run-acceptance.sh`: a new `dev-stack-minio-version` step. The running MinIO must report `RELEASE.2024-07-16T23-46-41Z`, the image must exist, and the Dockerfile must pin the commit.
- `tasks0-18/checklists`: new row T03-07 for that step, and the corrected T02-09 wording (`infra/ci-cd/README.md` is still an empty scaffold).
- The workflow is unchanged: `include_ae79` still defaults to true.

**Re-run policy:** run 5 is a new attempt with new code, not a re-run.
