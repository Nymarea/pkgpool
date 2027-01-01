#!/usr/bin/env bash
# Restore optional Ahriman build caches. A cache failure never invalidates State.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/../.." && pwd -P)"
readonly ROOT_DIR

# shellcheck source=scripts/lib/pkgpool-config.sh
source "$ROOT_DIR/scripts/lib/pkgpool-config.sh"
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
PKGPOOL_CACHE_IMAGE="${PKGPOOL_CACHE_IMAGE:-$(pkgpool_cache_image)}"
: "${PKGPOOL_CACHE_TAG:?PKGPOOL_CACHE_TAG is required}"
: "${PKGPOOL_STATE_DIR:?PKGPOOL_STATE_DIR is required}"
: "${PKGPOOL_CACHE_MANIFEST:?PKGPOOL_CACHE_MANIFEST is required}"
: "${PKGPOOL_STATE_MANIFEST:?PKGPOOL_STATE_MANIFEST is required}"
PKGPOOL_AHRIMAN_VERSION="$(pkgpool_ahriman_version)"
PKGPOOL_AHRIMAN_IMAGE_DIGEST="$(pkgpool_ahriman_image_digest)"
readonly PKGPOOL_AHRIMAN_VERSION PKGPOOL_AHRIMAN_IMAGE_DIGEST
PKGPOOL_REPOSITORY="$(pkgpool_repository)"
PKGPOOL_ARCHITECTURE="$(pkgpool_architecture)"
readonly PKGPOOL_REPOSITORY PKGPOOL_ARCHITECTURE
AHRIMAN_UID="$(pkgpool_ahriman_uid)"
AHRIMAN_GID="$(pkgpool_ahriman_gid)"
readonly AHRIMAN_UID AHRIMAN_GID
for command_name in docker jq python3 sudo tar; do
  command -v "$command_name" >/dev/null 2>&1 || die "$command_name is required"
done

root="$PKGPOOL_STATE_DIR"
state_parent="$(dirname -- "$root")"
image="$PKGPOOL_CACHE_IMAGE:$PKGPOOL_CACHE_TAG"
mkdir -p "$root" "$state_parent"
rm -f -- "$PKGPOOL_CACHE_MANIFEST"
state_schema="$(jq -r '.schema_version // empty' "$PKGPOOL_STATE_MANIFEST")"

discard_cache() {
  if [[ "$state_schema" == 1 ]]; then
    # Preserve the old monolithic image cache if no compatible split Cache
    # can be restored. The first successful run will publish it separately.
    sudo install -d -o "$AHRIMAN_UID" -g "$AHRIMAN_GID" "$root/chroot" "$root/cache" "$root/pacman"
  else
    reset_cache
  fi
}
reset_cache() {
  sudo rm -rf -- "$root/chroot" "$root/cache" "$root/pacman"
  sudo install -d -o "$AHRIMAN_UID" -g "$AHRIMAN_GID" "$root/chroot" "$root/cache" "$root/pacman"
}

if ! pull_output="$(docker pull "$image" 2>&1)"; then
  printf '%s\n' "$pull_output" >&2
  printf 'warning: Build Cache unavailable; a fresh build environment will be prepared.\n' >&2
  discard_cache
  exit 0
fi
printf '%s\n' "$pull_output"

container_id=""
member_list=""
stage_dir=""
backup_dir=""
backup_names=()
installed_names=()
cache_swap_started=false
cache_committed=false

rollback_cache_swap() {
  local name rollback_failed=false
  for name in "${installed_names[@]}"; do
    sudo rm -rf -- "$root/$name" || rollback_failed=true
  done
  for name in "${backup_names[@]}"; do
    sudo mv -- "$backup_dir/$name" "$root/$name" || rollback_failed=true
  done
  if [[ "$rollback_failed" == true ]]; then
    printf 'error: Cache rollback was incomplete; the previous Cache backup is retained at %s.\n' "$backup_dir" >&2
    backup_dir=""
    return 1
  fi
  cache_swap_started=false
}

cleanup() {
  if [[ "$cache_swap_started" == true && "$cache_committed" != true ]]; then
    rollback_cache_swap || true
  fi
  [[ -z "$stage_dir" ]] || sudo rm -rf -- "$stage_dir" >/dev/null 2>&1 || true
  [[ -z "$backup_dir" ]] || sudo rm -rf -- "$backup_dir" >/dev/null 2>&1 || true
  [[ -z "$member_list" ]] || rm -f -- "$member_list"
  rm -f -- "$PKGPOOL_CACHE_MANIFEST"
  [[ -z "$container_id" ]] || docker rm -f "$container_id" >/dev/null 2>&1 || true
  docker image rm "$image" >/dev/null 2>&1 || true
}
trap cleanup EXIT

if ! container_output="$(docker create "$image" /bin/true 2>&1)"; then
  printf 'warning: cannot create Build Cache container; rebuilding cache. %s\n' "$container_output" >&2
  discard_cache
  exit 0
fi
container_id="$container_output"

if ! docker cp -a "$container_id:/metadata/manifest.json" "$PKGPOOL_CACHE_MANIFEST"; then
  printf 'warning: Build Cache manifest cannot be read; discarding cache.\n' >&2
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

# Validate the untrusted exported filesystem before giving tar root privileges.
# The list contains only exact members beneath the three approved Cache roots.
member_list="$(mktemp "${RUNNER_TEMP:-/tmp}/pkgpool-cache-members.XXXXXX")"
if ! docker export "$container_id" |
  python3 "$ROOT_DIR/scripts/state/validate-cache-export.py" "$member_list"; then
  printf 'warning: Build Cache export contains unsafe paths or file types; discarding it.\n' >&2
  discard_cache
  exit 0
fi

# Extract to a sibling staging directory first. A failed or incomplete export
# must not erase the schema-1 legacy Cache already carried by Repository State.
stage_dir="$(sudo mktemp -d "$state_parent/.pkgpool-cache-restore.XXXXXX")"
if ! docker export "$container_id" |
  sudo tar -xpf - --no-recursion --numeric-owner --same-owner --same-permissions \
    --xattrs --xattrs-include='*' --acls --selinux --strip-components=3 \
    -C "$stage_dir" --null --files-from="$member_list"; then
  printf 'warning: Build Cache data is incomplete; discarding cache.\n' >&2
  discard_cache
  exit 0
fi
for cache_name in chroot cache pacman; do
  if [[ ! -d "$stage_dir/$cache_name" ]]; then
    printf 'warning: Build Cache is missing %s; discarding cache.\n' "$cache_name" >&2
    discard_cache
    exit 0
  fi
done

# Replace the three cache roots as one recoverable operation. Keep the prior
# directories in a sibling backup until every staged directory is installed.
backup_dir="$(sudo mktemp -d "$state_parent/.pkgpool-cache-backup.XXXXXX")"
cache_swap_started=true
for cache_name in chroot cache pacman; do
  if [[ -e "$root/$cache_name" || -L "$root/$cache_name" ]]; then
    sudo mv -- "$root/$cache_name" "$backup_dir/$cache_name"
    backup_names+=("$cache_name")
  fi
done
for cache_name in chroot cache pacman; do
  sudo mv -- "$stage_dir/$cache_name" "$root/$cache_name"
  installed_names+=("$cache_name")
done
cache_committed=true
cache_swap_started=false
sudo rm -rf -- "$backup_dir" "$stage_dir"
backup_dir=""
stage_dir=""

printf 'Restored optional Ahriman Build Cache from %s.\n' "$image"
