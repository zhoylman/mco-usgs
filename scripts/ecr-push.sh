#!/usr/bin/env bash
# ============================================================================
# ecr-push.sh — Build the image (linux/amd64) and push it to ECR as :latest
# and :<short commit>. The task definition runs :latest, so pushing deploys:
# the next task uses this image.
#
# Usage: scripts/ecr-push.sh
#
# Prerequisites:
#   - aws sso login --profile mco
#   - terraform apply completed (so the ECR repository exists)
# ============================================================================
set -euo pipefail

REGION="${AWS_REGION:-us-west-2}"
PROFILE="${AWS_PROFILE:-mco}"
PROJECT="mco-usgs"
DOCKER="${DOCKER:-$(command -v docker || echo /usr/local/bin/docker)}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# The tag names a commit, so refuse to build uncommitted changes.
if [ -n "$(git -C "$ROOT" status --porcelain --untracked-files=no)" ]; then
  echo "Uncommitted changes; commit or stash them first." >&2
  exit 1
fi
TAG="$(git -C "$ROOT" rev-parse --short HEAD)"
ECR_URL="$(terraform -chdir="$ROOT/terraform" output -raw ecr_repository_url)"

echo "=== Authenticating Docker to ECR ==="
aws ecr get-login-password --region "$REGION" --profile "$PROFILE" \
  | "$DOCKER" login --username AWS --password-stdin "${ECR_URL%%/*}"

echo "=== Building (linux/amd64) ==="
"$DOCKER" build --platform linux/amd64 --provenance=false -t "$PROJECT:latest" "$ROOT"

echo "=== Pushing $ECR_URL:latest and :$TAG ==="
"$DOCKER" tag "$PROJECT:latest" "$ECR_URL:latest"
"$DOCKER" tag "$PROJECT:latest" "$ECR_URL:$TAG"
"$DOCKER" push "$ECR_URL:latest"
"$DOCKER" push "$ECR_URL:$TAG"

echo "=== Done: $ECR_URL:$TAG ==="
