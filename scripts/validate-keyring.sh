#!/usr/bin/env bash
# Validate the public pacman keyring payload and its owner-trust metadata.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
readonly ROOT_DIR
readonly DEFAULT_KEYRING_DIR="$ROOT_DIR/packages/nymarea-keyring"

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

if (( $# == 0 )); then
  KEYRING_DIR="$DEFAULT_KEYRING_DIR"
elif (( $# == 2 )) && [[ "$1" == "--keyring-dir" ]]; then
  KEYRING_DIR="$2"
else
  die "usage: $0 [--keyring-dir PATH]"
fi
readonly KEYRING_DIR

command -v gpg >/dev/null 2>&1 || die "gpg is required (install gnupg)"
command -v python3 >/dev/null 2>&1 || die "Python 3 is required"
EXPECTED_FINGERPRINT="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" signing.public_key_fingerprint)" \
  || die "cannot read the configured signing fingerprint"
[[ "$EXPECTED_FINGERPRINT" =~ ^[A-F0-9]{40}$ ]] || die "configured signing fingerprint is invalid"

for file in nymarea.gpg nymarea-trusted nymarea-revoked; do
  [[ -f "$KEYRING_DIR/$file" ]] || die "missing keyring asset: $KEYRING_DIR/$file"
done

tmp_home="$(mktemp -d)"
tmp_public="$(mktemp)"
tmp_trusted="$(mktemp)"
cleanup() {
  rm -rf -- "$tmp_home"
  rm -f -- "$tmp_public" "$tmp_trusted"
}
trap cleanup EXIT
chmod 700 "$tmp_home"

gpg --batch --homedir "$tmp_home" --import "$KEYRING_DIR/nymarea.gpg" >/dev/null 2>&1 \
  || die "nymarea.gpg is not a valid importable OpenPGP keyring"

gpg --batch --homedir "$tmp_home" --with-colons --list-keys |
  awk -F: '
    $1 == "pub" { want_fingerprint = 1; next }
    $1 == "sub" { want_fingerprint = 0; next }
    $1 == "fpr" && want_fingerprint { print toupper($10); want_fingerprint = 0 }
  ' | sort -u >"$tmp_public"

[[ -s "$tmp_public" ]] || die "nymarea.gpg contains no primary public keys"
grep -Fxq "$EXPECTED_FINGERPRINT" "$tmp_public" \
  || die "configured signing fingerprint is not present as a primary public key in nymarea.gpg"

secret_listing="$(gpg --batch --homedir "$tmp_home" --with-colons --list-secret-keys 2>/dev/null || true)"
if grep -q '^sec:' <<<"$secret_listing"; then
  die "secret key material must never be included in the pacman keyring"
fi

declare -A seen_trusted=()
while IFS=: read -r fingerprint trust_level extra; do
  [[ "$fingerprint" =~ ^[A-F0-9]{40}$ ]] || die "invalid fingerprint in nymarea-trusted"
  [[ "$trust_level" == "6" && -z "${extra:-}" ]] ||
    die "owner-trust records must use GnuPG ultimate trust (6)"
  [[ -z "${seen_trusted[$fingerprint]:-}" ]] || die "duplicate owner-trust fingerprint: $fingerprint"
  seen_trusted[$fingerprint]=1
  printf '%s\n' "$fingerprint"
done <"$KEYRING_DIR/nymarea-trusted" | sort >"$tmp_trusted"

[[ -s "$tmp_trusted" ]] || die "nymarea-trusted must contain at least one owner-trust record"
grep -Fxq "$EXPECTED_FINGERPRINT" "$tmp_trusted" \
  || die "configured signing fingerprint is not present in nymarea-trusted"
if ! diff -u "$tmp_public" "$tmp_trusted"; then
  die "nymarea-trusted fingerprints must exactly match the primary keys in nymarea.gpg"
fi

while IFS= read -r revoked; do
  [[ -z "$revoked" ]] && continue
  [[ "$revoked" =~ ^[A-Fa-f0-9]{8,40}$ ]] || die "invalid key ID in nymarea-revoked: $revoked"
done <"$KEYRING_DIR/nymarea-revoked"

printf 'Public keyring, owner-trust records, and configured signing fingerprint are consistent.\n'
