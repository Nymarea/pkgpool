#!/usr/bin/env bash
# Validate the repository signing secret without exposing it or publishing anything.
set -Eeuo pipefail

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

: "${PKGPOOL_RELEASE_SIGNING_KEY:?PKGPOOL_RELEASE_SIGNING_KEY was not passed to the signing preflight}"

[[ "$PKGPOOL_RELEASE_SIGNING_KEY" == *"-----BEGIN PGP PRIVATE KEY BLOCK-----"* ]] ||
  die "PKGPOOL_RELEASE_SIGNING_KEY must contain the complete ASCII-armored private key."
[[ "$PKGPOOL_RELEASE_SIGNING_KEY" == *"-----END PGP PRIVATE KEY BLOCK-----"* ]] ||
  die "PKGPOOL_RELEASE_SIGNING_KEY is missing its ASCII armor end marker."

ROOT_DIR="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
readonly ROOT_DIR
fingerprint="$(python "$ROOT_DIR/scripts/pkgpool-config.py" signing.public_key_fingerprint)"
[[ "$fingerprint" =~ ^[A-F0-9]{40}$ ]] ||
  die "config/pkgpool.toml signing.public_key_fingerprint must be a full uppercase 40-character fingerprint."

command -v gpg >/dev/null 2>&1 || die "GnuPG is unavailable."
command -v awk >/dev/null 2>&1 || die "awk is unavailable."

umask 077
gnupg_home="$(mktemp -d "${RUNNER_TEMP:-/tmp}/pkgpool-signing-preflight.XXXXXX")"
readonly gnupg_home
chmod 0700 "$gnupg_home"
cleanup() {
  rm -rf -- "$gnupg_home"
}
trap cleanup EXIT

printf '%s\n' "$PKGPOOL_RELEASE_SIGNING_KEY" |
  gpg --homedir "$gnupg_home" --batch --import >/dev/null 2>&1 ||
  die "PKGPOOL_RELEASE_SIGNING_KEY could not be imported by GnuPG."

secret_fingerprint="$(
  gpg --homedir "$gnupg_home" --batch --with-colons --list-secret-keys "$fingerprint" |
    awk -F: '$1 == "fpr" { print $10; exit }'
)"
[[ "$secret_fingerprint" == "$fingerprint" ]] ||
  die "The private signing key does not match config/pkgpool.toml signing.public_key_fingerprint."

printf 'Nymarea pkgpool signing preflight\n' > "$gnupg_home/probe.txt"
gpg --homedir "$gnupg_home" --batch --yes --pinentry-mode error \
  --local-user "$fingerprint" --detach-sign \
  --output "$gnupg_home/probe.txt.sig" "$gnupg_home/probe.txt" >/dev/null 2>&1 ||
  die "The private key is not usable for non-interactive signing; it may be passphrase-protected or lack signing capability."

gpg --homedir "$gnupg_home" --batch --verify \
  "$gnupg_home/probe.txt.sig" "$gnupg_home/probe.txt" >/dev/null 2>&1 ||
  die "The temporary signing preflight signature did not verify."

printf 'Signing preflight passed: secret is present, matches the configured fingerprint, and signs non-interactively.\n'
