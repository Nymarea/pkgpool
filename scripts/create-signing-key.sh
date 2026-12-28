#!/usr/bin/env bash
# Create a dedicated, unencrypted GPG signing key and Pacman keyring assets.
set -Eeuo pipefail

die() { printf 'error: %s\\n' "$*" >&2; exit 1; }

command -v gpg >/dev/null 2>&1 || die "GnuPG is required"
command -v awk >/dev/null 2>&1 || die "awk is required"

readonly OUTPUT_DIR="${1:-$HOME/.local/share/pkgpool-signing}"
readonly KEY_UID="${PKGPOOL_GPG_UID:-Package Repository Signing Key}"
readonly TARGET_REPOSITORY="${PKGPOOL_GITHUB_REPOSITORY:-${GITHUB_REPOSITORY:-Nymarea/pkgpool}}"

[[ -n "$OUTPUT_DIR" && "$OUTPUT_DIR" != "/" ]] || die "unsafe output directory"
[[ "$TARGET_REPOSITORY" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] ||
  die "PKGPOOL_GITHUB_REPOSITORY must be in owner/repository form"
[[ ! -e "$OUTPUT_DIR" ]] || die "output directory already exists; choose a new path: $OUTPUT_DIR"

umask 077
mkdir -p "$OUTPUT_DIR/gnupg" "$OUTPUT_DIR/keyring"
chmod 0700 "$OUTPUT_DIR" "$OUTPUT_DIR/gnupg"
export GNUPGHOME="$OUTPUT_DIR/gnupg"

printf 'Generating a dedicated Ed25519 signing key for: %s\\n' "$KEY_UID"
printf 'The key is intentionally unencrypted because Ahriman 2.24.0 requires an unprotected key.\\n'

gpg --batch --pinentry-mode loopback --passphrase '' \\
  --quick-generate-key "$KEY_UID" ed25519 sign 2y

fingerprint="$(gpg --batch --with-colons --list-secret-keys |
  awk -F: '$1 == "fpr" { print $10; exit }')"
[[ "$fingerprint" =~ ^[A-F0-9]{40}$ ]] || die "could not determine the full signing-key fingerprint"

gpg --batch --armor --export-secret-keys "$fingerprint" > "$OUTPUT_DIR/private-key.asc"
gpg --batch --armor --export "$fingerprint" > "$OUTPUT_DIR/public-key.asc"

gpg --batch --export "$fingerprint" > "$OUTPUT_DIR/keyring/nymarea.gpg"
printf '%s:6:\\n' "$fingerprint" > "$OUTPUT_DIR/keyring/nymarea-trusted"
: > "$OUTPUT_DIR/keyring/nymarea-revoked"
printf '%s\\n' "$fingerprint" > "$OUTPUT_DIR/fingerprint.txt"

chmod 0600 "$OUTPUT_DIR/private-key.asc"
chmod 0644 "$OUTPUT_DIR/public-key.asc" "$OUTPUT_DIR/fingerprint.txt" "$OUTPUT_DIR/keyring/nymarea.gpg" \\
  "$OUTPUT_DIR/keyring/nymarea-trusted" "$OUTPUT_DIR/keyring/nymarea-revoked"

[[ -s "$OUTPUT_DIR/private-key.asc" && -s "$OUTPUT_DIR/public-key.asc" && -s "$OUTPUT_DIR/keyring/nymarea.gpg" ]] ||
  die "one or more exported key files are empty"

printf '\\nSigning key created successfully.\\n'
printf 'Fingerprint: %s\\n' "$fingerprint"
printf 'Private key (never commit): %s\\n' "$OUTPUT_DIR/private-key.asc"
printf 'Public key: %s\\n' "$OUTPUT_DIR/public-key.asc"
printf 'Pacman keyring assets: %s/keyring/\\n' "$OUTPUT_DIR"

cat <<EOF

Next steps:
  1. Back up the private key securely and keep the GNUPGHOME directory private.
  2. Set the GitHub Actions secret:
     gh secret set PKGPOOL_GPG_PRIVATE_KEY --repo $TARGET_REPOSITORY < "$OUTPUT_DIR/private-key.asc"
  3. Set the repository variable:
     gh variable set PKGPOOL_GPG_KEY --repo $TARGET_REPOSITORY --body "$fingerprint"
  4. Copy only the public key and keyring assets into your reviewed keyring package.
  5. Never commit private-key.asc or the gnupg/ directory.
EOF
