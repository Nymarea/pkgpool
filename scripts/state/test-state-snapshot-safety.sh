#!/usr/bin/env bash
# Reject SQLite rollback journals and WAL sidecars before creating State snapshots.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/../.." && pwd -P)"
readonly ROOT_DIR
REPOSITORY="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" repository.name)"
ARCHITECTURE="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" repository.architecture)"
AHRIMAN_UID="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" ahriman.uid)"
AHRIMAN_GID="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" ahriman.gid)"
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

for command_name in bash realpath tar stat python3; do
  command -v "$command_name" >/dev/null 2>&1 || die "$command_name is required"
done

tmp="$(mktemp -d /tmp/pkgpool-state-snapshot-safety.XXXXXX)"
cleanup() { rm -rf -- "$tmp"; }
trap cleanup EXIT

state="$tmp/state"
archive="$tmp/candidate.tar"
mkdir -p \
  "$state/archive/packages" \
  "$state/archive/repos" \
  "$state/repository/$REPOSITORY/$ARCHITECTURE" \
  "$state/packages/$REPOSITORY/$ARCHITECTURE" \
  "$state/.config/ahriman/pacman.conf.d" \
  "$state/chroot" "$state/cache" "$state/pacman"
printf 'synthetic database\n' > "$state/ahriman.db"
chown -R "$AHRIMAN_UID:$AHRIMAN_GID" "$state"

export PKGPOOL_CONFIG_FILE="$ROOT_DIR/config/pkgpool.toml"
export PKGPOOL_STATE_DIR="$state"
export PKGPOOL_CANDIDATE_ARCHIVE="$archive"
export PKGPOOL_STATE_IMAGE=ghcr.io/example/pkgpool-state
export PKGPOOL_STATE_TAG=candidate-test
export PKGPOOL_SOURCE_COMMIT=0123456789abcdef0123456789abcdef01234567
PKGPOOL_AHRIMAN_VERSION="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" ahriman.version)"
PKGPOOL_AHRIMAN_IMAGE_DIGEST="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" ahriman.image_digest)"
export PKGPOOL_AHRIMAN_VERSION PKGPOOL_AHRIMAN_IMAGE_DIGEST
export PKGPOOL_STATE_STAGE=candidate

for suffix in -journal -wal -shm; do
  sidecar="$state/ahriman.db$suffix"
  printf 'uncheckpointed sqlite sidecar\n' > "$sidecar"

  if output="$(bash "$ROOT_DIR/scripts/state/package-candidate-artifact.sh" 2>&1)"; then
    die "candidate packaging accepted SQLite sidecar $suffix"
  fi
  grep -Fq 'SQLite journal/WAL/SHM sidecars remain' <<<"$output" ||
    die "candidate packaging failed for an unexpected reason with sidecar $suffix: $output"
  [[ ! -e "$archive" ]] || die "candidate archive was created despite SQLite sidecar $suffix"

  if output="$(bash "$ROOT_DIR/scripts/state/publish.sh" 2>&1)"; then
    die "State publication accepted SQLite sidecar $suffix"
  fi
  grep -Fq 'SQLite journal/WAL/SHM sidecars remain' <<<"$output" ||
    die "State publication failed for an unexpected reason with sidecar $suffix: $output"

  rm -f -- "$sidecar"
done

# A clean, closed database remains eligible for candidate packaging.
bash "$ROOT_DIR/scripts/state/package-candidate-artifact.sh"
[[ -s "$archive" ]] || die "clean State did not produce a candidate artifact"

# The canonical empty Ahriman staging directory is valid, but leftover queue
# content must fail closed before any candidate artifact is created.
rm -f -- "$archive"
printf 'stale package request\n' > "$state/packages/$REPOSITORY/$ARCHITECTURE/stale.pkg.tar.zst"
if output="$(bash "$ROOT_DIR/scripts/state/package-candidate-artifact.sh" 2>&1)"; then
  die "candidate packaging accepted leftover Ahriman package staging data"
fi
grep -Fq 'transient package staging directory is not empty' <<<"$output" ||
  die "candidate packaging rejected leftover staging data for an unexpected reason: $output"
[[ ! -e "$archive" ]] || die "candidate archive was created with leftover Ahriman staging data"

printf 'State snapshot safety test passed: SQLite sidecars and leftover Ahriman staging data are rejected; canonical empty staging directories remain packageable.\n'
