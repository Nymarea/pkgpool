#!/usr/bin/env bash
# Sign every package archive exposed by the Ahriman repository directory.
# Run inside the trusted Publish container with GNUPGHOME already populated.
set -Eeuo pipefail

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

: "${PKGPOOL_REPOSITORY:?PKGPOOL_REPOSITORY is required}"
: "${PKGPOOL_ARCHITECTURE:?PKGPOOL_ARCHITECTURE is required}"
: "${PKGPOOL_GPG_KEY:?PKGPOOL_GPG_KEY is required}"
: "${GNUPGHOME:?GNUPGHOME is required}"

[[ "$PKGPOOL_GPG_KEY" =~ ^[A-F0-9]{40}$ ]] || die "PKGPOOL_GPG_KEY must be a full uppercase fingerprint"
readonly STATE_ROOT="${PKGPOOL_STATE_ROOT:-/var/lib/ahriman}"
readonly REPOSITORY_DIR="$STATE_ROOT/repository/$PKGPOOL_REPOSITORY/$PKGPOOL_ARCHITECTURE"
[[ -d "$REPOSITORY_DIR" ]] || die "repository directory is missing: $REPOSITORY_DIR"

# Write to a fresh file in the destination directory, verify it, then atomically
# replace the old signature. Ahriman State can contain signatures created by
# earlier root-owned jobs; gpg --yes cannot truncate those files as UID 643.
sign_detached() {
  local payload="$1"
  local signature="$2"
  local temporary

  temporary="$(mktemp "$REPOSITORY_DIR/.pkgpool-signature.XXXXXX")"
  if ! gpg --batch --yes --local-user "$PKGPOOL_GPG_KEY" \
      --detach-sign --output "$temporary" "$payload"; then
    rm -f -- "$temporary"
    return 1
  fi
  if ! gpg --batch --verify "$temporary" "$payload"; then
    rm -f -- "$temporary"
    return 1
  fi
  chmod 0644 "$temporary"
  mv -fT -- "$temporary" "$signature"
}

# Ahriman's repository database may be exposed as repo.db (the canonical
# pacman path) and backed by repo.db.tar.*. Sign the canonical repo.db path so
# pacman can discover repo.db.sig next to it.
database="$REPOSITORY_DIR/$PKGPOOL_REPOSITORY.db"
[[ -s "$database" ]] || die "repository database is missing: $database"
printf 'Signing repository database %s\n' "$(basename -- "$database")"
sign_detached "$database" "$database.sig"

mapfile -d '' -t packages < <(
  find "$REPOSITORY_DIR" -maxdepth 1 \
    \( -type f -o -type l \) \
    -name '*.pkg.tar.*' ! -name '*.sig' -print0 | sort -z
)
(("${#packages[@]}" > 0)) || die "no package archives found in $REPOSITORY_DIR"

for package in "${packages[@]}"; do
  [[ -s "$package" ]] || die "package archive is missing or empty: $package"
  signature="$package.sig"
  printf 'Signing %s\n' "$(basename -- "$package")"
  sign_detached "$package" "$signature"
done

printf 'Signed and verified %d package archive(s).\n' "${#packages[@]}"
