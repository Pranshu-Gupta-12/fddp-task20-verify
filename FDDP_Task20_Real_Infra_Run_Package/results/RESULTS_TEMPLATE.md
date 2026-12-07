# Task 20 real-infrastructure run — report to the owner

Fill this in from `results/runs/<timestamp>/SUMMARY.md` and send it together
with that whole folder. Copy statuses exactly; do not interpret them. A
NOT RUN is never a PASS.

## Run

| Field | Value |
|---|---|
| Run folder (`results/runs/<timestamp>`) | |
| Launcher and step (`run-task20-verification.sh all` / `.ps1 -Step All`) | |
| Host OS, Docker Engine, Docker Compose (from `run-b/versions.txt`) | |
| Mailpit image digest (from `run-b/versions.txt`) | |
| `sha256sum -c SHA256SUMS.txt` result before the run | |
| Launcher exit code (0 / 1 / 2 / 3) | |
| Run A steps all OK (`run-a/container-out/steps.tsv`)? | |
| Run B steps all OK (`run-b/container-out/steps.tsv`)? | |
| Mode lines say REAL INFRASTRUCTURE (Run A and Run B)? | |

## Results (copy from SUMMARY.md)

| Criterion | Status | Notes (only if not PASS) |
|---|---|---|
| NS-86 | | |
| NS-81 | | |
| NS-82 | | |
| NS-83 | | |
| NS-84 | | |
| NS-85 | | |
| AE-55 (Run A, or the supplied earlier run) | | |
| AE-65 / AE-66 / AE-67 / AE-68 | | |
| AE-79 (optional; not part of NS-86) | | |
| S-1 to S-6 (supplementary) | | |

## Sanitization

| Check | Value |
|---|---|
| `run-b/container-out/sanitize-report.txt` last line | |
| `run-a/container-out/sanitize-report.txt` last line | |
| Files flagged for review (if any) and what you found | |

## Anything unusual

(Interruptions, retries, warnings shown by the launcher, environment notes.)
