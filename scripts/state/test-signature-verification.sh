#!/usr/bin/env bash
# Exercise repository database and package signature verification with a test key.
set -Eeuo pipefail
ROOT_DIR="$(cd -- "$(dirname -- "$0")/../.." && pwd -P)"
readonly ROOT_DIR
REPOSITORY="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" repository.name)"
ARCHITECTURE="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" repository.architecture)"
AHRIMAN_UID="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" ahriman.uid)"
AHRIMAN_GID="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" ahriman.gid)"
readonly REPOSITORY ARCHITECTURE AHRIMAN_UID AHRIMAN_GID
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
command -v gpg >/dev/null 2>&1 || die "gpg is required"

tmp="$(mktemp -d /tmp/pkgpool-signature-verification.XXXXXX)"
trap 'rm -rf -- "$tmp"' EXIT
chmod 755 "$tmp"
export GNUPGHOME="$tmp/gnupg"
mkdir -m 700 "$GNUPGHOME"
gpg --batch --passphrase '' --quick-generate-key 'pkgpool verifier test' ed25519 sign 1d >/dev/null 2>&1
fingerprint="$(gpg --batch --with-colons --list-keys | awk -F: '$1 == "fpr" { print $10; exit }')"
[[ "$fingerprint" =~ ^[A-F0-9]{40}$ ]] || die "could not obtain temporary test-key fingerprint"

export PKGPOOL_REPOSITORY="$REPOSITORY"
export PKGPOOL_ARCHITECTURE="$ARCHITECTURE"
export PKGPOOL_STATE_ROOT="$tmp/state"
repository_dir="$PKGPOOL_STATE_ROOT/repository/$PKGPOOL_REPOSITORY/$PKGPOOL_ARCHITECTURE"
mkdir -p "$repository_dir"
printf 'synthetic pacman repository database\n' > "$repository_dir/$PKGPOOL_REPOSITORY.db.tar.gz"
ln -s "$PKGPOOL_REPOSITORY.db.tar.gz" "$repository_dir/$PKGPOOL_REPOSITORY.db"
gpg --batch --local-user "$fingerprint" --detach-sign "$repository_dir/$PKGPOOL_REPOSITORY.db"
printf 'synthetic package archive\n' > "$repository_dir/example-1-1-any.pkg.tar.zst"
gpg --batch --local-user "$fingerprint" --detach-sign "$repository_dir/example-1-1-any.pkg.tar.zst"

bash "$ROOT_DIR/scripts/verify-repository-signatures.sh"
printf 'Repository signature verification test passed.\n'
