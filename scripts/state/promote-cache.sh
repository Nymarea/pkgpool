#!/usr/bin/env bash
# Promote an already-pushed cache candidate only after Repository State succeeds.
set -Eeuo pipefail
: "${PKGPOOL_CACHE_IMAGE:?PKGPOOL_CACHE_IMAGE is required}"
: "${PKGPOOL_CACHE_CANDIDATE_TAG:?PKGPOOL_CACHE_CANDIDATE_TAG is required}"
: "${PKGPOOL_CACHE_SNAPSHOT_TAG:?PKGPOOL_CACHE_SNAPSHOT_TAG is required}"
command -v docker >/dev/null 2>&1 || { echo "error: Docker is required" >&2; exit 1; }
source_image="$PKGPOOL_CACHE_IMAGE:$PKGPOOL_CACHE_CANDIDATE_TAG"
snapshot_image="$PKGPOOL_CACHE_IMAGE:$PKGPOOL_CACHE_SNAPSHOT_TAG"
main_image="$PKGPOOL_CACHE_IMAGE:main"
docker pull "$source_image"
docker tag "$source_image" "$snapshot_image"
docker push "$snapshot_image"
docker tag "$snapshot_image" "$main_image"
docker push "$main_image"
docker image rm "$source_image" "$snapshot_image" "$main_image" >/dev/null 2>&1 || true
printf 'Promoted Build Cache %s to snapshot and main.\n' "$PKGPOOL_CACHE_CANDIDATE_TAG"
