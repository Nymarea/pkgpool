#!/usr/bin/env bash
# Validate PKGBUILD sources without building or installing packages.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
readonly ROOT_DIR
readonly PACKAGES_DIR="$ROOT_DIR/packages"

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

command -v makepkg >/dev/null 2>&1 || die "makepkg is required (run on Arch Linux or an Arch Linux container)"
command -v namcap >/dev/null 2>&1 || die "namcap is required (install the namcap package)"
command -v gpg >/dev/null 2>&1 || die "gpg is required (install gnupg)"

if (( EUID == 0 )); then
  command -v runuser >/dev/null 2>&1 || die "runuser is required when validating as root"
fi

[[ -d "$PACKAGES_DIR" ]] || die "package source directory is missing: $PACKAGES_DIR"

bash "$ROOT_DIR/scripts/validate-keyring.sh"

mapfile -d '' -t pkgbuilds < <(
  find "$PACKAGES_DIR" -mindepth 2 -maxdepth 2 -type f -name PKGBUILD -print0 | sort -z
)

if (("${#pkgbuilds[@]}" == 0)); then
  printf 'No PKGBUILDs found; the source tree is ready for its first package.\n'
  exit 0
fi

declare -A seen_binary_packages=()
tmp_srcinfo=""

cleanup() {
  [[ -z "$tmp_srcinfo" ]] || rm -f -- "$tmp_srcinfo"
}
trap cleanup EXIT

print_srcinfo() {
  local package_dir="$1"

  if (( EUID == 0 )); then
    local tmp_package_dir
    tmp_package_dir="$(mktemp -d)" || return 1

    if ! cp -a "$package_dir/." "$tmp_package_dir/" ||
      ! chown -R nobody:nobody "$tmp_package_dir"; then
      rm -rf -- "$tmp_package_dir"
      return 1
    fi

    if ! runuser -u nobody -- env HOME=/tmp bash -c '
      cd -- "$1"
      makepkg --printsrcinfo
    ' _ "$tmp_package_dir"; then
      rm -rf -- "$tmp_package_dir"
      return 1
    fi

    rm -rf -- "$tmp_package_dir"
  else
    (cd -- "$package_dir" && makepkg --printsrcinfo)
  fi
}

for pkgbuild in "${pkgbuilds[@]}"; do
  package_dir="$(dirname -- "$pkgbuild")"
  directory_base="$(basename -- "$package_dir")"
  tmp_srcinfo="$(mktemp)"

  printf '\n==> Validating %s\n' "$directory_base"
  bash -n "$pkgbuild" || die "Bash syntax check failed: $pkgbuild"

  if ! print_srcinfo "$package_dir" >"$tmp_srcinfo"; then
    die "makepkg could not parse PKGBUILD: $pkgbuild"
  fi

  pkgbase="$(awk -F ' = ' '$1 == "pkgbase" { print $2; exit }' "$tmp_srcinfo")"
  [[ -n "$pkgbase" ]] || die "makepkg did not emit pkgbase: $pkgbuild"
  [[ "$pkgbase" == "$directory_base" ]] || die "directory '$directory_base' must match PKGBUILD pkgbase '$pkgbuild'"

  if [[ -f "$package_dir/.SRCINFO" ]] && ! diff -u "$package_dir/.SRCINFO" "$tmp_srcinfo"; then
    die "committed .SRCINFO is stale; regenerate it with makepkg --printsrcinfo > .SRCINFO in $package_dir"
  fi

  while IFS= read -r binary_name; do
    [[ -n "$binary_name" ]] || continue
    if [[ -n "${seen_binary_packages[$binary_name]+present}" ]]; then
      die "duplicate binary package name '$binary_name' in '$pkgbase' and '${seen_binary_packages[$binary_name]}'"
    fi
    seen_binary_packages["$binary_name"]="$pkgbase"
  done < <(awk -F ' = ' '$1 == "pkgname" { print $2 }' "$tmp_srcinfo")

  namcap "$pkgbuild"
  rm -f -- "$tmp_srcinfo"
  tmp_srcinfo=""
done

printf '\nAll %d PKGBUILD(s) passed source validation.\n' "${#pkgbuilds[@]}"
