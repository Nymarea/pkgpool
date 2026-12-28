#!/usr/bin/env bash
# Build the keyring package in an unprivileged temporary directory and inspect it.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
readonly ROOT_DIR
readonly SOURCE_DIR="$ROOT_DIR/packages/nymarea-keyring"

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

for command_name in makepkg runuser namcap bsdtar; do
  command -v "$command_name" >/dev/null 2>&1 || die "$command_name is required"
done

tmp_root="$(mktemp -d)"
chmod 755 "$tmp_root"
cleanup() {
  rm -rf -- "$tmp_root"
}
trap cleanup EXIT

build_root="$tmp_root/build"
home_dir="$tmp_root/home"
install -d -o nobody -g nobody "$build_root" "$home_dir"
cp -a "$SOURCE_DIR" "$build_root/nymarea-keyring"
chown -R nobody:nobody "$build_root/nymarea-keyring"

runuser -u nobody -- env HOME="$home_dir" bash -c '
  cd -- "$1"
  makepkg --noconfirm --nodeps --cleanbuild
' _ "$build_root/nymarea-keyring"

mapfile -d '' -t packages < <(find "$build_root/nymarea-keyring" -maxdepth 1 -type f -name '*.pkg.tar.*' -print0)
(("${#packages[@]}" == 1)) || die "expected exactly one built package, found ${#packages[@]}"

package_file="${packages[0]}"
namcap "$package_file"

package_contents="$tmp_root/package-contents.txt"
bsdtar -tf "$package_file" > "$package_contents"

for expected in \
  usr/share/pacman/keyrings/nymarea.gpg \
  usr/share/pacman/keyrings/nymarea-trusted \
  usr/share/pacman/keyrings/nymarea-revoked; do
  if ! grep -Fxq "$expected" "$package_contents"; then
    die "built package is missing $expected"
  fi
done

printf 'nymarea-keyring package build and payload inspection passed.\n'
