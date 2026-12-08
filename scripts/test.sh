#!/usr/bin/env bash
# Build the image and run the tests inside it, with the working tree mounted
# over /pipeline so edits need no rebuild.
# Usage: scripts/test.sh [tests/test_x.R ...]   (default: every tests/test_*.R)
# SKIP_BUILD=1 reuses the existing mco-usgs:dev image. Extra environment for the
# tests (LIVE=1, API_USGS_PAT) is passed through when set.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
DOCKER="${DOCKER:-$(command -v docker || echo /usr/local/bin/docker)}"
IMAGE="mco-usgs:dev"

if [ -z "${SKIP_BUILD:-}" ]; then
  "$DOCKER" build --platform linux/amd64 -t "$IMAGE" . >&2
fi

if [ "$#" -gt 0 ]; then tests=("$@"); else tests=(tests/test_*.R); fi
status=0
for t in "${tests[@]}"; do
  echo "=== $t ==="
  "$DOCKER" run --rm --platform linux/amd64 \
    -v "$PWD:/pipeline" -w /pipeline \
    -e LIVE -e API_USGS_PAT \
    --entrypoint Rscript "$IMAGE" "$t" || { echo "FAIL: $t"; status=1; }
done
exit "$status"
