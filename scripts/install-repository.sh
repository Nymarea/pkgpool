#!/usr/bin/env bash
# Standalone first-install bootstrap for the Nymarea pacman repository.
# This file intentionally has no checkout or repository-relative dependencies.
set -Eeuo pipefail

readonly KEY_FINGERPRINT="4A27CE5E2C48FEDD643E7C3F5700D60C23B28F76"
readonly KEY_URL="https://raw.githubusercontent.com/Nymarea/pkgpool/main/packages/nymarea-keyring/nymarea.gpg"
readonly REPOSITORY_NAME="nymarea-stable"
readonly RELEASE_SERVER='https://github.com/Nymarea/pkgpool/releases/download/$repo-$arch'
readonly REPOSITORY_CONFIG="/etc/pacman.d/nymarea-stable.conf"
readonly PACMAN_CONFIG="/etc/pacman.conf"
readonly SIGNATURE_POLICY="PackageRequired DatabaseRequired TrustedOnly"

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

if (( EUID != 0 )); then
  command -v sudo >/dev/null 2>&1 || die "run as root or install sudo"
  exec sudo -- bash "$0" "$@"
fi

[[ -x "$(command -v pacman || true)" ]] || die "pacman is required; this installer supports Arch Linux and pacman-based systems"
[[ -f "$PACMAN_CONFIG" && ! -L "$PACMAN_CONFIG" ]] || die "expected a regular, non-symlink pacman configuration at $PACMAN_CONFIG"

missing=()
for command_name in curl gpg awk grep diff install mktemp; do
  command -v "$command_name" >/dev/null 2>&1 || missing+=("$command_name")
done

if (( ${#missing[@]} > 0 )); then
  printf 'Installing required bootstrap packages (curl and gnupg) with a normal system upgrade...\n'
  pacman -Syu --needed --noconfirm curl gnupg
fi

for command_name in curl gpg awk grep diff install mktemp pacman-key; do
  command -v "$command_name" >/dev/null 2>&1 || die "required command not found after dependency installation: $command_name"
done

tmp_dir="$(mktemp -d)"
config_tmp=""
pacman_tmp=""
cleanup() {
  [[ -z "$config_tmp" ]] || rm -f -- "$config_tmp"
  [[ -z "$pacman_tmp" ]] || rm -f -- "$pacman_tmp"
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

if [[ -L "$REPOSITORY_CONFIG" ]]; then
  die "$REPOSITORY_CONFIG is a symlink; refusing to overwrite it"
fi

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

# Import and locally trust only after the downloaded key matches the pinned
# primary fingerprint. Never relax pacman's package/database signature policy.
pacman-key --add "$key_file"
pacman-key --lsign-key "$KEY_FINGERPRINT"

install -d -m 755 "$(dirname -- "$REPOSITORY_CONFIG")"
if [[ ! -e "$REPOSITORY_CONFIG" ]]; then
  config_tmp="$(mktemp "$(dirname -- "$REPOSITORY_CONFIG")/.nymarea-stable.conf.XXXXXX")"
  install -m 644 "$tmp_dir/repository.conf" "$config_tmp"
  mv -f -- "$config_tmp" "$REPOSITORY_CONFIG"
  config_tmp=""
fi

if ! grep -Fqx "$include_line" "$PACMAN_CONFIG"; then
  pacman_tmp="$(mktemp "$(dirname -- "$PACMAN_CONFIG")/.pacman.conf.XXXXXX")"
  cat "$PACMAN_CONFIG" >"$pacman_tmp"
  {
    printf '\n# Nymarea Stable package repository\n'
    printf '%s\n' "$include_line"
  } >>"$pacman_tmp"
  chmod --reference="$PACMAN_CONFIG" "$pacman_tmp"
  chown --reference="$PACMAN_CONFIG" "$pacman_tmp"
  mv -f -- "$pacman_tmp" "$PACMAN_CONFIG"
  pacman_tmp=""
fi

printf 'Configured %s with mandatory package and database signatures.\n' "$REPOSITORY_NAME"
printf 'Synchronizing repositories and installing nymarea-keyring...\n'
pacman -Syu --needed nymarea-keyring
