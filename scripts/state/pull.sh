#!/usr/bin/env bash
# Pull and atomically restore a data-only Ahriman State image.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/../.." && pwd -P)"
readonly ROOT_DIR

# shellcheck source=scripts/lib/pkgpool-config.sh
source "$ROOT_DIR/scripts/lib/pkgpool-config.sh"

die() { printf 'error: %s\n' "$*" >&2; exit 1; }
PKGPOOL_STATE_IMAGE="${PKGPOOL_STATE_IMAGE:-$(pkgpool_state_image)}"
: "${PKGPOOL_STATE_TAG:?PKGPOOL_STATE_TAG is required}"
: "${PKGPOOL_STATE_DIR:?PKGPOOL_STATE_DIR is required}"
: "${PKGPOOL_STATE_MANIFEST:?PKGPOOL_STATE_MANIFEST is required}"
command -v docker >/dev/null 2>&1 || die "Docker is required"
command -v sudo >/dev/null 2>&1 || die "sudo is required"
command -v stat >/dev/null 2>&1 || die "stat is required"
command -v find >/dev/null 2>&1 || die "find is required"
command -v mv >/dev/null 2>&1 || die "mv is required"
command -v python3 >/dev/null 2>&1 || die "Python 3 is required"

readonly PULL_TAG="${PKGPOOL_STATE_PULL_TAG:-$PKGPOOL_STATE_TAG}"
readonly IMAGE="$PKGPOOL_STATE_IMAGE:$PULL_TAG"
REPOSITORY="$(pkgpool_repository)"
ARCHITECTURE="$(pkgpool_architecture)"
readonly REPOSITORY ARCHITECTURE
AHRIMAN_UID="$(pkgpool_ahriman_uid)"
AHRIMAN_GID="$(pkgpool_ahriman_gid)"
readonly AHRIMAN_UID AHRIMAN_GID
PKGPOOL_TOML_CONFIG_PATH="$(pkgpool_toml_config_path)"
readonly PKGPOOL_TOML_CONFIG_PATH
state_parent="$(dirname -- "$PKGPOOL_STATE_DIR")"
manifest_parent="$(dirname -- "$PKGPOOL_STATE_MANIFEST")"

# Never overlay a restored image onto an existing State tree. A partial or
# stale destination could otherwise retain files absent from the image.
if [[ -L "$PKGPOOL_STATE_DIR" ]]; then
  die "State destination must not be a symbolic link: $PKGPOOL_STATE_DIR"
fi
if [[ -e "$PKGPOOL_STATE_DIR" ]]; then
  [[ -d "$PKGPOOL_STATE_DIR" ]] || die "State destination exists but is not a directory: $PKGPOOL_STATE_DIR"
  existing_entry="$(find "$PKGPOOL_STATE_DIR" -mindepth 1 -maxdepth 1 -print -quit)"
  [[ -z "$existing_entry" ]] || die "State destination is not empty; refusing to merge restored State into existing data: $PKGPOOL_STATE_DIR"
fi

mkdir -p "$state_parent" "$manifest_parent"
rm -f -- "$PKGPOOL_STATE_MANIFEST"

container_id=""
staging_parent=""
staging_dir=""
manifest_tmp=""
manifest_published=false
restore_committed=false
cleanup() {
  [[ -z "$container_id" ]] || docker rm -f "$container_id" >/dev/null 2>&1 || true
  [[ -z "$staging_parent" ]] || sudo rm -rf -- "$staging_parent" >/dev/null 2>&1 || true
  [[ -z "$manifest_tmp" ]] || rm -f -- "$manifest_tmp"
  if [[ "$manifest_published" == true && "$restore_committed" != true ]]; then
    rm -f -- "$PKGPOOL_STATE_MANIFEST"
  fi
  docker image rm "$IMAGE" >/dev/null 2>&1 || true
}

if ! pull_output="$(docker pull "$IMAGE" 2>&1)"; then
  if [[ "${PKGPOOL_ALLOW_MISSING_STATE:-false}" == "true" ]] &&
     grep -Eqi 'manifest unknown|manifest not found|not found: manifest' <<<"$pull_output"; then
    [[ -e "$PKGPOOL_STATE_DIR" ]] || mkdir -p "$PKGPOOL_STATE_DIR"
    printf 'No prior state image exists; continuing with an empty state for first initialization.\n'
    exit 0
  fi
  printf '%s\n' "$pull_output" >&2
  die "could not pull canonical Ahriman state image $IMAGE"
fi
trap cleanup EXIT
printf '%s\n' "$pull_output"

container_id="$(docker create "$IMAGE" /bin/true)"
staging_parent="$(mktemp -d "$state_parent/.pkgpool-state-restore.XXXXXX")"
staging_dir="$staging_parent/state"
manifest_tmp="$(mktemp "$manifest_parent/.pkgpool-state-manifest.XXXXXX")"

