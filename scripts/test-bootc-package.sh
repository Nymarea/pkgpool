#!/usr/bin/env bash
# Build bootc from its pinned, vendored upstream release and inspect the package.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
readonly ROOT_DIR
readonly SOURCE_DIR="$ROOT_DIR/packages/bootc"

# shellcheck source=scripts/lib/package-test.sh
source "$ROOT_DIR/scripts/lib/package-test.sh"

pkgtest_require_commands makepkg runuser namcap bsdtar ldd
pkgtest_init
pkgtest_build_package "$SOURCE_DIR" "bootc"
pkgtest_run_namcap "$PKGTEST_PACKAGE_FILE"

package_root="$PKGTEST_TEMP_ROOT/package"
pkgtest_extract_package "$PKGTEST_PACKAGE_FILE" "$package_root"

for expected in \
  usr/bin/bootc \
  usr/bin/system-reinstall-bootc \
  usr/lib/bootc/initramfs-setup \
  usr/lib/systemd/system-generators/bootc-systemd-generator \
  usr/lib/dracut/modules.d/51bootc/module-setup.sh \
  usr/share/licenses/bootc/LICENSE-APACHE \
  usr/share/licenses/bootc/LICENSE-MIT; do
  [[ -e "$package_root/$expected" ]] || pkgtest_die "built package is missing $expected"
done

[[ -d "$package_root/usr/share/doc/bootc/baseimage" ]] || pkgtest_die "base image integration files are missing"
manpage="$(find "$package_root/usr/share/man" -type f -name '*bootc*' -print -quit)"
[[ -n "$manpage" ]] || pkgtest_die "bootc man pages are missing"
[[ -f "$package_root/usr/share/bash-completion/completions/bootc" ]] ||
  pkgtest_die "bash completion is missing"
[[ -f "$package_root/usr/share/fish/vendor_completions.d/bootc.fish" ]] ||
  pkgtest_die "fish completion is missing"
[[ ! -e "$package_root/usr/bin/bootc-integration-tests" ]] ||
  pkgtest_die "unexpected integration-test binary was packaged"
[[ ! -e "$package_root/usr/libexec/libostree/ext/ostree-container" ]] ||
  pkgtest_die "unexpected OSTree compatibility hook was packaged"

for binary in \
  "$package_root/usr/bin/bootc" \
  "$package_root/usr/bin/system-reinstall-bootc" \
  "$package_root/usr/lib/bootc/initramfs-setup"; do
  ldd_output="$(ldd "$binary" 2>&1)" || pkgtest_die "ldd failed for $binary"
  if grep -Fq 'not found' <<<"$ldd_output"; then
    printf '%s\n' "$ldd_output" >&2
    pkgtest_die "unresolved shared library for $binary"
  fi
done

version_output="$("$package_root/usr/bin/bootc" --version)"
grep -Fq "1.17.7" <<<"$version_output" || pkgtest_die "unexpected bootc version: $version_output"

if grep -Eq "^[[:space:]]*'libselinux" "$SOURCE_DIR/PKGBUILD"; then
  pkgtest_die "bootc must not acquire a direct libselinux package dependency in this build"
fi

printf 'bootc package build, runtime linkage, version, and payload inspection passed.\n'
