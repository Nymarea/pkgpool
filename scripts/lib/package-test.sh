#!/usr/bin/env bash
# Shared mechanics for package build-and-inspect regression tests.
# Package-specific payload and runtime assertions stay in each test script.

pkgtest_die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

pkgtest_require_commands() {
  local command_name
  for command_name in "$@"; do
    command -v "$command_name" >/dev/null 2>&1 ||
      pkgtest_die "$command_name is required"
  done
}

pkgtest_init() {
  (( EUID == 0 )) ||
    pkgtest_die "this test must run as root to prepare an unprivileged build account"

  [[ -z "${PKGTEST_TEMP_ROOT:-}" ]] ||
    pkgtest_die "package test environment is already initialized"

  PKGTEST_TEMP_ROOT="$(mktemp -d)"
  chmod 755 "$PKGTEST_TEMP_ROOT"

  PKGTEST_BUILD_ROOT="$PKGTEST_TEMP_ROOT/build"
  PKGTEST_HOME_DIR="$PKGTEST_TEMP_ROOT/home"
  install -d -o nobody -g nobody "$PKGTEST_BUILD_ROOT" "$PKGTEST_HOME_DIR"

  trap pkgtest_cleanup EXIT
}

pkgtest_cleanup() {
  if [[ -n "${PKGTEST_TEMP_ROOT:-}" && -d "$PKGTEST_TEMP_ROOT" ]]; then
    rm -rf -- "$PKGTEST_TEMP_ROOT"
  fi
}

pkgtest_build_package() {
  local source_dir="$1"
  local package_name="$2"
  local build_dir="$PKGTEST_BUILD_ROOT/$package_name"
  local -a packages=()

  [[ -d "$source_dir" ]] || pkgtest_die "package source directory not found: $source_dir"
  [[ "$package_name" =~ ^[a-z0-9][a-z0-9@._+-]*$ ]] ||
    pkgtest_die "invalid package directory name: $package_name"
  [[ ! -e "$build_dir" ]] || pkgtest_die "package build directory already exists: $build_dir"

  cp -a -- "$source_dir" "$build_dir"
  chown -R nobody:nobody "$build_dir"

  runuser -u nobody -- env HOME="$PKGTEST_HOME_DIR" bash -c '
    cd -- "$1"
    makepkg --noconfirm --nodeps --cleanbuild
  ' _ "$build_dir"

  mapfile -d '' -t packages < <(
    find "$build_dir" -maxdepth 1 -type f -name '*.pkg.tar.*' -print0
  )
  (( ${#packages[@]} == 1 )) ||
    pkgtest_die "expected exactly one built package in $build_dir, found ${#packages[@]}"

  # shellcheck disable=SC2034
  PKGTEST_PACKAGE_FILE="${packages[0]}"
}

pkgtest_run_namcap() {
  namcap "$1"
}

pkgtest_list_package() {
  bsdtar -tf "$1" > "$2"
}

pkgtest_extract_package() {
  local package_file="$1"
  local destination="$2"

  install -d "$destination"
  bsdtar -xf "$package_file" -C "$destination"
}
