#!/usr/bin/env bash
# Build bootc from its pinned, vendored upstream release and inspect the package.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
readonly ROOT_DIR
readonly SOURCE_DIR="$ROOT_DIR/packages/bootc"

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

for command_name in makepkg runuser namcap bsdtar ldd; do
  command -v "$command_name" >/dev/null 2>&1 || die "$command_name is required"
done

if (( EUID != 0 )); then
  die "this test must run as root so it can prepare an unprivileged build account"
fi

tmp_root="$(mktemp -d)"
chmod 755 "$tmp_root"
cleanup() {
  rm -rf -- "$tmp_root"
}
trap cleanup EXIT

build_root="$tmp_root/build"
home_dir="$tmp_root/home"
install -d -o nobody -g nobody "$build_root" "$home_dir"
cp -a "$SOURCE_DIR" "$build_root/bootc"
chown -R nobody:nobody "$build_root/bootc"

runuser -u nobody -- env HOME="$home_dir" bash -c '
  cd -- "$1"
  makepkg --noconfirm --nodeps --cleanbuild
' _ "$build_root/bootc"

mapfile -d '' -t packages < <(find "$build_root/bootc" -maxdepth 1 -type f -name '*.pkg.tar.*' -print0)
(("${#packages[@]}" == 1)) || die "expected exactly one built package, found ${#packages[@]}"

package_file="${packages[0]}"
namcap "$package_file"

package_root="$tmp_root/package"
install -d "$package_root"
bsdtar -xf "$package_file" -C "$package_root"

for expected in \
  usr/bin/bootc \
  usr/bin/system-reinstall-bootc \
  usr/lib/bootc/initramfs-setup \
  usr/lib/systemd/system-generators/bootc-systemd-generator \
  usr/lib/dracut/modules.d/51bootc/module-setup.sh \
  usr/share/licenses/bootc/LICENSE-APACHE \
  usr/share/licenses/bootc/LICENSE-MIT; do
  [[ -e "$package_root/$expected" ]] || die "built package is missing $expected"
done

[[ -d "$package_root/usr/share/doc/bootc/baseimage" ]] || die "base image integration files are missing"
manpage="$(find "$package_root/usr/share/man" -type f -name '*bootc*' -print -quit)"
[[ -n "$manpage" ]] || die "bootc man pages are missing"
[[ -f "$package_root/usr/share/bash-completion/completions/bootc" ]] ||
  die "bash completion is missing"
[[ -f "$package_root/usr/share/fish/vendor_completions.d/bootc.fish" ]] ||
  die "fish completion is missing"
[[ ! -e "$package_root/usr/bin/bootc-integration-tests" ]] ||
  die "unexpected integration-test binary was packaged"
[[ ! -e "$package_root/usr/libexec/libostree/ext/ostree-container" ]] ||
  die "unexpected OSTree compatibility hook was packaged"

for binary in \
  "$package_root/usr/bin/bootc" \
  "$package_root/usr/bin/system-reinstall-bootc" \
  "$package_root/usr/lib/bootc/initramfs-setup"; do
  ldd_output="$(ldd "$binary" 2>&1)" || die "ldd failed for $binary"
  if grep -Fq 'not found' <<<"$ldd_output"; then
    printf '%s\n' "$ldd_output" >&2
    die "unresolved shared library for $binary"
  fi
done

version_output="$("$package_root/usr/bin/bootc" --version)"
grep -Fq "1.17.7" <<<"$version_output" || die "unexpected bootc version: $version_output"

if grep -Eq "^[[:space:]]*'libselinux" "$SOURCE_DIR/PKGBUILD"; then
  die "bootc must not acquire a direct libselinux package dependency in this build"
fi

printf 'bootc package build, runtime linkage, version, and payload inspection passed.\n'
