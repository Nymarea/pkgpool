#!/usr/bin/env bash
# Generate a temporary test key and exercise package archive signing end to end.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/../.." && pwd -P)"
readonly ROOT_DIR
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

command -v gpg >/dev/null 2>&1 || die "gpg is required"
command -v setpriv >/dev/null 2>&1 || die "setpriv is required"

tmp="$(mktemp -d /tmp/pkgpool-package-signing.XXXXXX)"
cleanup() { rm -rf -- "$tmp"; }
trap cleanup EXIT
chmod 755 "$tmp"

gnupg_home="$tmp/gnupg"
state_root="$tmp/state"
repository_dir="$state_root/repository/nymarea-stable/x86_64"
archive_dir="$state_root/archive/packages"
mkdir -p "$gnupg_home" "$repository_dir" "$archive_dir"
chmod 700 "$gnupg_home"

GNUPGHOME="$gnupg_home" gpg --batch --passphrase '' \
  --quick-generate-key 'pkgpool CI signing test' ed25519 sign 1d >/dev/null 2>&1
fingerprint="$(GNUPGHOME="$gnupg_home" gpg --batch --with-colons --list-keys |
  awk -F: '$1 == "fpr" { print $10; exit }')"
[[ "$fingerprint" =~ ^[A-F0-9]{40}$ ]] || die "could not obtain temporary test-key fingerprint"

package="$archive_dir/nymarea-keyring-2026.12.28-1-any.pkg.tar.zst"
printf 'synthetic package archive for signature test\n' > "$package"
mkdir -p "$state_root/repository/nymarea-stable/x86_64"
printf 'synthetic repository database\n' > "$state_root/repository/nymarea-stable/x86_64/nymarea-stable.db"
package_name="$(basename -- "$package")"
ln -s "../../../archive/packages/$package_name" "$repository_dir/$package_name"

GNUPGHOME="$gnupg_home" \
PKGPOOL_REPOSITORY=nymarea-stable \
PKGPOOL_ARCHITECTURE=x86_64 \
PKGPOOL_GPG_KEY="$fingerprint" \
PKGPOOL_STATE_ROOT="$state_root" \
  bash "$ROOT_DIR/scripts/sign-package-archives.sh"

database_signature="$repository_dir/nymarea-stable.db.sig"
[[ -s "$database_signature" ]] || die "repository database signature was not created"
GNUPGHOME="$gnupg_home" gpg --batch --verify "$database_signature" "$repository_dir/nymarea-stable.db" >/dev/null 2>&1 \
  || die "repository database signature verification failed"

signature="$repository_dir/$(basename -- "$package").sig"
[[ -s "$signature" ]] || die "package signature was not created"
GNUPGHOME="$gnupg_home" gpg --batch --verify "$signature" "$repository_dir/$(basename -- "$package")" >/dev/null 2>&1 \
  || die "package signature verification failed"

printf 'Package signing test passed: a package symlink was signed and verified using its absolute repository path.\n'
