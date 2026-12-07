#!/usr/bin/env bash
#
# warm-build.sh — runs once while the runner IMAGE is built (docker build).
#
# It compiles everything the kits compile at run time, exactly as they do
# it, so that every Go module is downloaded (and checked against go.sum and
# the Go checksum database) during the image build, and the runs need no
# module download (GOPROXY=off at run time):
#   Run A  workers/stream-worker, workers/alert-engine and "aekit" (the
#          UNCHANGED Task 19 alert-engine kit); apps/model-registry-service,
#          apps/audit-service and "auditverify" (the UNCHANGED audit kit, for
#          the optional AE-79)
#   Run B  apps/notification-service, workers/notification-dispatch-worker,
#          workers/alert-engine (-mod=readonly), aekit and "nskit"
# The binaries are thrown away; only the module and build caches remain.
# Afterwards it proves that the checkpoint tree was not modified.
set -euo pipefail
FDDP=/opt/fddp
REPO=$FDDP/repo/feature-drift-platform
AKIT=$FDDP/kits/alert-engine-real-infra-verification-kit
UKIT=$FDDP/kits/audit-real-infra-verification-kit
NKIT=$FDDP/kits/notification-real-infra-verification-kit
T=$(mktemp -d)

echo "warm-build: go $(go version | awk '{print $3}'), GOFLAGS=$GOFLAGS"
# Run A (as verify-alert-engine-real-infra.sh builds them)
(cd "$REPO/workers/stream-worker" && go build -o "$T/stream-worker" .)
(cd "$REPO/workers/alert-engine" && go build -o "$T/alert-engine" .)
cp -r "$AKIT/tools" "$T/kit"
(cd "$T/kit" && sed "s#@REPO@#$REPO#g" go.mod.in > go.mod \
  && cat "$REPO"/workers/*/go.sum "$REPO"/apps/audit-service/go.sum "$REPO"/packages/audit/go.sum | sort -u > go.sum \
  && go build -o "$T/aekit" .)
(cd "$REPO/apps/model-registry-service" && go build -o "$T/registry" .)
(cd "$REPO/apps/audit-service" && go build -o "$T/auditsvc" .)
mkdir -p "$T/tools" && cp "$UKIT/tools/main.go" "$UKIT/tools/go.sum" "$T/tools/"
sed "s#REPO#$REPO#g" "$UKIT/tools/go.mod.tmpl" > "$T/tools/go.mod"
(cd "$T/tools" && go build -o "$T/auditverify" .)
# Run B (as verify-notification-real-infra.sh builds them)
(cd "$REPO/apps/notification-service" && go build -mod=readonly -o "$T/notification-service" .)
(cd "$REPO/workers/notification-dispatch-worker" && go build -mod=readonly -o "$T/dispatch-worker" .)
(cd "$REPO/workers/alert-engine" && go build -mod=readonly -o "$T/alert-engine-ro" .)
cp -r "$NKIT/tools" "$T/nskit-src"
(cd "$T/nskit-src" && sed "s#@REPO@#$REPO#g" go.mod.in > go.mod \
  && cat "$REPO"/workers/*/go.sum "$REPO"/packages/*/go.sum | sort -u > go.sum \
  && go build -mod=readonly -o "$T/nskit" .)
ls -l "$T"/stream-worker "$T"/alert-engine "$T"/aekit "$T"/registry "$T"/auditsvc "$T"/auditverify \
      "$T"/notification-service "$T"/dispatch-worker "$T"/alert-engine-ro "$T"/nskit
rm -rf "$T"

# The builds must not have touched the checkpoint (for example go.mod/go.sum).
cd "$FDDP/repo"
sha256sum -c --quiet "$FDDP/runner/checkpoint-tree.sha256"
[ "$(find . -type f | wc -l)" = "$(wc -l < "$FDDP/runner/checkpoint-tree.sha256")" ]
echo "warm-build: done; checkpoint tree unchanged"
