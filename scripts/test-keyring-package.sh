#!/usr/bin/env bash
# Build the keyring package in an unprivileged temporary directory and inspect it.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
readonly ROOT_DIR
readonly SOURCE_DIR="$ROOT_DIR/packages/nymarea-keyring"

# shellcheck source=scripts/lib/package-test.sh
source "$ROOT_DIR/scripts/lib/package-test.sh"

pkgtest_require_commands makepkg runuser namcap bsdtar
pkgtest_init
pkgtest_build_package "$SOURCE_DIR" "nymarea-keyring"
pkgtest_run_namcap "$PKGTEST_PACKAGE_FILE"

package_contents="$PKGTEST_TEMP_ROOT/package-contents.txt"
pkgtest_list_package "$PKGTEST_PACKAGE_FILE" "$package_contents"

for expected in \
  usr/share/pacman/keyrings/nymarea.gpg \
  usr/share/pacman/keyrings/nymarea-trusted \
  usr/share/pacman/keyrings/nymarea-revoked; do
  if ! grep -Fxq "$expected" "$package_contents"; then
    pkgtest_die "built package is missing $expected"
  fi
done

printf 'nymarea-keyring package build and payload inspection passed.\n'
