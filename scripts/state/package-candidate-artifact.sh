#!/usr/bin/env bash
# Package the completed Ahriman State as an untrusted, data-only workflow artifact.
# This runs after PKGBUILD execution and receives no publication credentials.
set -Eeuo pipefail

die() { printf 'error: %s\n' "$*" >&2; exit 1; }
: "${PKGPOOL_STATE_DIR:?PKGPOOL_STATE_DIR is required}"
: "${PKGPOOL_CANDIDATE_ARCHIVE:?PKGPOOL_CANDIDATE_ARCHIVE is required}"
[[ -s "$PKGPOOL_STATE_DIR/ahriman.db" ]] || die "Ahriman database is missing"
[[ ! -e "$PKGPOOL_STATE_DIR/ahriman.db-journal" && ! -e "$PKGPOOL_STATE_DIR/ahriman.db-wal" && ! -e "$PKGPOOL_STATE_DIR/ahriman.db-shm" ]] ||
  die "SQLite journal/WAL/SHM sidecars remain; close Ahriman before packaging"
command -v realpath >/dev/null 2>&1 || die "realpath is required"
command -v sudo >/dev/null 2>&1 || die "sudo is required"
command -v stat >/dev/null 2>&1 || die "stat is required"
command -v tar >/dev/null 2>&1 || die "GNU tar is required"

state_root="$(realpath -e -- "$PKGPOOL_STATE_DIR")"
[[ -d "$state_root/archive/packages" && -d "$state_root/archive/repos" && \
   -d "$state_root/repository" && -d "$state_root/.config/ahriman" ]] ||
  die "candidate State is missing an authoritative Ahriman directory"
while IFS= read -r -d '' link; do
  target="$(realpath -e -- "$link")" || die "dangling State symlink: $link"
  case "$target" in
    "$state_root"/*) ;;
    *) die "State symlink escapes the artifact root: $link -> $target" ;;
  esac
done < <(find "$state_root/repository" -type l -print0)

mkdir -p "$(dirname -- "$PKGPOOL_CANDIDATE_ARCHIVE")"
temporary="${PKGPOOL_CANDIDATE_ARCHIVE}.tmp"
trap 'rm -f -- "$temporary"' EXIT
tar --numeric-owner --xattrs --xattrs-include='*' --acls --selinux \
  -cpf "$temporary" -C "$state_root" .
archive_bytes="$(stat -c '%s' "$temporary")"
max_bytes=$((8 * 1024 * 1024 * 1024))
(( archive_bytes <= max_bytes )) || die "candidate artifact exceeds the 8 GiB transfer safety limit"
mv -f -- "$temporary" "$PKGPOOL_CANDIDATE_ARCHIVE"
printf 'Packaged candidate State artifact: %s (%s bytes).\n' \
  "$PKGPOOL_CANDIDATE_ARCHIVE" "$(stat -c '%s' "$PKGPOOL_CANDIDATE_ARCHIVE")"