# Extract into a private sibling directory. The final destination remains
# absent/empty until every filesystem and manifest check has succeeded. Keep
# the Docker copy target nonexistent: Docker creates it from the image directory.
docker cp -a "$container_id:/var/lib/ahriman/." "$staging_dir"
[[ -d "$staging_dir" && ! -L "$staging_dir" ]] || die "Docker did not restore State contents into the staging directory"

repository_dir="$staging_dir/repository"
repository_name_dir="$repository_dir/$REPOSITORY"
repository_arch_dir="$repository_name_dir/$ARCHITECTURE"
archive_dir="$staging_dir/archive"
archive_packages_dir="$archive_dir/packages"
archive_repos_dir="$archive_dir/repos"

for required_dir in "$repository_dir" "$repository_name_dir" "$repository_arch_dir" "$archive_dir" "$archive_packages_dir" "$archive_repos_dir" "$staging_dir/.config/ahriman" "$staging_dir/.config/ahriman/pacman.conf.d"; do
  [[ -d "$required_dir" ]] || die "State image is missing required writable directory: $required_dir"
done

# Repository State has a strict ownership contract: the configured Ahriman UID/GID owns all
# authoritative files and directories; every directory Ahriman mutates is
# owner-writable/searchable. Never rewrite Cache/chroot ownership here.
sudo chown "$AHRIMAN_UID:$AHRIMAN_GID" "$staging_dir" "$staging_dir/ahriman.db"
for state_path in "$archive_dir" "$repository_dir" "$staging_dir/.config"; do
  sudo find "$state_path" -type d -exec chown "$AHRIMAN_UID:$AHRIMAN_GID" {} + -exec chmod u+rwx {} +
  sudo find "$state_path" -type f -exec chown "$AHRIMAN_UID:$AHRIMAN_GID" {} +
  sudo find "$state_path" -type l -exec chown -h "$AHRIMAN_UID:$AHRIMAN_GID" {} +
done
sudo chmod u+rwx "$staging_dir"
sudo chmod u+rw "$staging_dir/ahriman.db"

docker cp -a "$container_id:/metadata/manifest.json" "$manifest_tmp"
[[ -s "$manifest_tmp" ]] || die "state image has no manifest"
[[ -s "$staging_dir/ahriman.db" ]] || die "state image has no Ahriman database"
state_owner="$(stat -c '%u:%g' "$staging_dir")"
database_owner="$(stat -c '%u:%g' "$staging_dir/ahriman.db")"
root_permissions="$(stat -c '%A' "$staging_dir")"
database_permissions="$(stat -c '%A' "$staging_dir/ahriman.db")"
[[ "$state_owner" == "$AHRIMAN_UID:$AHRIMAN_GID" ]] || die "State root ownership is not $AHRIMAN_UID:$AHRIMAN_GID: $state_owner"
[[ "$database_owner" == "$AHRIMAN_UID:$AHRIMAN_GID" ]] || die "SQLite database ownership is not $AHRIMAN_UID:$AHRIMAN_GID: $database_owner"
[[ "${root_permissions:1:3}" == "rwx" ]] || die "State root must grant owner rwx permissions: $root_permissions"
[[ "${database_permissions:1:2}" == "rw" ]] || die "SQLite database must grant owner read/write permissions: $database_permissions"

# Validate canonical symlink destinations, required State layout, and the
# complete UID/GID/write contract before publishing the restore manifest.
sudo python3 "$ROOT_DIR/scripts/state/validate-state-tree.py" --permissions --config "$PKGPOOL_TOML_CONFIG_PATH" "$staging_dir"

# Recheck the destination immediately before commit. Publish the manifest first;
# if the final directory rename fails, cleanup removes the manifest as well.
if [[ -L "$PKGPOOL_STATE_DIR" ]]; then
  die "State destination became a symbolic link during restore: $PKGPOOL_STATE_DIR"
fi
if [[ -e "$PKGPOOL_STATE_DIR" ]]; then
  [[ -d "$PKGPOOL_STATE_DIR" ]] || die "State destination changed to a non-directory during restore"
  existing_entry="$(find "$PKGPOOL_STATE_DIR" -mindepth 1 -maxdepth 1 -print -quit)"
  [[ -z "$existing_entry" ]] || die "State destination became non-empty during restore"
  rmdir -- "$PKGPOOL_STATE_DIR"
fi
mv -fT -- "$manifest_tmp" "$PKGPOOL_STATE_MANIFEST"
manifest_tmp=""
manifest_published=true
sudo mv -T -- "$staging_dir" "$PKGPOOL_STATE_DIR"
staging_dir=""
sudo rmdir -- "$staging_parent"
staging_parent=""
restore_committed=true

printf 'Restored and verified Repository State from %s into %s.\n' "$IMAGE" "$PKGPOOL_STATE_DIR"
