#!/usr/bin/env bash
# Test candidate artifact round-trip, ownership preservation, and traversal rejection.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/../.." && pwd -P)"
readonly ROOT_DIR
# shellcheck source=scripts/lib/pkgpool-config.sh
source "$ROOT_DIR/scripts/lib/pkgpool-config.sh"
PKGPOOL_TOML_CONFIG_PATH="$(pkgpool_toml_config_path)"
REPOSITORY="$(pkgpool_repository)"
ARCHITECTURE="$(pkgpool_architecture)"
AHRIMAN_UID="$(pkgpool_ahriman_uid)"
AHRIMAN_GID="$(pkgpool_ahriman_gid)"
readonly PKGPOOL_TOML_CONFIG_PATH REPOSITORY ARCHITECTURE AHRIMAN_UID AHRIMAN_GID
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
(( EUID == 0 )) || die "this test must run as root to verify numeric ownership"
for command_name in python3 tar stat; do
  command -v "$command_name" >/dev/null 2>&1 || die "$command_name is required"
done

tmp="$(mktemp -d /tmp/pkgpool-candidate-artifact.XXXXXX)"
cleanup() { rm -rf -- "$tmp"; }
trap cleanup EXIT
source="$tmp/source"
restored_dir="$tmp/restored"
mkdir -p "$restored_dir"
repository_dir="$source/repository/$REPOSITORY/$ARCHITECTURE"
queue_dir="$source/packages/$REPOSITORY/$ARCHITECTURE"
mkdir -p "$source/archive/packages/p/pkg" "$source/archive/repos" "$repository_dir" "$source/.config/ahriman/pacman.conf.d" "$source/chroot/root/usr" "$source/cache" "$source/pacman" "$queue_dir"
printf 'database\n' > "$source/ahriman.db"
printf 'package\n' > "$source/archive/packages/p/pkg/pkg.pkg.tar.zst"
ln -s ../../../archive/packages/p/pkg/pkg.pkg.tar.zst \
  "$repository_dir/pkg.pkg.tar.zst"
printf 'repository database\n' > "$repository_dir/$REPOSITORY.db.tar.gz"
printf 'repository files\n' > "$repository_dir/$REPOSITORY.files.tar.gz"
printf 'database signature\n' > "$repository_dir/$REPOSITORY.db.tar.gz.sig"
printf 'old database\n' > "$repository_dir/$REPOSITORY.db.tar.gz.old"
ln -s $REPOSITORY.db.tar.gz "$repository_dir/nymarea-stable.db"
ln -s $REPOSITORY.files.tar.gz "$repository_dir/nymarea-stable.files"
ln -s $REPOSITORY.db.tar.gz.sig "$repository_dir/nymarea-stable.db.sig"
ln -s /usr/bin "$source/chroot/root/usr/bin"
chown -R "$AHRIMAN_UID:$AHRIMAN_GID" "$source"
python3 "$ROOT_DIR/scripts/state/validate-state-tree.py" --include-cache --permissions --config "$PKGPOOL_TOML_CONFIG_PATH" "$source"
# Empty Ahriman staging directories are normal and must not be confused with
# queued package payloads.
printf 'queued package\n' > "$queue_dir/pending.pkg.tar.zst"
if python3 "$ROOT_DIR/scripts/state/validate-state-tree.py" --include-cache --config "$PKGPOOL_TOML_CONFIG_PATH" "$source" >/dev/null 2>&1; then
  die "State validator accepted leftover Ahriman package staging data"
fi
rm -f "$queue_dir/pending.pkg.tar.zst"
readonly_state="$tmp/readonly-state"
mkdir -p "$readonly_state"
cp -a "$source/." "$readonly_state/"
chmod 444 "$readonly_state/ahriman.db"
if python3 "$ROOT_DIR/scripts/state/validate-state-tree.py" --include-cache --permissions --config "$PKGPOOL_TOML_CONFIG_PATH" "$readonly_state" >/dev/null 2>&1; then
  die "State validator accepted a non-writable SQLite database"
fi
if python3 "$ROOT_DIR/scripts/state/validate-state-tree.py" --config "$PKGPOOL_TOML_CONFIG_PATH" "$source" >/dev/null 2>&1; then
  die "authoritative State validator accepted embedded Cache roots"
fi
unexpected="$tmp/unexpected"
mkdir -p "$unexpected"
cp -a "$source/." "$unexpected/"
printf 'not an Ahriman repository asset\n' > "$unexpected/repository/$REPOSITORY/$ARCHITECTURE/unexpected.txt"
if python3 "$ROOT_DIR/scripts/state/validate-state-tree.py" --include-cache --config "$PKGPOOL_TOML_CONFIG_PATH" "$unexpected" >/dev/null 2>&1; then
  die "State validator accepted an unexpected repository asset"
