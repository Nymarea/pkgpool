#!/usr/bin/env bash
# Test candidate artifact round-trip, ownership preservation, and traversal rejection.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/../.." && pwd -P)"
readonly ROOT_DIR
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
(( EUID == 0 )) || die "this test must run as root to verify numeric ownership"
for command_name in python3 tar stat; do
  command -v "$command_name" >/dev/null 2>&1 || die "$command_name is required"
done

tmp="$(mktemp -d /tmp/pkgpool-candidate-artifact.XXXXXX)"
cleanup() { rm -rf -- "$tmp"; }
trap cleanup EXIT
source="$tmp/source"
restored="$tmp/restored"
mkdir -p "$source/archive/packages" "$source/repository/nymarea-stable/x86_64" "$source/chroot/root/usr"
printf 'database\n' > "$source/ahriman.db"
printf 'package\n' > "$source/archive/packages/pkg.pkg.tar.zst"
ln -s ../../../archive/packages/pkg.pkg.tar.zst \
  "$source/repository/nymarea-stable/x86_64/pkg.pkg.tar.zst"
ln -s /usr/bin "$source/chroot/root/usr/bin"
chown -R 643:643 "$source"
archive="$tmp/candidate.tar"
tar --numeric-owner --xattrs --acls --selinux -cpf "$archive" -C "$source" .

python3 "$ROOT_DIR/scripts/state/extract-candidate-artifact.py" "$archive" "$restored"
[[ "$(cat "$restored/ahriman.db")" == database ]] || die "database content changed"
[[ "$(stat -c '%u:%g' "$restored/ahriman.db")" == 643:643 ]] || die "numeric ownership was not preserved"
[[ -L "$restored/repository/nymarea-stable/x86_64/pkg.pkg.tar.zst" ]] ||
  die "repository package symlink was not preserved"
[[ "$(readlink "$restored/chroot/root/usr/bin")" == /usr/bin ]] ||
  die "chroot absolute symlink was not preserved"
[[ "$(realpath -e "$restored/repository/nymarea-stable/x86_64/pkg.pkg.tar.zst")" == \
   "$restored/archive/packages/pkg.pkg.tar.zst" ]] || die "repository symlink target changed"

# A path-traversal member must be rejected before extraction.
python3 - "$tmp/malicious.tar" <<'PY'
import io, sys, tarfile
with tarfile.open(sys.argv[1], "w") as archive:
    member = tarfile.TarInfo("../outside")
    payload = b"must-not-be-written"
    member.size = len(payload)
    archive.addfile(member, io.BytesIO(payload))
PY
if python3 "$ROOT_DIR/scripts/state/extract-candidate-artifact.py" \
    "$tmp/malicious.tar" "$tmp/rejected" >/dev/null 2>&1; then
  die "path traversal archive was accepted"
fi
[[ ! -e "$tmp/outside" ]] || die "malicious archive wrote outside extraction root"

printf 'Candidate artifact test passed: State data, ownership, symlinks, and traversal rejection verified.\n'
