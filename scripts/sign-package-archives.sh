#!/usr/bin/env bash
# Sign repository package links at their canonical archive paths.
# Run inside the trusted Publish container with GNUPGHOME already populated.
set -Eeuo pipefail

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

: "${PKGPOOL_REPOSITORY:?PKGPOOL_REPOSITORY is required}"
: "${PKGPOOL_ARCHITECTURE:?PKGPOOL_ARCHITECTURE is required}"
: "${PKGPOOL_GPG_KEY:?PKGPOOL_GPG_KEY is required}"
: "${GNUPGHOME:?GNUPGHOME is required}"

[[ "$PKGPOOL_GPG_KEY" =~ ^[A-F0-9]{40}$ ]] || die "PKGPOOL_GPG_KEY must be a full uppercase fingerprint"
STATE_ROOT="$(realpath -e -- "${PKGPOOL_STATE_ROOT:-/var/lib/ahriman}")"
readonly STATE_ROOT
REPOSITORY_DIR="$(realpath -e -- "$STATE_ROOT/repository/$PKGPOOL_REPOSITORY/$PKGPOOL_ARCHITECTURE")"
readonly REPOSITORY_DIR
ARCHIVE_PACKAGES_DIR="$(realpath -e -- "$STATE_ROOT/archive/packages")"
readonly ARCHIVE_PACKAGES_DIR

sign_detached() {
  local payload="$1"
  local signature="$2"
  local signature_dir temporary

  signature_dir="$(dirname -- "$signature")"
  [[ -d "$signature_dir" && -w "$signature_dir" ]] || die "signature directory is not writable: $signature_dir"
  [[ ! -L "$signature" ]] || die "canonical signature path must not be a symlink: $signature"
  temporary="$(mktemp "$signature_dir/.pkgpool-signature.XXXXXX")"
  if ! gpg --batch --yes --local-user "$PKGPOOL_GPG_KEY" \
      --detach-sign --output "$temporary" "$payload"; then
    rm -f -- "$temporary"
    return 1
  fi
  if ! gpg --batch --verify "$temporary" "$payload"; then
    rm -f -- "$temporary"
    return 1
  fi
  if ! chmod 0644 "$temporary" || ! mv -fT -- "$temporary" "$signature"; then
    rm -f -- "$temporary"
    return 1
  fi
}

ensure_repository_signature_link() {
  local signature_path="$1"
  local repository_signature="$2"
  local expected_target actual_target relative_target temporary_link

  expected_target="$(realpath -m -- "$signature_path")"
  if [[ -L "$repository_signature" ]] &&
     [[ "$(realpath -m -- "$repository_signature")" == "$expected_target" ]]; then
    return 0
  fi

  relative_target="$(realpath --relative-to="$REPOSITORY_DIR" "$signature_path")"
  temporary_link="$(mktemp "$REPOSITORY_DIR/.pkgpool-link.XXXXXX")"
  if ! rm -f -- "$temporary_link" || ! ln -s -- "$relative_target" "$temporary_link" ||
     ! mv -fT -- "$temporary_link" "$repository_signature"; then
    rm -f -- "$temporary_link"
    return 1
  fi
  actual_target="$(realpath -m -- "$repository_signature")"
  [[ "$actual_target" == "$expected_target" ]] || die "could not establish canonical repository signature link: $repository_signature"
}

# The database is a regular repository artifact, not an archive package link.
database="$REPOSITORY_DIR/$PKGPOOL_REPOSITORY.db"
[[ -f "$database" && -s "$database" ]] || die "repository database is missing: $database"
printf 'Signing repository database %s\n' "$(basename -- "$database")"
sign_detached "$database" "$database.sig"

mapfile -d '' -t packages < <(
  find "$REPOSITORY_DIR" -maxdepth 1 \
    \( -type f -o -type l \) \
    -name '*.pkg.tar.*' ! -name '*.sig' -print0 | sort -z
)
(("${#packages[@]}" > 0)) || die "no package archives found in $REPOSITORY_DIR"

for package in "${packages[@]}"; do
  [[ -f "$package" && -s "$package" ]] || die "package archive is missing or not a regular file: $package"
  package_target="$(realpath -e -- "$package")" || die "package symlink is dangling: $package"
  case "$package_target" in
    "$ARCHIVE_PACKAGES_DIR"/*|"$REPOSITORY_DIR"/*) ;;
    *) die "package archive resolves outside the allowed State directories: $package -> $package_target" ;;
  esac

  signature="$package_target.sig"
  repository_signature="$package.sig"
  if [[ -L "$repository_signature" ]]; then
    signature_target="$(realpath -m -- "$repository_signature")"
    [[ "$signature_target" == "$(realpath -m -- "$signature")" ]] ||
      die "package signature symlink does not match its archive: $repository_signature -> $signature_target"
  fi

  printf 'Signing %s (canonical archive: %s)\n' "$(basename -- "$package")" "$package_target"
  sign_detached "$package_target" "$signature"

  # Ahriman's archive tree is authoritative: keep the repository's .sig link
  # paired with the .pkg.tar.* archive in archive/packages/. This also repairs
  # regular repository-local signatures left by the earlier broken signer.
  if [[ "$package_target" != "$package" ]]; then
    ensure_repository_signature_link "$signature" "$repository_signature"
  fi
  gpg --batch --verify "$repository_signature" "$package"
done

printf 'Signed and verified %d package archive(s).\n' "${#packages[@]}"