fi
archive="$tmp/candidate.tar"
# Match the production candidate envelope exactly: disposable Ahriman
# packages/<repository>/<architecture> staging is never transferred.
tar --numeric-owner --xattrs --acls --selinux -cpf "$archive" -C "$source" \
  ahriman.db archive repository .config chroot cache pacman

python3 "$ROOT_DIR/scripts/state/extract-candidate-artifact.py" --config "$PKGPOOL_TOML_CONFIG_PATH" "$archive" "$restored_dir"
[[ "$(cat "$restored_dir/ahriman.db")" == database ]] || die "database content changed"
[[ "$(stat -c '%u:%g' "$restored_dir/ahriman.db")" == "$AHRIMAN_UID:$AHRIMAN_GID" ]] || die "numeric ownership was not preserved"
[[ ! -e "$restored_dir/packages" && ! -L "$restored_dir/packages" ]] ||
  die "transient Ahriman package staging tree leaked into candidate artifact"
[[ -L "$restored_dir/repository/$REPOSITORY/$ARCHITECTURE/pkg.pkg.tar.zst" ]] ||
  die "repository package symlink was not preserved"
[[ "$(readlink "$restored_dir/chroot/root/usr/bin")" == /usr/bin ]] ||
  die "chroot absolute symlink was not preserved"
[[ "$(realpath -e "$restored_dir/repository/$REPOSITORY/$ARCHITECTURE/pkg.pkg.tar.zst")" == \
   "$restored_dir/archive/packages/p/pkg/pkg.pkg.tar.zst" ]] || die "repository symlink target changed"
[[ "$(readlink "$restored_dir/repository/$REPOSITORY/$ARCHITECTURE/nymarea-stable.db")" == "$REPOSITORY.db.tar.gz" ]] || die "database alias changed"
[[ "$(readlink "$restored_dir/repository/$REPOSITORY/$ARCHITECTURE/nymarea-stable.files")" == "$REPOSITORY.files.tar.gz" ]] || die "files alias changed"

# A repository link may not redirect to another State path even when the
# target remains inside the extraction root.
REPOSITORY="$REPOSITORY" ARCHITECTURE="$ARCHITECTURE" python3 - "$tmp/invalid-link.tar" <<'PY'
import io, os, sys, tarfile
repo_root = f"repository/{os.environ['REPOSITORY']}"
repo_dir = f"{repo_root}/{os.environ['ARCHITECTURE']}"
with tarfile.open(sys.argv[1], "w") as archive:
    for name, kind in ((".", tarfile.DIRTYPE), ("ahriman.db", tarfile.REGTYPE),
                       ("archive", tarfile.DIRTYPE), ("archive/packages", tarfile.DIRTYPE),
                       ("archive/repos", tarfile.DIRTYPE), ("repository", tarfile.DIRTYPE),
                       (repo_root, tarfile.DIRTYPE), (repo_dir, tarfile.DIRTYPE),
                       (".config", tarfile.DIRTYPE), (".config/ahriman", tarfile.DIRTYPE),
                       (".config/ahriman/pacman.conf.d", tarfile.DIRTYPE),
                       ("chroot", tarfile.DIRTYPE), ("cache", tarfile.DIRTYPE), ("pacman", tarfile.DIRTYPE)):
        member = tarfile.TarInfo(name)
        member.type = kind
        if name == "ahriman.db":
            payload = b"db"
            member.size = len(payload)
            archive.addfile(member, io.BytesIO(payload))
        else:
            archive.addfile(member)
    link = tarfile.TarInfo(f"{repo_dir}/escape")
    link.type = tarfile.SYMTYPE
    link.linkname = "../../../.config/ahriman"
    archive.addfile(link)
PY
if python3 "$ROOT_DIR/scripts/state/extract-candidate-artifact.py" \
    --config "$PKGPOOL_TOML_CONFIG_PATH" "$tmp/invalid-link.tar" "$tmp/invalid-link" >/dev/null 2>&1; then
  die "non-canonical repository symlink was accepted"
fi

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
    --config "$PKGPOOL_TOML_CONFIG_PATH" "$tmp/malicious.tar" "$tmp/rejected" >/dev/null 2>&1; then
  die "path traversal archive was accepted"
fi
[[ ! -e "$tmp/outside" ]] || die "malicious archive wrote outside extraction root"

printf 'Candidate artifact test passed: State data, ownership, symlinks, and traversal rejection verified.\n'
