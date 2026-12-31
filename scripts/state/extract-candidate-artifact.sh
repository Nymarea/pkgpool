#!/usr/bin/env bash
# Safely extract and validate an untrusted State/Cache transfer envelope.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/../.." && pwd -P)"
readonly ROOT_DIR
# shellcheck source=scripts/lib/pkgpool-config.sh
source "$ROOT_DIR/scripts/lib/pkgpool-config.sh"
AHRIMAN_UID="$(pkgpool_ahriman_uid)"
AHRIMAN_GID="$(pkgpool_ahriman_gid)"
readonly AHRIMAN_UID AHRIMAN_GID\nPKGPOOL_TOML_CONFIG_PATH="$(pkgpool_toml_config_path)"\nreadonly PKGPOOL_TOML_CONFIG_PATH
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
: "${PKGPOOL_CANDIDATE_ARCHIVE:?PKGPOOL_CANDIDATE_ARCHIVE is required}"
: "${PKGPOOL_STATE_DIR:?PKGPOOL_STATE_DIR is required}"
: "${PKGPOOL_CANDIDATE_METADATA:?PKGPOOL_CANDIDATE_METADATA is required}"
[[ -f "$PKGPOOL_CANDIDATE_ARCHIVE" && ! -L "$PKGPOOL_CANDIDATE_ARCHIVE" && -s "$PKGPOOL_CANDIDATE_ARCHIVE" ]] || die "candidate artifact archive must be a non-empty regular file"
[[ ! -e "$PKGPOOL_STATE_DIR" && ! -L "$PKGPOOL_STATE_DIR" ]] || die "candidate extraction destination already exists"
[[ -f "$PKGPOOL_CANDIDATE_METADATA" && ! -L "$PKGPOOL_CANDIDATE_METADATA" && -s "$PKGPOOL_CANDIDATE_METADATA" ]] || die "candidate metadata must be a non-empty regular file"
for command_name in python3 sudo install; do
  command -v "$command_name" >/dev/null 2>&1 || die "$command_name is required"
done

install -d -m 0755 "$PKGPOOL_STATE_DIR"
if ! sudo python3 "$ROOT_DIR/scripts/state/extract-candidate-artifact.py" \
    --config "$PKGPOOL_TOML_CONFIG_PATH" "$PKGPOOL_CANDIDATE_ARCHIVE" "$PKGPOOL_STATE_DIR"; then
  sudo rm -rf -- "$PKGPOOL_STATE_DIR"
  die "candidate artifact failed safe extraction"
fi
if ! sudo chown "$AHRIMAN_UID:$AHRIMAN_GID" "$PKGPOOL_STATE_DIR" || ! sudo chmod u+rwx "$PKGPOOL_STATE_DIR"; then
  sudo rm -rf -- "$PKGPOOL_STATE_DIR"
  die "could not enforce Ahriman ownership on candidate State root"
fi
if ! sudo python3 "$ROOT_DIR/scripts/state/validate-state-tree.py" \
    --include-cache --permissions --config "$PKGPOOL_TOML_CONFIG_PATH" "$PKGPOOL_STATE_DIR"; then
  sudo rm -rf -- "$PKGPOOL_STATE_DIR"
  die "candidate artifact failed Repository State/Cache integrity validation"
fi
if ! sudo python3 "$ROOT_DIR/scripts/state/validate-candidate-state.py" \
    --config "$PKGPOOL_TOML_CONFIG_PATH" "$PKGPOOL_STATE_DIR" "$PKGPOOL_CANDIDATE_METADATA"; then
  sudo rm -rf -- "$PKGPOOL_STATE_DIR"
  die "candidate State contents do not match the validated package selection"
fi
printf 'Candidate transfer safely extracted; Repository State and disposable Cache are valid.\n'
