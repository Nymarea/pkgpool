#!/usr/bin/env bash
# Static regression checks for the first-install repository bootstrap helper.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
readonly ROOT_DIR
readonly INSTALLER="$ROOT_DIR/scripts/install-repository.sh"
readonly CONFIG="$ROOT_DIR/config/pacman/nymarea-stable.conf"

bash -n "$INSTALLER"
grep -Fq '4A27CE5E2C48FEDD643E7C3F5700D60C23B28F76' "$INSTALLER"
grep -Fq 'gpg --batch --show-keys --with-colons' "$INSTALLER"
grep -Fq 'pacman-key --lsign-key "$KEY_FINGERPRINT"' "$INSTALLER"
grep -Fq 'already contains a [$REPOSITORY_NAME] section' "$INSTALLER"
grep -Fq 'already exists with different contents' "$INSTALLER"
grep -Fq 'PackageRequired DatabaseRequired TrustedOnly' "$INSTALLER"
grep -Fq 'pacman -Syu --needed nymarea-keyring' "$INSTALLER"
grep -Fq 'https://github.com/Nymarea/pkgpool/releases/download/\$repo-\$arch' "$INSTALLER"
grep -Fq 'PackageRequired DatabaseRequired TrustedOnly' "$CONFIG"

if grep -Eq 'TrustAll|SigLevel[[:space:]]*=[[:space:]]*Optional' "$INSTALLER" "$CONFIG"; then
  printf 'error: installer must never weaken pacman signature policy\n' >&2
  exit 1
fi

printf 'Repository installer regression checks passed.\n'
