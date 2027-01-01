#!/usr/bin/env bash
# Smoke-test the ownership-preserving Build Cache OCI import/export path.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/../.." && pwd -P)"
readonly ROOT_DIR
# shellcheck source=scripts/lib/pkgpool-config.sh
source "$ROOT_DIR/scripts/lib/pkgpool-config.sh"
REPOSITORY="$(pkgpool_repository)"
ARCHITECTURE="$(pkgpool_architecture)"
AHRIMAN_UID="$(pkgpool_ahriman_uid)"
AHRIMAN_GID="$(pkgpool_ahriman_gid)"
AHRIMAN_VERSION="$(pkgpool_ahriman_version)"
AHRIMAN_IMAGE_DIGEST="$(pkgpool_ahriman_image_digest)"
readonly REPOSITORY ARCHITECTURE AHRIMAN_UID AHRIMAN_GID AHRIMAN_VERSION AHRIMAN_IMAGE_DIGEST

die() { printf 'error: %s\n' "$*" >&2; exit 1; }
for command_name in docker jq sudo tar stat setpriv python3; do
  command -v "$command_name" >/dev/null 2>&1 || die "$command_name is required"
done

tmp="$(mktemp -d /tmp/pkgpool-cache-roundtrip.XXXXXX)"
chmod 755 "$tmp"
source_root="$tmp/source"
metadata_dir="$tmp/metadata"
restore_root="$tmp/restore"
manifest_out="$tmp/restored-manifest.json"
member_list="$tmp/cache-members.list"
image="pkgpool-cache-roundtrip:${GITHUB_RUN_ID:-local}-${GITHUB_RUN_ATTEMPT:-1}"
container_id=""

cleanup() {
  [[ -z "$container_id" ]] || docker rm -f "$container_id" >/dev/null 2>&1 || true
  docker image rm "$image" >/dev/null 2>&1 || true
  rm -rf -- "$tmp"
}
trap cleanup EXIT

mkdir -p \
  "$source_root/chroot/$REPOSITORY/root/etc" \
  "$source_root/chroot/$REPOSITORY/root/usr/lib" \
  "$source_root/cache" \
  "$source_root/pacman/$REPOSITORY/$ARCHITECTURE" \
  "$metadata_dir" "$restore_root"

printf 'root-owned\n' > "$source_root/chroot/$REPOSITORY/root/etc/root-owned"
printf 'ahriman-owned\n' > "$source_root/chroot/$REPOSITORY/root/etc/ahriman-owned"
printf 'test-os-release\n' > "$source_root/chroot/$REPOSITORY/root/usr/lib/os-release"
printf 'cached-source\n' > "$source_root/cache/source.tar"
printf 'pacman-sync\n' > "$source_root/pacman/$REPOSITORY/$ARCHITECTURE/sync.db"
ln -s ../usr/lib/os-release "$source_root/chroot/$REPOSITORY/root/etc/os-release"
chmod 0640 "$source_root/chroot/$REPOSITORY/root/etc/ahriman-owned"
sudo chown 0:0 "$source_root/chroot/$REPOSITORY/root/etc/root-owned"
sudo chown "$AHRIMAN_UID:$AHRIMAN_GID" "$source_root/chroot/$REPOSITORY/root/etc/ahriman-owned"

jq -n --arg repository "$REPOSITORY" --arg architecture "$ARCHITECTURE" \
  --arg version "$AHRIMAN_VERSION" --arg digest "$AHRIMAN_IMAGE_DIGEST" '{
  schema_version: 1,
  kind: "build-cache",
  ahriman_version: $version,
  ahriman_image_digest: $digest,
  repositories: [{name: $repository, architecture: $architecture}]
}' > "$metadata_dir/manifest.json"

# This is the same member-name transform and ownership-preserving import used
# by publish-cache.sh. The image is local-only and contains synthetic data.
sudo tar --numeric-owner --xattrs --xattrs-include='*' --acls --selinux \
  --transform='s,^chroot,var/lib/ahriman/chroot,;s,^cache,var/lib/ahriman/cache,;s,^pacman,var/lib/ahriman/pacman,;s,^manifest.json,metadata/manifest.json,' \
  -cf - -C "$source_root" chroot cache pacman -C "$metadata_dir" manifest.json |
  docker import \
    --change 'LABEL org.opencontainers.image.title="pkgpool Cache round-trip test"' \
    - "$image" >/dev/null

container_id="$(docker create "$image" /bin/true)"
docker cp "$container_id:/metadata/manifest.json" "$manifest_out"

# Validate the untrusted export before passing it to root-owned tar.
docker export "$container_id" |
  python3 "$ROOT_DIR/scripts/state/validate-cache-export.py" "$member_list"

# This is the same exact-member extraction used by pull-cache.sh.
docker export "$container_id" |
  sudo tar -xpf - --no-recursion --numeric-owner --same-owner --same-permissions \
    --xattrs --xattrs-include='*' --acls --selinux --strip-components=3 \
    -C "$restore_root" --null --files-from="$member_list"

root_file="$restore_root/chroot/$REPOSITORY/root/etc/root-owned"
ahriman_file="$restore_root/chroot/$REPOSITORY/root/etc/ahriman-owned"
symlink="$restore_root/chroot/$REPOSITORY/root/etc/os-release"

[[ "$(cat "$root_file")" == root-owned ]] || die "root-owned file content changed"
[[ "$(stat -c '%u:%g' "$root_file")" == "0:0" ]] || die "root-owned file ownership changed"
actual_owner="$(stat -c '%u:%g' "$ahriman_file")"
actual_mode="$(stat -c '%a' "$ahriman_file")"
printf 'Restored Ahriman file metadata: owner=%s mode=%s\n' "$actual_owner" "$actual_mode"
[[ "$actual_owner" == "$AHRIMAN_UID:$AHRIMAN_GID" ]] || die "Ahriman-owned file ownership changed"
[[ "$actual_mode" == "640" ]] || die "Ahriman-owned file permissions changed"
[[ "$(sudo cat "$ahriman_file")" == ahriman-owned ]] || die "restored Ahriman-owned file content changed"
[[ "$(sudo setpriv --reuid="$AHRIMAN_UID" --regid="$AHRIMAN_GID" --clear-groups cat "$ahriman_file")" == ahriman-owned ]] || die "configured Ahriman identity cannot read its restored file"
[[ -L "$symlink" ]] || die "chroot symlink was not preserved"
[[ "$(readlink "$symlink")" == "../usr/lib/os-release" ]] || die "chroot symlink target changed"
[[ "$(cat "$restore_root/cache/source.tar")" == cached-source ]] || die "source cache content changed"
[[ "$(cat "$restore_root/pacman/$REPOSITORY/$ARCHITECTURE/sync.db")" == pacman-sync ]] || die "pacman cache content changed"
jq -e --arg version "$AHRIMAN_VERSION" '.kind == "build-cache" and .ahriman_version == $version' "$manifest_out" >/dev/null || die "Cache manifest did not survive the OCI round-trip"

printf 'Build Cache OCI round-trip passed: ownership, modes, symlinks, cache data, and manifest verified.\n'
