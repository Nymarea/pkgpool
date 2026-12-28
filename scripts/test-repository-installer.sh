#!/usr/bin/env bash
# Regression checks for the first-install repository bootstrap helper.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
readonly ROOT_DIR
readonly INSTALLER="$ROOT_DIR/scripts/install-repository.sh"
readonly CONFIG="$ROOT_DIR/config/pacman/nymarea-stable.conf"
config_value() {
  python "$ROOT_DIR/scripts/pkgpool-config.py" "$1"
}

bash -n "$INSTALLER"
[[ "$(config_value signing.public_key_fingerprint)" == "4A27CE5E2C48FEDD643E7C3F5700D60C23B28F76" ]]
[[ "$(config_value repository.name)" == "nymarea-stable" ]]
[[ "$(config_value repository.architecture)" == "x86_64" ]]
[[ "$(config_value client.signature_policy)" == "PackageRequired DatabaseRequired TrustedOnly" ]]

grep -Fq 'config_value signing.public_key_fingerprint' "$INSTALLER"
grep -Fq 'gpg --batch --show-keys --with-colons' "$INSTALLER"
grep -Fq 'pacman-key --lsign-key "$KEY_FINGERPRINT"' "$INSTALLER"
grep -Fq 'already contains a [$REPOSITORY_NAME] section' "$INSTALLER"
grep -Fq 'already exists with different contents' "$INSTALLER"
grep -Fq 'pacman -Syu --needed nymarea-keyring' "$INSTALLER"
grep -Fq 'Server = $RELEASE_SERVER' "$INSTALLER"
grep -Fq 'PackageRequired DatabaseRequired TrustedOnly' "$CONFIG"

if grep -Eq 'TrustAll|SigLevel[[:space:]]*=[[:space:]]*Optional' "$INSTALLER" "$CONFIG"; then
  printf 'error: installer must never weaken pacman signature policy\n' >&2
  exit 1
fi

printf 'Repository installer regression checks passed.\n'
