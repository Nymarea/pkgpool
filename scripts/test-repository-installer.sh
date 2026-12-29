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
grep -Fq 'readonly KEY_FINGERPRINT="4A27CE5E2C48FEDD643E7C3F5700D60C23B28F76"' "$INSTALLER"
grep -Fq 'readonly KEY_URL="https://raw.githubusercontent.com/Nymarea/pkgpool/main/packages/nymarea-keyring/nymarea.gpg"' "$INSTALLER"
grep -Fq 'readonly REPOSITORY_NAME="nymarea-stable"' "$INSTALLER"
grep -Fq "releases/download/\$repo-\$arch" "$INSTALLER"
grep -Fq 'readonly REPOSITORY_CONFIG="/etc/pacman.d/nymarea-stable.conf"' "$INSTALLER"
grep -Fq 'readonly PACMAN_CONFIG="/etc/pacman.conf"' "$INSTALLER"
grep -Fq 'readonly SIGNATURE_POLICY="PackageRequired DatabaseRequired TrustedOnly"' "$INSTALLER"
grep -Fq 'public_key_fingerprint = "4A27CE5E2C48FEDD643E7C3F5700D60C23B28F76"' "$CONFIG"
grep -Fq 'public_key_url = "https://raw.githubusercontent.com/Nymarea/pkgpool/main/packages/nymarea-keyring/nymarea.gpg"' "$CONFIG"
grep -Fq 'name = "nymarea-stable"' "$CONFIG"
grep -Fq 'release_server = "https://github.com/Nymarea/pkgpool/releases/download/$repo-$arch"' "$CONFIG"
grep -Fq 'repository_config_path = "/etc/pacman.d/nymarea-stable.conf"' "$CONFIG"
grep -Fq 'pacman_config_path = "/etc/pacman.conf"' "$CONFIG"
grep -Fq 'signature_policy = "PackageRequired DatabaseRequired TrustedOnly"' "$CONFIG"

grep -Fq 'gpg --batch --show-keys --with-colons' "$INSTALLER"
grep -Fq 'pacman-key --lsign-key "$KEY_FINGERPRINT"' "$INSTALLER"
grep -Fq 'pacman -Syu --needed nymarea-keyring' "$INSTALLER"
grep -Fq 'pacman -Syu --needed --noconfirm curl gnupg' "$INSTALLER"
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
