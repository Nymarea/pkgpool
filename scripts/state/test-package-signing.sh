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
printf 'synthetic repository database\n' > "$repository_dir/nymarea-stable.db"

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
printf 'stale database signature\n' > "$repository_dir/nymarea-stable.db.sig"
chmod 0444 "$repository_dir/nymarea-stable.db.sig"

setpriv --reuid="$signing_uid" --regid="$signing_gid" --clear-groups \
  env GNUPGHOME="$gnupg_home" \
    PKGPOOL_REPOSITORY=nymarea-stable \
    PKGPOOL_ARCHITECTURE=x86_64 \
    PKGPOOL_GPG_KEY="$fingerprint" \
    PKGPOOL_STATE_ROOT="$state_root" \
    bash "$ROOT_DIR/scripts/sign-package-archives.sh"

package_names=("$keyring" "$bootc" "$legacy")
package_files=("$keyring_package" "$bootc_package" "$legacy_package")
for index in "${!package_names[@]}"; do
  name="${package_names[$index]}"
  package_file="${package_files[$index]}"
  signature="$package_file.sig"
  [[ -s "$signature" ]] || die "canonical archive signature is missing: $signature"
  GNUPGHOME="$gnupg_home" gpg --batch --verify "$signature" "$package_file" >/dev/null 2>&1 ||
    die "canonical archive signature is invalid: $name"
  [[ -L "$repository_dir/$name.sig" ]] || die "repository signature must remain a symlink: $name"
  [[ "$(realpath -e -- "$repository_dir/$name.sig")" == "$signature" ]] ||
    die "repository signature symlink has the wrong target: $name"
  [[ "$(stat -c '%u' "$signature")" == "$signing_uid" ]] ||
    die "signature was not atomically replaced by the Ahriman owner: $name"
done

setpriv --reuid="$signing_uid" --regid="$signing_gid" --clear-groups \
  env GNUPGHOME="$gnupg_home" \
    PKGPOOL_REPOSITORY=nymarea-stable \
    PKGPOOL_ARCHITECTURE=x86_64 \
    PKGPOOL_STATE_ROOT="$state_root" \
    bash "$ROOT_DIR/scripts/verify-repository-signatures.sh"

database_signature="$repository_dir/nymarea-stable.db.sig"
[[ -s "$database_signature" ]] || die "repository database signature is missing"
GNUPGHOME="$gnupg_home" gpg --batch --verify "$database_signature" "$repository_dir/nymarea-stable.db" >/dev/null 2>&1 ||
  die "repository database signature is invalid"
[[ "$(stat -c '%u' "$database_signature")" == "$signing_uid" ]] ||
  die "database signature was not atomically replaced by the Ahriman owner"

leftovers="$(find "$state_root" \( -name '.pkgpool-signature.*' -o -name '.pkgpool-link.*' \) -print -quit)"
[[ -z "$leftovers" ]] || die "temporary signer artifact remains: $leftovers"
printf 'Package signing test passed: canonical archive signatures, repository symlinks, legacy migration, and root-owned files verified.\n'
