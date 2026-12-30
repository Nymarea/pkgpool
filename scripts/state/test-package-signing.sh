#!/usr/bin/env bash
# Test the Ahriman archive/repository symlink layout and stale signature repair.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/../.." && pwd -P)"
readonly ROOT_DIR
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
for command_name in gpg setpriv chown realpath; do
  command -v "$command_name" >/dev/null 2>&1 || die "$command_name is required"
done
(( EUID == 0 )) || die "this test must run as root to simulate root-owned signatures"

tmp="$(mktemp -d /tmp/pkgpool-package-signing.XXXXXX)"
cleanup() { rm -rf -- "$tmp"; }
trap cleanup EXIT
chmod 755 "$tmp"

gnupg_home="$tmp/gnupg"
state_root="$tmp/state"
repository_dir="$state_root/repository/nymarea-stable/x86_64"
archive_dir="$state_root/archive/packages"
keyring_archive_dir="$archive_dir/n/nymarea-keyring"
bootc_archive_dir="$archive_dir/b/bootc"
legacy_archive_dir="$archive_dir/l/legacy"
signing_uid=643
signing_gid=643
mkdir -p "$gnupg_home" "$repository_dir" "$keyring_archive_dir" "$bootc_archive_dir" "$legacy_archive_dir"
chmod 700 "$gnupg_home"

GNUPGHOME="$gnupg_home" gpg --batch --passphrase '' \
  --quick-generate-key 'pkgpool CI signing test' ed25519 sign 1d >/dev/null 2>&1
fingerprint="$(GNUPGHOME="$gnupg_home" gpg --batch --with-colons --list-keys |
  awk -F: '$1 == "fpr" { print $10; exit }')"
[[ "$fingerprint" =~ ^[A-F0-9]{40}$ ]] || die "could not obtain temporary test-key fingerprint"

keyring='nymarea-keyring-2026.12.28-1-any.pkg.tar.zst'
bootc='bootc-1.17.7-1-x86_64.pkg.tar.zst'
legacy='legacy-1-1-x86_64.pkg.tar.zst'
keyring_package="$keyring_archive_dir/$keyring"
bootc_package="$bootc_archive_dir/$bootc"
legacy_package="$legacy_archive_dir/$legacy"
printf 'synthetic archive: %s\n' "$keyring" > "$keyring_package"
printf 'synthetic archive: %s\n' "$bootc" > "$bootc_package"
printf 'synthetic archive: %s\n' "$legacy" > "$legacy_package"
ln -s "../../../archive/packages/n/nymarea-keyring/$keyring" "$repository_dir/$keyring"
ln -s "../../../archive/packages/b/bootc/$bootc" "$repository_dir/$bootc"
ln -s "../../../archive/packages/l/legacy/$legacy" "$repository_dir/$legacy"
printf 'synthetic repository database\n' > "$repository_dir/nymarea-stable.db.tar.gz"
ln -s nymarea-stable.db.tar.gz "$repository_dir/nymarea-stable.db"

# A previous release left a root-owned signature in archive/packages/, with
# Ahriman exposing it through a matching repository symlink.
chown -R "$signing_uid:$signing_gid" "$state_root" "$gnupg_home"
printf 'stale archive signature\n' > "$keyring_package.sig"
chmod 0444 "$keyring_package.sig"
ln -s "../../../archive/packages/n/nymarea-keyring/$keyring.sig" "$repository_dir/$keyring.sig"

# Simulate the broken intermediate signer: a regular .sig file was placed in
# repository/ rather than preserving Ahriman's canonical archive symlink.
printf 'legacy misplaced signature\n' > "$repository_dir/$legacy.sig"
chmod 0444 "$repository_dir/$legacy.sig"

# The database signature can also be stale and root-owned.
printf 'stale legacy database signature\n' > "$repository_dir/nymarea-stable.db.sig"
printf 'stale archive database signature\n' > "$repository_dir/nymarea-stable.db.tar.gz.sig"
chmod 0444 "$repository_dir/nymarea-stable.db.sig" "$repository_dir/nymarea-stable.db.tar.gz.sig"

database_signature="$repository_dir/nymarea-stable.db.sig"
archive_database_signature="$repository_dir/nymarea-stable.db.tar.gz.sig"

# The Nymarea helper must leave both legacy and native database signatures
# untouched; the publisher removes them before invoking Ahriman's repo-sign.
[[ -f "$database_signature" && "$(cat "$database_signature")" == "stale legacy database signature" ]] ||
  die "Nymarea package signer unexpectedly changed the legacy database signature"
[[ -f "$archive_database_signature" && "$(cat "$archive_database_signature")" == "stale archive database signature" ]] ||
  die "Nymarea package signer unexpectedly changed the Ahriman database signature"

setpriv --reuid="$signing_uid" --regid="$signing_gid" --clear-groups \
  env GNUPGHOME="$gnupg_home" \
    PKGPOOL_REPOSITORY=nymarea-stable \
    PKGPOOL_ARCHITECTURE=x86_64 \
    PKGPOOL_GPG_KEY="$fingerprint" \
    PKGPOOL_STATE_ROOT="$state_root" \
    bash "$ROOT_DIR/scripts/sign-package-archives.sh"

# Ahriman 2.24.0 signs the repository database through GPG. The publisher
# first removes the old signature because Ahriman's GPG wrapper has no --yes.
rm -f -- "$database_signature" "$archive_database_signature"
setpriv --reuid="$signing_uid" --regid="$signing_gid" --clear-groups \
  env GNUPGHOME="$gnupg_home" \
    gpg --batch --local-user "$fingerprint" --detach-sign "$repository_dir/nymarea-stable.db.tar.gz"

[[ -s "$archive_database_signature" ]] || die "Ahriman-style repository archive signature is missing"
ln -s nymarea-stable.db.tar.gz.sig "$database_signature"
[[ -L "$database_signature" ]] || die "canonical pacman database signature symlink is missing"
[[ "$(realpath -e -- "$database_signature")" == "$archive_database_signature" ]] ||
  die "canonical pacman database signature symlink has the wrong target"
setpriv --reuid="$signing_uid" --regid="$signing_gid" --clear-groups \
  env GNUPGHOME="$gnupg_home" \
    PKGPOOL_REPOSITORY=nymarea-stable \
    PKGPOOL_ARCHITECTURE=x86_64 \
    PKGPOOL_STATE_ROOT="$state_root" \
    bash "$ROOT_DIR/scripts/verify-repository-signatures.sh"

GNUPGHOME="$gnupg_home" gpg --batch --verify "$archive_database_signature" "$repository_dir/nymarea-stable.db.tar.gz" >/dev/null 2>&1 ||
  die "repository database signature is invalid"
[[ "$(stat -c '%u' "$archive_database_signature")" == "$signing_uid" ]] ||
  die "database signature was not created by the Ahriman owner"

leftovers="$(find "$state_root" \( -name '.pkgpool-signature.*' -o -name '.pkgpool-link.*' \) -print -quit)"
[[ -z "$leftovers" ]] || die "temporary signer artifact remains: $leftovers"
printf 'Package signing test passed: canonical archive signatures, repository symlinks, legacy migration, and root-owned files verified.\n'
