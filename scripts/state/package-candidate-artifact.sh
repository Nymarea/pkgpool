#!/usr/bin/env bash
# Package a validated Repository State and disposable Cache transfer envelope.
# The trusted publisher validates and splits the data; credentials never enter it.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/../.." && pwd -P)"
readonly ROOT_DIR
# shellcheck source=scripts/lib/pkgpool-config.sh
source "$ROOT_DIR/scripts/lib/pkgpool-config.sh"
PKGPOOL_TOML_CONFIG_PATH="$(pkgpool_toml_config_path)"
readonly PKGPOOL_TOML_CONFIG_PATH
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
: "${PKGPOOL_STATE_DIR:?PKGPOOL_STATE_DIR is required}"
: "${PKGPOOL_CANDIDATE_ARCHIVE:?PKGPOOL_CANDIDATE_ARCHIVE is required}"
[[ -d "$PKGPOOL_STATE_DIR" && ! -L "$PKGPOOL_STATE_DIR" ]] || die "Ahriman State root is missing or is a symlink"
[[ ! -e "$PKGPOOL_CANDIDATE_ARCHIVE" && ! -L "$PKGPOOL_CANDIDATE_ARCHIVE" ]] || die "candidate archive already exists"
[[ ! -e "$PKGPOOL_STATE_DIR/ahriman.db-journal" && ! -e "$PKGPOOL_STATE_DIR/ahriman.db-wal" && ! -e "$PKGPOOL_STATE_DIR/ahriman.db-shm" ]] || die "SQLite journal/WAL/SHM sidecars remain; close Ahriman before packaging"
for command_name in realpath sudo stat tar python3 find; do
  command -v "$command_name" >/dev/null 2>&1 || die "$command_name is required"
done

state_root="$(realpath -e -- "$PKGPOOL_STATE_DIR")"
# Ahriman normally keeps an empty packages/<repository>/<architecture>
# staging directory. The shared State validator checks that exact layout and
# rejects leftover queued package data without rejecting its empty dirs.
sudo python3 "$ROOT_DIR/scripts/state/validate-state-tree.py" --include-cache --permissions --config "$PKGPOOL_TOML_CONFIG_PATH" "$state_root"

mkdir -p "$(dirname -- "$PKGPOOL_CANDIDATE_ARCHIVE")"
temporary="$(mktemp "${PKGPOOL_CANDIDATE_ARCHIVE}.tmp.XXXXXX")"
trap 'rm -f -- "$temporary"' EXIT
# Cache is present only in this short-lived transfer envelope. publish.sh uses
# an explicit allowlist and never copies these paths into Repository State OCI.
sudo tar --numeric-owner --xattrs --xattrs-include='*' --acls --selinux \
  -cpf "$temporary" -C "$state_root" \
  ahriman.db archive repository .config chroot cache pacman
archive_bytes="$(stat -c '%s' "$temporary")"
max_bytes=$((8 * 1024 * 1024 * 1024))
(( archive_bytes <= max_bytes )) || die "candidate artifact exceeds the 8 GiB transfer safety limit"
mv -f -- "$temporary" "$PKGPOOL_CANDIDATE_ARCHIVE"
printf 'Packaged validated candidate transfer: %s (%s bytes).\n' \
  "$PKGPOOL_CANDIDATE_ARCHIVE" "$(stat -c '%s' "$PKGPOOL_CANDIDATE_ARCHIVE")"
