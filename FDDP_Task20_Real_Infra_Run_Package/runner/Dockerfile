# runner/Dockerfile — the Task 20 verification runner image (fddp-task20-runner:1).
#
# Build from the PACKAGE ROOT (the folder that contains inputs/, kit/ and runner/):
#   docker build -f runner/Dockerfile -t fddp-task20-runner:1 .
# "run-task20-verification.sh build" / ".\run-task20-verification.ps1 -Step Build"
# do exactly this.
#
# The image holds the toolchain (bash, GNU coreutils, psql, curl, Go 1.24.7,
# Python 3.12 with packages/drift-engine for Run A's stream-worker bridge)
# plus the UNCHANGED, hash-verified inputs: the Task 20 checkpoint, the
# Task 19 alert-engine kit and the Task 19 audit kit, and this package's
# runner/ and kit/ files (verified against SHA256SUMS.txt). Every Go module
# is downloaded and checksum-verified here (warm-build.sh); runs are offline
# for Go (GOPROXY=off). The image has no Docker client and no access to the
# Docker engine.

FROM golang:1.24.7-bookworm AS go

FROM python:3.12.11-slim-bookworm

# postgresql-client 15 (bookworm) supports \getenv; it talks to the
# PostgreSQL 16 / TimescaleDB servers of the disposable stacks.
RUN apt-get update \
 && apt-get install -y --no-install-recommends postgresql-client ca-certificates curl unzip \
 && rm -rf /var/lib/apt/lists/*

COPY --from=go /usr/local/go /usr/local/go
ENV PATH=/usr/local/go/bin:$PATH \
    GOTOOLCHAIN=local \
    GOFLAGS=-mod=mod \
    GOPATH=/opt/fddp/go \
    GOMODCACHE=/opt/fddp/go/pkg/mod \
    GOCACHE=/opt/fddp/gocache \
    PIP_DISABLE_PIP_VERSION_CHECK=1

RUN useradd --uid 10001 --create-home --shell /bin/bash ns20 \
 && mkdir -p /opt/fddp/inputs /opt/fddp/repo /opt/fddp/kits \
             /ns20/out /ns20/in /ns20/signals /ns20/priv /ns20/build /ns20/mailpit-tls

COPY SHA256SUMS.txt /opt/fddp/SHA256SUMS.txt
COPY runner/ /opt/fddp/runner/
COPY kit/ /opt/fddp/kit/
COPY inputs/ /opt/fddp/inputs/

# Verify the package files and the inputs, refuse Windows line endings,
# extract the inputs, verify the extracted checkpoint tree.
RUN set -eu \
 && cd /opt/fddp \
 && grep -E '  (runner|kit)/' SHA256SUMS.txt | sha256sum -c --quiet \
 && (cd inputs && sha256sum -c /opt/fddp/runner/expected-inputs.sha256) \
 && if grep -rl "$(printf '\r')" runner kit; then echo "package files have CRLF line endings: re-extract the package ZIP without converting it" >&2; exit 1; fi \
 && unzip -q inputs/feature-drift-platform-task20-a2-applied-pending-verification.zip -d repo \
 && unzip -q inputs/alert-engine-real-infra-verification-kit.zip -d kits \
 && unzip -q inputs/audit-real-infra-verification-kit.zip -d kits \
 && cp -r kit/notification-real-infra-verification-kit kits/ \
 && (cd repo && sha256sum -c --quiet /opt/fddp/runner/checkpoint-tree.sha256) \
 && [ "$(cd repo && find . -type f | wc -l)" = "$(wc -l < runner/checkpoint-tree.sha256)" ] \
 && chmod 0755 runner/*.sh kits/*/*.sh \
 && chown -R ns20:ns20 /opt/fddp /ns20

USER ns20
WORKDIR /home/ns20

# packages/drift-engine (numpy, scipy) for Run A's stream-worker bridge.
# Installed from a temporary copy so the checkpoint tree stays byte-identical.
RUN python -m venv /opt/fddp/venv \
 && cp -r /opt/fddp/repo/feature-drift-platform/packages/drift-engine /tmp/drift-engine-src \
 && /opt/fddp/venv/bin/pip install --no-cache-dir /tmp/drift-engine-src \
 && rm -rf /tmp/drift-engine-src \
 && /opt/fddp/venv/bin/python -c "import drift_engine, sys; print('drift_engine OK on', sys.version.split()[0])"

# Download and compile every Go module the kits build at run time.
RUN bash /opt/fddp/runner/warm-build.sh

ENTRYPOINT ["/opt/fddp/runner/runner-entrypoint.sh"]
CMD ["run-b"]
