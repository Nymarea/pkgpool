#!/usr/bin/env bash
# Regression checks for the standalone first-install bootstrap.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
readonly ROOT_DIR
readonly INSTALLER="$ROOT_DIR/scripts/install-repository.sh"
readonly CONFIG="$ROOT_DIR/config/pkgpool.toml"
readonly REPOSITORY_DOC="$ROOT_DIR/docs/repository-usage.md"
readonly README="$ROOT_DIR/README.md"

bash -n "$INSTALLER"

config_value() {
  python3 "$ROOT_DIR/scripts/pkgpool-config.py" "$1"
}
KEY_FINGERPRINT="$(config_value signing.public_key_fingerprint)"
KEY_URL="$(config_value signing.public_key_url)"
REPOSITORY_NAME="$(config_value repository.name)"
ARCHITECTURE="$(config_value repository.architecture)"
RELEASE_TAG="$(config_value repository.release_tag)"
GITHUB_REPOSITORY="$(config_value github.repository)"
REPOSITORY_CONFIG="$(config_value client.repository_config_path)"
PACMAN_CONFIG="$(config_value client.pacman_config_path)"
SIGNATURE_POLICY="$(config_value client.signature_policy)"
RELEASE_BASE="https://github.com/$GITHUB_REPOSITORY/releases/download"

[[ "$RELEASE_TAG" == "$REPOSITORY_NAME-$ARCHITECTURE" ]] || {
  printf 'error: standalone installer URL scheme no longer matches the configured Release tag\\n' >&2
  exit 1
}
grep -Fq "readonly KEY_FINGERPRINT=\"$KEY_FINGERPRINT\"" "$INSTALLER"
grep -Fq "readonly KEY_URL=\"$KEY_URL\"" "$INSTALLER"
grep -Fq "readonly REPOSITORY_NAME=\"$REPOSITORY_NAME\"" "$INSTALLER"
grep -Fq "readonly RELEASE_BASE=\"$RELEASE_BASE\"" "$INSTALLER"
grep -Fq "releases/download/\\$repo-\\$arch" "$INSTALLER"
grep -Fq "readonly REPOSITORY_CONFIG=\"$REPOSITORY_CONFIG\"" "$INSTALLER"
grep -Fq "readonly PACMAN_CONFIG=\"$PACMAN_CONFIG\"" "$INSTALLER"
grep -Fq "readonly SIGNATURE_POLICY=\"$SIGNATURE_POLICY\"" "$INSTALLER"

grep -Fq 'gpg --batch --show-keys --with-colons' "$INSTALLER"
grep -Fq 'pacman-key --lsign-key "$KEY_FINGERPRINT"' "$INSTALLER"
grep -Fq 'pacman -Syu --needed nymarea-keyring' "$INSTALLER"
grep -Fq 'pacman -Syu --needed curl gnupg' "$INSTALLER"
grep -Fq 'mv -f -- "$pacman_tmp" "$PACMAN_CONFIG"' "$INSTALLER"
grep -Fq 'mv -f -- "$config_tmp" "$REPOSITORY_CONFIG"' "$INSTALLER"

if grep -Eq 'TrustAll|SigLevel[[:space:]]*=[[:space:]]*Optional|git clone|ROOT_DIR=.*dirname' "$INSTALLER"; then
  printf 'error: installer must be standalone and must never weaken signature policy\n' >&2
  exit 1
fi

for file in "$README" "$REPOSITORY_DOC"; do
  grep -Fq 'curl --fail --location' "$file"
  grep -Fq 'scripts/install-repository.sh' "$file"
done

printf 'Standalone repository installer regression checks passed.\n'
