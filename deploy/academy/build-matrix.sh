#!/usr/bin/env bash
# Build-only checks. Run on a disposable machine or hosted CI.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
: "${ISOLATE_REF:?Set ISOLATE_REF to the reviewed full upstream commit SHA}"
[[ "$ISOLATE_REF" =~ ^[0-9a-f]{40}$ ]] || { echo "Invalid Isolate commit SHA" >&2; exit 1; }
for release in 24.04 26.04; do
    tag="judge0m-toolchain:ubuntu-$release"
    docker build --platform linux/amd64 --file deploy/academy/Dockerfile.toolchain \
        --build-arg "UBUNTU_VERSION=$release" --tag "$tag" .
    docker build --platform linux/amd64 --file deploy/academy/Dockerfile.isolate-build \
        --build-arg "UBUNTU_VERSION=$release" --build-arg "ISOLATE_REF=$ISOLATE_REF" \
        --tag "judge0m-isolate-build:ubuntu-$release" .
done
