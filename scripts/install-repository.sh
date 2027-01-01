#!/usr/bin/env bash
# Standalone first-install bootstrap. Runtime settings come from the shared TOML
# file and the same validator used by the repository's other entrypoints.
# Only the bootstrap repository locator and independent signing-key trust pin
# remain here so the first download can be authenticated out of band.
set -Eeuo pipefail

readonly BOOTSTRAP_REPOSITORY="Nymarea/pkgpool"
readonly BOOTSTRAP_KEY_FINGERPRINT="4A27CE5E2C48FEDD643E7C3F5700D60C23B28F76"
readonly CONFIG_BASE_URL="https://raw.githubusercontent.com/$BOOTSTRAP_REPOSITORY/main"

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

if (( EUID != 0 )); then
  command -v sudo >/dev/null 2>&1 || die "run as root or install sudo"
  exec sudo -- bash "$0" "$@"
fi

command -v pacman >/dev/null 2>&1 || die "pacman is required; this installer supports Arch Linux and pacman-based systems"

missing=()
for command_name in curl gpg awk grep diff install mktemp python3; do
  command -v "$command_name" >/dev/null 2>&1 || missing+=("$command_name")
done

if (( ${#missing[@]} > 0 )); then
  printf 'Installing required bootstrap packages (curl, gnupg, and python)...\n'
  pacman -Syu --needed curl gnupg python
fi

for command_name in curl gpg awk grep diff install mktemp python3 pacman-key; do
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

config_file="$tmp_dir/pkgpool.toml"
config_cli="$tmp_dir/pkgpool-config.py"
config_module="$tmp_dir/pkgpool_config.py"
key_file="$tmp_dir/repository.gpg"

download_bootstrap_file() {
  curl --fail --location --silent --show-error \
    --proto '=https' --tlsv1.2 \
    --output "$1" "$2"
}

download_bootstrap_file "$config_file" "$CONFIG_BASE_URL/config/pkgpool.toml"
download_bootstrap_file "$config_cli" "$CONFIG_BASE_URL/scripts/pkgpool-config.py"
download_bootstrap_file "$config_module" "$CONFIG_BASE_URL/scripts/pkgpool_config.py"

config_value() {
  PYTHONPATH="$tmp_dir" python3 "$config_cli" --config "$config_file" "$1"
}

KEY_FINGERPRINT="$(config_value signing.public_key_fingerprint)"
[[ "$KEY_FINGERPRINT" == "$BOOTSTRAP_KEY_FINGERPRINT" ]] ||
  die "configured signing fingerprint does not match the independent bootstrap trust pin"
KEY_URL="$(config_value signing.public_key_url)"
REPOSITORY_NAME="$(config_value repository.name)"
ARCHITECTURE="$(config_value repository.architecture)"
RELEASE_TAG="$(config_value repository.release_tag)"
GITHUB_REPOSITORY="$(config_value github.repository)"
REPOSITORY_CONFIG="$(config_value client.repository_config_path)"
PACMAN_CONFIG="$(config_value client.pacman_config_path)"
SIGNATURE_POLICY="$(config_value client.signature_policy)"
KEYRING_PACKAGE="$(config_value client.keyring_package)"

[[ "$RELEASE_TAG" == "$REPOSITORY_NAME-$ARCHITECTURE" ]] ||
  die "configured Release tag does not match the repository/architecture URL scheme"
[[ -f "$PACMAN_CONFIG" && ! -L "$PACMAN_CONFIG" ]] ||
  die "expected a regular, non-symlink pacman configuration at $PACMAN_CONFIG"

RELEASE_SERVER="https://github.com/$GITHUB_REPOSITORY/releases/download/\$repo-\$arch"
include_line="Include = $REPOSITORY_CONFIG"

download_bootstrap_file "$key_file" "$KEY_URL"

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
# Generated from config/pkgpool.toml; do not edit independently.
[$REPOSITORY_NAME]
SigLevel = $SIGNATURE_POLICY
Server = $RELEASE_SERVER
EOF

if grep -Fqx "[$REPOSITORY_NAME]" "$PACMAN_CONFIG" &&
  ! grep -Fqx "$include_line" "$PACMAN_CONFIG"; then
  die "$PACMAN_CONFIG already contains a [$REPOSITORY_NAME] section; remove or migrate it before using this installer"
fi
if [[ -e "$REPOSITORY_CONFIG" ]] &&
  ! diff -q "$tmp_dir/repository.conf" "$REPOSITORY_CONFIG" >/dev/null; then
  die "$REPOSITORY_CONFIG already exists with different contents; review it manually"
fi

# Import and locally trust only after the downloaded key matches the
# independent bootstrap pin. Never relax pacman's signature policy.
pacman-key --add "$key_file"
pacman-key --lsign-key "$KEY_FINGERPRINT"

install -d -m 755 "$(dirname -- "$REPOSITORY_CONFIG")"
if [[ ! -e "$REPOSITORY_CONFIG" ]]; then
  config_tmp="$(mktemp "$(dirname -- "$REPOSITORY_CONFIG")/.pkgpool-repository.conf.XXXXXX")"
  install -m 644 "$tmp_dir/repository.conf" "$config_tmp"
  mv -f -- "$config_tmp" "$REPOSITORY_CONFIG"
  config_tmp=""
fi

if ! grep -Fqx "$include_line" "$PACMAN_CONFIG"; then
  pacman_tmp="$(mktemp "$(dirname -- "$PACMAN_CONFIG")/.pacman.conf.XXXXXX")"
  cat "$PACMAN_CONFIG" >"$pacman_tmp"
  {
    printf '\n# Nymarea package repository\n'
    printf '%s\n' "$include_line"
  } >>"$pacman_tmp"
  chmod --reference="$PACMAN_CONFIG" "$pacman_tmp"
  chown --reference="$PACMAN_CONFIG" "$pacman_tmp"
  mv -f -- "$pacman_tmp" "$PACMAN_CONFIG"
  pacman_tmp=""
fi

printf 'Configured %s with mandatory package and database signatures.\n' "$REPOSITORY_NAME"
printf 'Synchronizing repositories and installing %s...\n' "$KEYRING_PACKAGE"
pacman -Syu --needed "$KEYRING_PACKAGE"
