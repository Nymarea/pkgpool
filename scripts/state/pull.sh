#!/usr/bin/env bash
# Pull and extract a data-only Ahriman state image.
set -Eeuo pipefail

die() { printf 'error: %s\n' "$*" >&2; exit 1; }
: "${PKGPOOL_STATE_IMAGE:?PKGPOOL_STATE_IMAGE is required}"
: "${PKGPOOL_STATE_TAG:?PKGPOOL_STATE_TAG is required}"
: "${PKGPOOL_STATE_DIR:?PKGPOOL_STATE_DIR is required}"
: "${PKGPOOL_STATE_MANIFEST:?PKGPOOL_STATE_MANIFEST is required}"
command -v docker >/dev/null 2>&1 || die "Docker is required"
command -v sudo >/dev/null 2>&1 || die "sudo is required"

readonly PULL_TAG="${PKGPOOL_STATE_PULL_TAG:-$PKGPOOL_STATE_TAG}"
readonly IMAGE="$PKGPOOL_STATE_IMAGE:$PULL_TAG"
mkdir -p "$PKGPOOL_STATE_DIR"
rm -f -- "$PKGPOOL_STATE_MANIFEST"

if ! pull_output="$(docker pull "$IMAGE" 2>&1)"; then
  if [[ "${PKGPOOL_ALLOW_MISSING_STATE:-false}" == "true" ]] &&
     grep -Eqi 'manifest unknown|manifest not found|not found: manifest' <<<"$pull_output"; then
    printf 'No prior state image exists; continuing with an empty state for first initialization.\n'
    exit 0
  fi
  printf '%s\n' "$pull_output" >&2
  die "could not pull canonical Ahriman state image $IMAGE"
fi
printf '%s\n' "$pull_output"

container_id="$(docker create "$IMAGE" /bin/true)"
cleanup() {
  docker rm -f "$container_id" >/dev/null 2>&1 || true
  docker image rm "$IMAGE" >/dev/null 2>&1 || true
}
trap cleanup EXIT

docker cp -a "$container_id:/var/lib/ahriman/." "$PKGPOOL_STATE_DIR/"
# The bind-mount root itself was created by the runner. Ahriman runs as UID 643
# and must be able to create root-level state directories during updates.
sudo chown 643:643 "$PKGPOOL_STATE_DIR"
docker cp -a "$container_id:/metadata/manifest.json" "$PKGPOOL_STATE_MANIFEST"
[[ -s "$PKGPOOL_STATE_MANIFEST" ]] || die "state image has no manifest"
[[ -s "$PKGPOOL_STATE_DIR/ahriman.db" ]] || die "state image has no Ahriman database"
