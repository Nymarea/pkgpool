#!/usr/bin/env bash
# Pull and extract a data-only Ahriman state image.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/../.." && pwd -P)"
readonly ROOT_DIR

# shellcheck source=scripts/lib/pkgpool-config.sh
source "$ROOT_DIR/scripts/lib/pkgpool-config.sh"

die() { printf 'error: %s\n' "$*" >&2; exit 1; }
: "${PKGPOOL_STATE_IMAGE:?PKGPOOL_STATE_IMAGE is required}"
: "${PKGPOOL_STATE_TAG:?PKGPOOL_STATE_TAG is required}"
: "${PKGPOOL_STATE_DIR:?PKGPOOL_STATE_DIR is required}"
: "${PKGPOOL_STATE_MANIFEST:?PKGPOOL_STATE_MANIFEST is required}"
command -v docker >/dev/null 2>&1 || die "Docker is required"
command -v sudo >/dev/null 2>&1 || die "sudo is required"
command -v stat >/dev/null 2>&1 || die "stat is required"
command -v find >/dev/null 2>&1 || die "find is required"

readonly PULL_TAG="${PKGPOOL_STATE_PULL_TAG:-$PKGPOOL_STATE_TAG}"
readonly IMAGE="$PKGPOOL_STATE_IMAGE:$PULL_TAG"
REPOSITORY="$(pkgpool_repository)"
ARCHITECTURE="$(pkgpool_architecture)"
readonly REPOSITORY ARCHITECTURE

# Never overlay a restored image onto an existing State tree. A partial or
# stale destination could otherwise retain files that are absent from the
# image and silently produce a mixed database/repository snapshot.
if [[ -L "$PKGPOOL_STATE_DIR" ]]; then
  die "State destination must not be a symbolic link: $PKGPOOL_STATE_DIR"
fi
if [[ -e "$PKGPOOL_STATE_DIR" ]]; then
  [[ -d "$PKGPOOL_STATE_DIR" ]] || die "State destination exists but is not a directory: $PKGPOOL_STATE_DIR"
  existing_entry="$(find "$PKGPOOL_STATE_DIR" -mindepth 1 -maxdepth 1 -print -quit)"
  [[ -z "$existing_entry" ]] || die "State destination is not empty; refusing to merge restored State into existing data: $PKGPOOL_STATE_DIR"
else
  mkdir -p "$PKGPOOL_STATE_DIR"
fi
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
# The bind-mount root and SQLite database must be writable by Ahriman
# (UID/GID 643). OCI layers preserve ownership, but the database mode may be
# read-only; normalize only the mutable database and its parent, never archives.
repository_dir="$PKGPOOL_STATE_DIR/repository"
repository_name_dir="$repository_dir/$REPOSITORY"
repository_arch_dir="$repository_name_dir/$ARCHITECTURE"
archive_dir="$PKGPOOL_STATE_DIR/archive"
archive_packages_dir="$archive_dir/packages"
archive_repos_dir="$archive_dir/repos"

for required_dir in "$repository_dir" "$repository_name_dir" "$repository_arch_dir" "$archive_dir" "$archive_packages_dir" "$archive_repos_dir"; do
  [[ -d "$required_dir" ]] || die "State image is missing required writable directory: $required_dir"
done

# Ahriman signs repository databases and package links as UID 643. Restore
# ownership/write access only on mutable directory roots, not recursively on
# potentially large package archives.
sudo chown 643:643 \
  "$PKGPOOL_STATE_DIR" "$PKGPOOL_STATE_DIR/ahriman.db" \
  "$repository_dir" "$repository_name_dir" "$repository_arch_dir" \
  "$archive_dir" "$archive_packages_dir" "$archive_repos_dir"
sudo chmod u+rwx \
  "$PKGPOOL_STATE_DIR" "$repository_dir" "$repository_name_dir" "$repository_arch_dir" \
  "$archive_dir" "$archive_packages_dir" "$archive_repos_dir"
sudo chmod u+rw "$PKGPOOL_STATE_DIR/ahriman.db"
docker cp -a "$container_id:/metadata/manifest.json" "$PKGPOOL_STATE_MANIFEST"
[[ -s "$PKGPOOL_STATE_MANIFEST" ]] || die "state image has no manifest"
[[ -s "$PKGPOOL_STATE_DIR/ahriman.db" ]] || die "state image has no Ahriman database"
state_owner="$(stat -c '%u:%g' "$PKGPOOL_STATE_DIR")"
database_owner="$(stat -c '%u:%g' "$PKGPOOL_STATE_DIR/ahriman.db")"
root_permissions="$(stat -c '%A' "$PKGPOOL_STATE_DIR")"
database_permissions="$(stat -c '%A' "$PKGPOOL_STATE_DIR/ahriman.db")"
[[ "$state_owner" == "643:643" ]] || die "State root ownership is not 643:643: $state_owner"
[[ "$database_owner" == "643:643" ]] || die "SQLite database ownership is not 643:643: $database_owner"
[[ "${root_permissions:1:3}" == "rwx" ]] || die "State root must grant owner rwx permissions: $root_permissions"
[[ "${database_permissions:1:2}" == "rw" ]] || die "SQLite database must grant owner read/write permissions: $database_permissions"
