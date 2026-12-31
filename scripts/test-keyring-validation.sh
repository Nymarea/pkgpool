#!/usr/bin/env bash
# Ensure the keyring validator binds the actual imported key to central TOML.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
tmp="$(mktemp -d)"
trap 'rm -rf -- "$tmp"' EXIT

bash "$ROOT_DIR/scripts/validate-keyring.sh"

fingerprint="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" signing.public_key_fingerprint)"
sed "s/$fingerprint/0000000000000000000000000000000000000000/" \
  "$ROOT_DIR/config/pkgpool.toml" > "$tmp/mismatched.toml"
if PKGPOOL_TOML_CONFIG="$tmp/mismatched.toml" bash "$ROOT_DIR/scripts/validate-keyring.sh" >/dev/null 2>&1; then
  printf 'error: keyring validator accepted a configured fingerprint absent from the actual public keyring\n' >&2
  exit 1
fi

printf 'Keyring fingerprint binding regression passed.\n'
