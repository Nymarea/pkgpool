#!/usr/bin/env bash
# Restore optional Ahriman build caches. A cache failure never invalidates State.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/../.." && pwd -P)"
readonly ROOT_DIR

# shellcheck source=scripts/lib/pkgpool-config.sh
source "$ROOT_DIR/scripts/lib/pkgpool-config.sh"
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
: "${PKGPOOL_CACHE_IMAGE:?PKGPOOL_CACHE_IMAGE is required}"
: "${PKGPOOL_CACHE_TAG:?PKGPOOL_CACHE_TAG is required}"
: "${PKGPOOL_STATE_DIR:?PKGPOOL_STATE_DIR is required}"
: "${PKGPOOL_CACHE_MANIFEST:?PKGPOOL_CACHE_MANIFEST is required}"
: "${PKGPOOL_STATE_MANIFEST:?PKGPOOL_STATE_MANIFEST is required}"
: "${PKGPOOL_AHRIMAN_VERSION:?PKGPOOL_AHRIMAN_VERSION is required}"
PKGPOOL_REPOSITORY="$(pkgpool_repository)"
PKGPOOL_ARCHITECTURE="$(pkgpool_architecture)"
readonly PKGPOOL_REPOSITORY PKGPOOL_ARCHITECTURE
command -v docker >/dev/null 2>&1 || die "Docker is required"
command -v jq >/dev/null 2>&1 || die "jq is required"

root="$PKGPOOL_STATE_DIR"
image="$PKGPOOL_CACHE_IMAGE:$PKGPOOL_CACHE_TAG"
mkdir -p "$root"
rm -f "$PKGPOOL_CACHE_MANIFEST"
state_schema="$(jq -r '.schema_version // empty' "$PKGPOOL_STATE_MANIFEST")"
discard_cache() {
  if [[ "$state_schema" == 1 ]]; then
    # Preserve the old monolithic image cache if no compatible split cache
    # can be restored. The first successful run will publish it separately.
    sudo install -d -o 643 -g 643 "$root/chroot" "$root/cache" "$root/pacman"
  else
    reset_cache
  fi
}
reset_cache() {
  sudo rm -rf -- "$root/chroot" "$root/cache" "$root/pacman"
  sudo install -d -o 643 -g 643 "$root/chroot" "$root/cache" "$root/pacman"
}
if ! pull_output="$(docker pull "$image" 2>&1)"; then
  printf '%s\n' "$pull_output" >&2
  printf 'warning: Build Cache unavailable; a fresh build environment will be prepared.\n' >&2
  discard_cache
  exit 0
fi
printf '%s\n' "$pull_output"
if ! container_id="$(docker create "$image" /bin/true 2>&1)"; then
  printf 'warning: cannot create Build Cache container; rebuilding cache. %s\\n' "$container_id" >&2
  discard_cache
  exit 0
fi
cleanup() {
  docker rm -f "$container_id" >/dev/null 2>&1 || true
  docker image rm "$image" >/dev/null 2>&1 || true
}
trap cleanup EXIT
if ! docker cp "$container_id:/metadata/manifest.json" "$PKGPOOL_CACHE_MANIFEST"; then
  printf 'warning: Build Cache manifest cannot be read; discarding cache.\\n' >&2
  discard_cache
  exit 0
fi
if ! jq -e \
  --arg version "$PKGPOOL_AHRIMAN_VERSION" \
  --arg repo "$PKGPOOL_REPOSITORY" \
  --arg arch "$PKGPOOL_ARCHITECTURE" \
  --arg digest "${PKGPOOL_AHRIMAN_IMAGE_DIGEST:-}" '
    .schema_version == 1 and .kind == "build-cache" and
    .ahriman_version == $version and .ahriman_image_digest == $digest and
    any(.repositories[]; .name == $repo and .architecture == $arch)
  ' "$PKGPOOL_CACHE_MANIFEST" >/dev/null; then
  printf 'warning: Build Cache manifest is incompatible; discarding it.\n' >&2
  discard_cache
  exit 0
fi
# A valid split cache supersedes any legacy cache directories in the State image.
sudo rm -rf -- "$root/chroot" "$root/cache" "$root/pacman"
sudo install -d -o 643 -g 643 "$root/chroot" "$root/cache" "$root/pacman"
# Export the stopped container's root filesystem and extract only the three
# cache paths as root. This retains numeric owners, permissions, ACLs and
# extended attributes that a plain recursive copy may not preserve.
if ! docker export "$container_id" |
  sudo tar -xpf - --numeric-owner --same-owner --same-permissions \
    --xattrs --xattrs-include='*' --acls --selinux --strip-components=3 \
    -C "$root" --wildcards \
    'var/lib/ahriman/chroot*' \
    'var/lib/ahriman/cache*' \
    'var/lib/ahriman/pacman*'; then
  printf 'warning: Build Cache data is incomplete; discarding cache.\\n' >&2
  reset_cache
  exit 0
fi
printf 'Restored optional Ahriman Build Cache from %s.\n' "$image"
