#!/usr/bin/env bash
# Validate the public pacman keyring payload and its owner-trust metadata.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
readonly ROOT_DIR
readonly KEYRING_DIR="$ROOT_DIR/packages/nymarea-keyring/keyrings"

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

command -v gpg >/dev/null 2>&1 || die "gpg is required (install gnupg)"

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

secret_listing="$(gpg --batch --homedir "$tmp_home" --with-colons --list-secret-keys 2>/dev/null || true)"
if grep -q '^sec:' <<<"$secret_listing"; then
  die "secret key material must never be included in the pacman keyring"
fi

while IFS=: read -r fingerprint trust_level extra; do
  [[ "$fingerprint" =~ ^[A-F0-9]{40}$ ]] || die "invalid fingerprint in nymarea-trusted"
  [[ "$trust_level" =~ ^[1-6]$ && -z "${extra:-}" ]] || die "invalid owner-trust record in nymarea-trusted"
  printf '%s\n' "$fingerprint"
done <"$KEYRING_DIR/nymarea-trusted" | sort -u >"$tmp_trusted"

[[ -s "$tmp_trusted" ]] || die "nymarea-trusted must contain at least one owner-trust record"
if ! diff -u "$tmp_public" "$tmp_trusted"; then
  die "nymarea-trusted fingerprints must exactly match the primary keys in nymarea.gpg"
fi

while IFS= read -r revoked; do
  [[ -z "$revoked" ]] && continue
  [[ "$revoked" =~ ^[A-Fa-f0-9]{8,40}$ ]] || die "invalid key ID in nymarea-revoked: $revoked"
done <"$KEYRING_DIR/nymarea-revoked"

printf 'Nymarea public keyring assets are internally consistent.\n'
