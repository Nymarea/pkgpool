#!/usr/bin/env bash
# Validate and promote a Build Cache candidate after Repository State succeeds.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/../.." && pwd -P)"
readonly ROOT_DIR

# shellcheck source=scripts/lib/pkgpool-config.sh
source "$ROOT_DIR/scripts/lib/pkgpool-config.sh"

PKGPOOL_CACHE_IMAGE="${PKGPOOL_CACHE_IMAGE:-$(pkgpool_cache_image)}"
: "${PKGPOOL_CACHE_CANDIDATE_TAG:?PKGPOOL_CACHE_CANDIDATE_TAG is required}"
: "${PKGPOOL_CACHE_SNAPSHOT_TAG:?PKGPOOL_CACHE_SNAPSHOT_TAG is required}"
PKGPOOL_AHRIMAN_VERSION="$(pkgpool_ahriman_version)"
PKGPOOL_AHRIMAN_IMAGE_DIGEST="$(pkgpool_ahriman_image_digest)"
readonly PKGPOOL_AHRIMAN_VERSION PKGPOOL_AHRIMAN_IMAGE_DIGEST
: "${PKGPOOL_SOURCE_COMMIT:?PKGPOOL_SOURCE_COMMIT is required}"
: "${PKGPOOL_WORKFLOW_RUN_ID:?PKGPOOL_WORKFLOW_RUN_ID is required}"
: "${PKGPOOL_WORKFLOW_RUN_ATTEMPT:?PKGPOOL_WORKFLOW_RUN_ATTEMPT is required}"
[[ "$PKGPOOL_SOURCE_COMMIT" =~ ^[0-9a-f]{40}$ ]] || {
  echo "error: source commit must be a full Git SHA" >&2
  exit 1
}
[[ "$PKGPOOL_WORKFLOW_RUN_ID" =~ ^[0-9]+$ ]] || {
  echo "error: workflow run ID must be numeric" >&2
  exit 1
}
[[ "$PKGPOOL_WORKFLOW_RUN_ATTEMPT" =~ ^[0-9]+$ ]] || {
  echo "error: workflow run attempt must be numeric" >&2
  exit 1
}
PKGPOOL_REPOSITORY="$(pkgpool_repository)"
PKGPOOL_ARCHITECTURE="$(pkgpool_architecture)"
readonly PKGPOOL_REPOSITORY PKGPOOL_ARCHITECTURE
command -v docker >/dev/null 2>&1 || { echo "error: Docker is required" >&2; exit 1; }
command -v jq >/dev/null 2>&1 || { echo "error: jq is required" >&2; exit 1; }

source_image="$PKGPOOL_CACHE_IMAGE:$PKGPOOL_CACHE_CANDIDATE_TAG"
snapshot_image="$PKGPOOL_CACHE_IMAGE:$PKGPOOL_CACHE_SNAPSHOT_TAG"
main_image="$PKGPOOL_CACHE_IMAGE:main"
manifest_file="$(mktemp "${RUNNER_TEMP:-/tmp}/pkgpool-cache-promote.XXXXXX")"
container_id=""
cleanup() {
  [[ -z "$container_id" ]] || docker rm -f "$container_id" >/dev/null 2>&1 || true
  rm -f -- "$manifest_file"
  docker image rm "$source_image" "$snapshot_image" "$main_image" >/dev/null 2>&1 || true
}
trap cleanup EXIT

docker pull "$source_image"
container_id="$(docker create "$source_image" /bin/true)"
docker cp "$container_id:/metadata/manifest.json" "$manifest_file"
jq -e \
  --arg version "$PKGPOOL_AHRIMAN_VERSION" \
  --arg digest "$PKGPOOL_AHRIMAN_IMAGE_DIGEST" \
  --arg repo "$PKGPOOL_REPOSITORY" \
  --arg arch "$PKGPOOL_ARCHITECTURE" \
  --arg commit "$PKGPOOL_SOURCE_COMMIT" \
  --arg run_id "$PKGPOOL_WORKFLOW_RUN_ID" \
  --arg attempt "$PKGPOOL_WORKFLOW_RUN_ATTEMPT" '
    .schema_version == 1 and .kind == "build-cache" and
    .ahriman_version == $version and .ahriman_image_digest == $digest and
    .source_commit == $commit and
    .workflow_run_id == $run_id and .workflow_run_attempt == $attempt and
    any(.repositories[]; .name == $repo and .architecture == $arch)
  ' "$manifest_file" >/dev/null

docker rm "$container_id" >/dev/null
container_id=""
docker tag "$source_image" "$snapshot_image"
docker push "$snapshot_image"
docker tag "$snapshot_image" "$main_image"
docker push "$main_image"
printf 'Promoted verified Build Cache %s for workflow run %s (attempt %s) to snapshot and main.\n' \
  "$PKGPOOL_CACHE_CANDIDATE_TAG" "$PKGPOOL_WORKFLOW_RUN_ID" "$PKGPOOL_WORKFLOW_RUN_ATTEMPT"
