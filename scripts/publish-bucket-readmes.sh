#!/usr/bin/env bash
# Upload s3-docs/**/README.md to the matching bucket folders.
# Usage: scripts/publish-bucket-readmes.sh [bucket]     (default: mco-usgs)
set -euo pipefail
BUCKET="${1:-mco-usgs}"
PROFILE="${AWS_PROFILE:-mco}"
cd "$(dirname "${BASH_SOURCE[0]}")/../s3-docs"
find . -name README.md | sed 's|^\./||' | while read -r f; do
  aws s3 cp "$f" "s3://$BUCKET/$f" --profile "$PROFILE" \
    --content-type "text/markdown; charset=utf-8" --cache-control "public, max-age=3600" --only-show-errors
  echo "published $f"
done
