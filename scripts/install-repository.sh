#!/usr/bin/env bash
# Bootstrap Nymarea's pacman repository after independently verifying its key.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
readonly ROOT_DIR

# shellcheck source=scripts/lib/pkgpool-config.sh
source "$ROOT_DIR/scripts/lib/pkgpool-config.sh"

KEY_FINGERPRINT="$(pkgpool_config_value signing.public_key_fingerprint)"
KEY_URL="$(pkgpool_config_value signing.public_key_url)"
REPOSITORY_NAME="$(pkgpool_repository)"
RELEASE_SERVER="$(pkgpool_config_value repository.release_server)"
REPOSITORY_CONFIG="$(pkgpool_config_value client.repository_config_path)"
PACMAN_CONFIG="$(pkgpool_config_value client.pacman_config_path)"
SIGNATURE_POLICY="$(pkgpool_config_value client.signature_policy)"
readonly KEY_FINGERPRINT KEY_URL REPOSITORY_NAME RELEASE_SERVER
readonly REPOSITORY_CONFIG PACMAN_CONFIG SIGNATURE_POLICY

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

if (( EUID != 0 )); then
  command -v sudo >/dev/null 2>&1 || die "run as root or install sudo"
  exec sudo -- bash "$0" "$@"
fi

for command_name in curl gpg pacman-key pacman grep install mktemp diff python awk; do
  command -v "$command_name" >/dev/null 2>&1 || die "required command not found: $command_name"
done

[[ -f "$PACMAN_CONFIG" ]] || die "pacman configuration not found: $PACMAN_CONFIG"

tmp_dir="$(mktemp -d)"
cleanup() {
  rm -rf -- "$tmp_dir"
}
trap cleanup EXIT

key_file="$tmp_dir/nymarea.gpg"
curl --fail --location --silent --show-error \
  --proto '=https' --tlsv1.2 \
  --output "$key_file" "$KEY_URL"

mapfile -t fingerprints < <(
  gpg --batch --show-keys --with-colons "$key_file" |
    awk -F: '$1 == "pub" { want_fingerprint = 1; next }
             $1 == "sub" { want_fingerprint = 0; next }
             $1 == "fpr" && want_fingerprint { print toupper($10); want_fingerprint = 0 }'
)

(( ${#fingerprints[@]} == 1 )) ||
  die "expected exactly one primary public key; refusing ambiguous keyring"
[[ "${fingerprints[0]}" == "$KEY_FINGERPRINT" ]] ||
  die "downloaded key fingerprint does not match the pinned Nymarea fingerprint"

printf 'Verified Nymarea primary fingerprint: %s\n' "$KEY_FINGERPRINT"

cat >"$tmp_dir/repository.conf" <<EOF
[$REPOSITORY_NAME]
SigLevel = $SIGNATURE_POLICY
Server = $RELEASE_SERVER
EOF

include_line="Include = $REPOSITORY_CONFIG"
if grep -Fqx "[$REPOSITORY_NAME]" "$PACMAN_CONFIG" &&
  ! grep -Fqx "$include_line" "$PACMAN_CONFIG"; then
  die "$PACMAN_CONFIG already contains a [$REPOSITORY_NAME] section; remove or migrate it before using this installer"
fi
if [[ -e "$REPOSITORY_CONFIG" ]] &&
  ! diff -q "$tmp_dir/repository.conf" "$REPOSITORY_CONFIG" >/dev/null; then
  die "$REPOSITORY_CONFIG already exists with different contents; review it manually"
fi

pacman-key --add "$key_file"
pacman-key --lsign-key "$KEY_FINGERPRINT"

install -d -m 755 "$(dirname -- "$REPOSITORY_CONFIG")"
install -m 644 "$tmp_dir/repository.conf" "$REPOSITORY_CONFIG"

if ! grep -Fqx "$include_line" "$PACMAN_CONFIG"; then
  {
    printf '\n'
    printf '# Nymarea Stable package repository\n'
    printf '%s\n' "$include_line"
  } >>"$PACMAN_CONFIG"
fi

printf 'Configured %s with mandatory package and database signatures.\n' "$REPOSITORY_NAME"
printf 'Synchronizing repositories and installing nymarea-keyring...\n'
pacman -Syu --needed nymarea-keyring
