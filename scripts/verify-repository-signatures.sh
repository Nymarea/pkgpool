#!/usr/bin/env bash
# Verify the canonical pacman database signature and every package signature.
set -Eeuo pipefail

die() { printf 'error: %s\n' "$*" >&2; exit 1; }
: "${PKGPOOL_REPOSITORY:?PKGPOOL_REPOSITORY is required}"
: "${PKGPOOL_ARCHITECTURE:?PKGPOOL_ARCHITECTURE is required}"
: "${GNUPGHOME:?GNUPGHOME is required}"
readonly STATE_ROOT="${PKGPOOL_STATE_ROOT:-/var/lib/ahriman}"
readonly REPOSITORY_DIR="$STATE_ROOT/repository/$PKGPOOL_REPOSITORY/$PKGPOOL_ARCHITECTURE"
[[ -d "$REPOSITORY_DIR" ]] || die "repository directory is missing: $REPOSITORY_DIR"

printf 'Repository directory contents:\n'
find "$REPOSITORY_DIR" -maxdepth 1 -printf '%y %f -> %l\n' | sort

database_candidates=()
[[ -e "$REPOSITORY_DIR/$PKGPOOL_REPOSITORY.db" ]] && database_candidates+=("$REPOSITORY_DIR/$PKGPOOL_REPOSITORY.db")
while IFS= read -r -d '' path; do database_candidates+=("$path"); done < <(
  find "$REPOSITORY_DIR" -maxdepth 1 -type f \
    -name "$PKGPOOL_REPOSITORY.db.tar.*" -print0 | sort -z
)
(("${#database_candidates[@]}" > 0)) || die "no repository database found for $PKGPOOL_REPOSITORY"

database_verified=false
for database in "${database_candidates[@]}"; do
  signature="$database.sig"
  [[ -s "$database" ]] || continue
  [[ -s "$signature" ]] || {
    printf 'No signature beside database candidate: %s\n' "$database" >&2
    continue
  }
  printf 'Verifying repository database: %s\n' "$(basename -- "$database")"
  if gpg --batch --verify "$signature" "$database"; then
    database_verified=true
    break
  fi
done
[[ "$database_verified" == true ]] || die "no valid detached signature found for repository database"

mapfile -d '' -t packages < <(
  find "$REPOSITORY_DIR" -maxdepth 1 \
    \( -type f -o -type l \) \
    -name '*.pkg.tar.*' ! -name '*.sig' -print0 | sort -z
)
(("${#packages[@]}" > 0)) || die "no package archives found in $REPOSITORY_DIR"

for package in "${packages[@]}"; do
  [[ -s "$package" ]] || die "package archive is missing or empty: $package"
  signature="$package.sig"
  [[ -s "$signature" ]] || die "package signature is missing: $signature"
  printf 'Verifying package: %s\n' "$(basename -- "$package")"
  gpg --batch --verify "$signature" "$package"
done

printf 'Verified repository database and %d package signature(s).\n' "${#packages[@]}"
