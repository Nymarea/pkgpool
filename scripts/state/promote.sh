#!/usr/bin/env bash
# Promote an already-pushed candidate Cache image to immutable snapshot and main.
set -Eeuo pipefail

candidate="${1:?Candidate image is required}"
snapshot="${2:?Snapshot image is required}"
main="${3:?Main image is required}"

docker pull "$candidate"
docker tag "$candidate" "$snapshot"
docker tag "$candidate" "$main"
docker push "$snapshot"
docker push "$main"
docker image rm "$candidate" "$snapshot" "$main" >/dev/null 2>&1 || true
printf 'Promoted Cache candidate to %s and %s\n' "$snapshot" "$main"
