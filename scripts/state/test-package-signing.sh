#!/usr/bin/env bash
# Exercise signing of repository symlinks and replacement of stale root-owned signatures.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/../.." && pwd -P)"
readonly ROOT_DIR
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

command -v gpg >/dev/null 2>&1 || die "gpg is required"
command -v setpriv >/dev/null 2>&1 || die "setpriv is required"
command -v chown >/dev/null 2>&1 || die "chown is required"
(( EUID == 0 )) || die "this test must run as root to simulate root-owned stale signatures"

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

package_name='nymarea-keyring-2026.12.28-1-any.pkg.tar.zst'
package="$archive_dir/$package_name"
printf 'synthetic package archive for signature test\n' > "$package"
printf 'synthetic repository database\n' > "$repository_dir/nymarea-stable.db"
ln -s "../../../archive/packages/$package_name" "$repository_dir/$package_name"

# Prepare the tree as Ahriman UID 643 would own it, then leave stale signatures
# owned by root and read-only. The signer must replace them without truncating.
signing_uid="$(id -u nobody)"
signing_gid="$(id -g nobody)"
chown -R "$signing_uid:$signing_gid" "$state_root" "$gnupg_home"
printf 'stale database signature\n' > "$repository_dir/nymarea-stable.db.sig"
printf 'stale package signature\n' > "$repository_dir/$package_name.sig"
chmod 0444 "$repository_dir/nymarea-stable.db.sig" "$repository_dir/$package_name.sig"

setpriv --reuid="$signing_uid" --regid="$signing_gid" --clear-groups \
  env GNUPGHOME="$gnupg_home" \
    PKGPOOL_REPOSITORY=nymarea-stable \
    PKGPOOL_ARCHITECTURE=x86_64 \
    PKGPOOL_GPG_KEY="$fingerprint" \
    PKGPOOL_STATE_ROOT="$state_root" \
    bash "$ROOT_DIR/scripts/sign-package-archives.sh"

database_signature="$repository_dir/nymarea-stable.db.sig"
[[ -s "$database_signature" ]] || die "repository database signature was not created"
GNUPGHOME="$gnupg_home" gpg --batch --verify "$database_signature" "$repository_dir/nymarea-stable.db" >/dev/null 2>&1 \
  || die "repository database signature verification failed"

package_signature="$repository_dir/$package_name.sig"
[[ -s "$package_signature" ]] || die "package signature was not created"
GNUPGHOME="$gnupg_home" gpg --batch --verify "$package_signature" "$repository_dir/$package_name" >/dev/null 2>&1 \
  || die "package signature verification failed"

[[ "$(stat -c '%u' "$database_signature")" == "$signing_uid" ]] ||
  die "database signature was not replaced by the unprivileged signer"
[[ "$(stat -c '%u' "$package_signature")" == "$signing_uid" ]] ||
  die "package signature was not replaced by the unprivileged signer"

printf 'Package signing test passed: symlinked archives and stale root-owned signatures are handled safely.\n'
