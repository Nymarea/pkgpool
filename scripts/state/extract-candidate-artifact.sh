#!/usr/bin/env bash
# Safely extract an untrusted candidate State artifact on the credentialed publisher.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/../.." && pwd -P)"
readonly ROOT_DIR
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
: "${PKGPOOL_CANDIDATE_ARCHIVE:?PKGPOOL_CANDIDATE_ARCHIVE is required}"
: "${PKGPOOL_STATE_DIR:?PKGPOOL_STATE_DIR is required}"
[[ -f "$PKGPOOL_CANDIDATE_ARCHIVE" && ! -L "$PKGPOOL_CANDIDATE_ARCHIVE" && -s "$PKGPOOL_CANDIDATE_ARCHIVE" ]] || die "candidate artifact archive must be a non-empty regular file"
[[ ! -e "$PKGPOOL_STATE_DIR" ]] || die "candidate extraction destination already exists"
command -v python3 >/dev/null 2>&1 || die "Python 3 is required"

install -d -m 0755 "$PKGPOOL_STATE_DIR"
if ! sudo python3 "$ROOT_DIR/scripts/state/extract-candidate-artifact.py" \
    "$PKGPOOL_CANDIDATE_ARCHIVE" "$PKGPOOL_STATE_DIR"; then
  sudo rm -rf -- "$PKGPOOL_STATE_DIR"
  die "candidate artifact failed safe extraction"
fi
[[ -s "$PKGPOOL_STATE_DIR/ahriman.db" ]] || die "candidate artifact has no Ahriman database"
[[ -d "$PKGPOOL_STATE_DIR/archive/packages" ]] || die "candidate artifact has no package archive tree"
[[ -d "$PKGPOOL_STATE_DIR/repository/nymarea-stable/x86_64" ]] ||
  die "candidate artifact has no stable x86_64 repository"
printf 'Candidate State artifact safely extracted.\n'
