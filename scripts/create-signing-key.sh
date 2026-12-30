#!/usr/bin/env bash
# Create a dedicated, unencrypted GPG signing key and Pacman keyring assets.
set -Eeuo pipefail

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

command -v gpg >/dev/null 2>&1 || die "GnuPG is required"
command -v awk >/dev/null 2>&1 || die "awk is required"

readonly OUTPUT_DIR="${1:-$HOME/.local/share/nymarea/pkgpool-signing}"
readonly KEY_UID="${PKGPOOL_GPG_UID:-Nymarea Package Repository}"

[[ -n "$OUTPUT_DIR" && "$OUTPUT_DIR" != "/" ]] || die "unsafe output directory"
[[ ! -e "$OUTPUT_DIR" ]] || die "output directory already exists; choose a new path: $OUTPUT_DIR"

umask 077
mkdir -p "$OUTPUT_DIR/gnupg" "$OUTPUT_DIR/keyring"
chmod 0700 "$OUTPUT_DIR" "$OUTPUT_DIR/gnupg"
export GNUPGHOME="$OUTPUT_DIR/gnupg"

printf 'Generating a dedicated Ed25519 signing key for: %s\n' "$KEY_UID"
printf 'The key is intentionally unencrypted because Ahriman 2.24.0 requires an unprotected key.\n'

gpg --batch --pinentry-mode loopback --passphrase '' \
  --quick-generate-key "$KEY_UID" ed25519 sign 2y

fingerprint="$(gpg --batch --with-colons --list-secret-keys |
  awk -F: '$1 == "fpr" { print $10; exit }')"
[[ "$fingerprint" =~ ^[A-F0-9]{40}$ ]] || die "could not determine the full signing-key fingerprint"

# Keep the private key only in this user-owned, mode-0700 directory.
gpg --batch --armor --export-secret-keys "$fingerprint" > "$OUTPUT_DIR/private-key.asc"
gpg --batch --armor --export "$fingerprint" > "$OUTPUT_DIR/public-key.asc"

# Pacman's standard keyring package format.
gpg --batch --export "$fingerprint" > "$OUTPUT_DIR/keyring/nymarea.gpg"
printf '%s:6:\n' "$fingerprint" > "$OUTPUT_DIR/keyring/nymarea-trusted"
: > "$OUTPUT_DIR/keyring/nymarea-revoked"
printf '%s\n' "$fingerprint" > "$OUTPUT_DIR/fingerprint.txt"

chmod 0600 "$OUTPUT_DIR/private-key.asc"
chmod 0644 "$OUTPUT_DIR/public-key.asc" "$OUTPUT_DIR/fingerprint.txt" "$OUTPUT_DIR/keyring/nymarea.gpg" \
  "$OUTPUT_DIR/keyring/nymarea-trusted" "$OUTPUT_DIR/keyring/nymarea-revoked"

[[ -s "$OUTPUT_DIR/private-key.asc" && -s "$OUTPUT_DIR/public-key.asc" && -s "$OUTPUT_DIR/keyring/nymarea.gpg" ]] ||
  die "one or more exported key files are empty"

printf '\nSigning key created successfully.\n'
printf 'Fingerprint: %s\n' "$fingerprint"
printf 'Private key (never commit): %s\n' "$OUTPUT_DIR/private-key.asc"
printf 'Public key: %s\n' "$OUTPUT_DIR/public-key.asc"
printf 'Pacman keyring assets: %s/keyring/\n' "$OUTPUT_DIR"

cat <<EOF

Next steps:
  1. Back up the private key securely and keep the GNUPGHOME directory private.
  2. In GitHub Settings -> Secrets and variables -> Actions, create the repository secret
     named PKGPOOL_REPOSITORY_SIGNING_KEY and paste the complete contents of private-key.asc.
     The trusted Build workflow passes it only to the reusable publisher. Never paste the key into chat/logs.
  3. Update config/pkgpool.toml [signing].public_key_fingerprint to this fingerprint,
     then review and publish that change through the normal protected PR workflow.
     No GitHub Actions variable is required for the public fingerprint.
  4. Copy only the public key and keyring assets into the reviewed nymarea-keyring package.
EOF
