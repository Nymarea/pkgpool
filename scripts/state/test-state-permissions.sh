#!/usr/bin/env bash
# Verify pull.sh restores a writable SQLite database for the configured Ahriman identity.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/../.." && pwd -P)"
readonly ROOT_DIR
REPOSITORY="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" repository.name)"
ARCHITECTURE="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" repository.architecture)"
AHRIMAN_UID="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" ahriman.uid)"
AHRIMAN_GID="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" ahriman.gid)"
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

for command_name in chown chmod stat cp setpriv python3; do
  command -v "$command_name" >/dev/null 2>&1 || die "$command_name is required"
done

tmp="$(mktemp -d /tmp/pkgpool-state-permissions.XXXXXX)"
cleanup() { rm -rf -- "$tmp"; }
trap cleanup EXIT
chmod 755 "$tmp"

source_state="$tmp/source-state"
restored_state="$tmp/restored-state"
source_manifest="$tmp/source-manifest.json"
manifest_out="$tmp/restored-manifest.json"
fake_bin="$tmp/bin"
mkdir -p \
  "$source_state/archive/packages/d/demo" \
  "$source_state/archive/repos" \
  "$source_state/repository/$REPOSITORY/$ARCHITECTURE" \
  "$source_state/.config/ahriman/pacman.conf.d" \
  "$restored_state" "$fake_bin"
printf 'synthetic-sqlite-database\n' > "$source_state/ahriman.db"
printf '{"schema_version":2,"kind":"state"}\n' > "$source_manifest"
chown -R "$AHRIMAN_UID:$AHRIMAN_GID" "$source_state"
chmod 555 "$source_state" "$source_state/archive" "$source_state/archive/packages" \
  "$source_state/archive/packages/d" "$source_state/archive/packages/d/demo" "$source_state/archive/repos" \
  "$source_state/repository" "$source_state/repository/$REPOSITORY" "$source_state/repository/$REPOSITORY/$ARCHITECTURE"
chmod 444 "$source_state/ahriman.db"

cat > "$fake_bin/sudo" <<'SUDO'
#!/usr/bin/env bash
set -Eeuo pipefail
exec "$@"
SUDO

cat > "$fake_bin/docker" <<'DOCKER'
#!/usr/bin/env bash
set -Eeuo pipefail
command_name="${1:-}"
shift || true
case "$command_name" in
  pull)
    printf 'synthetic State image pulled\n'
    ;;
  create)
    printf 'state-test-container\n'
    ;;
  cp)
    [[ "${1:-}" == -a ]] || { echo "docker cp must preserve ownership" >&2; exit 1; }
    shift
    source_path="$1"
    destination_path="$2"
    case "$source_path" in
      state-test-container:/var/lib/ahriman/.)
        cp -a "$PKGPOOL_TEST_SOURCE_STATE/." "$destination_path/"
        ;;
      state-test-container:/metadata/manifest.json)
        cp "$PKGPOOL_TEST_SOURCE_MANIFEST" "$destination_path"
        ;;
      *)
        printf 'unexpected docker cp source: %s\n' "$source_path" >&2
        exit 1
        ;;
    esac
    ;;
  rm|image)
    ;;
  *)
    printf 'unexpected docker command: %s\n' "$command_name" >&2
    exit 1
    ;;
esac
DOCKER
chmod 755 "$fake_bin/sudo" "$fake_bin/docker"

export PATH="$fake_bin:$PATH"
export PKGPOOL_TEST_SOURCE_STATE="$source_state"
export PKGPOOL_TEST_SOURCE_MANIFEST="$source_manifest"
export PKGPOOL_STATE_IMAGE=ghcr.io/example/pkgpool-state
export PKGPOOL_STATE_TAG=main
export PKGPOOL_STATE_DIR="$restored_state"
export PKGPOOL_STATE_MANIFEST="$manifest_out"

bash "$ROOT_DIR/scripts/state/pull.sh"

[[ "$(stat -c '%u:%g' "$restored_state")" == "$AHRIMAN_UID:$AHRIMAN_GID" ]] || die "restored State root has incorrect ownership"
[[ "$(stat -c '%u:%g' "$restored_state/ahriman.db")" == "$AHRIMAN_UID:$AHRIMAN_GID" ]] || die "restored SQLite database has incorrect ownership"
for required_dir in \
  "$restored_state/archive" \
  "$restored_state/archive/packages" \
  "$restored_state/archive/packages/b" \
  "$restored_state/archive/packages/d/demo" \
  "$restored_state/archive/repos" \
  "$restored_state/repository" \
  "$restored_state/repository/$REPOSITORY" \
  "$restored_state/repository/$REPOSITORY/$ARCHITECTURE" \
  "$restored_state/.config" \
  "$restored_state/.config/ahriman" \
  "$restored_state/.config/ahriman/pacman.conf.d"; do
  [[ "$(stat -c '%u:%g' "$required_dir")" == "$AHRIMAN_UID:$AHRIMAN_GID" ]] || die "restored mutable directory has incorrect ownership: $required_dir"
  permissions="$(stat -c '%A' "$required_dir")"
  [[ "${permissions:1:3}" == "rwx" ]] || die "restored mutable directory lacks owner rwx permissions: $required_dir ($permissions)"
done
# Exercise the exact operation that previously failed during package signing:
# configured Ahriman identity must be able to create/rotate an entry in a nested archive dir.
setpriv --reuid="$AHRIMAN_UID" --regid="$AHRIMAN_GID" --clear-groups \
  touch "$restored_state/archive/packages/d/demo/.permission-regression" \
  "$restored_state/.config/ahriman/pacman.conf.d/.permission-regression"
root_permissions="$(stat -c '%A' "$restored_state")"
database_permissions="$(stat -c '%A' "$restored_state/ahriman.db")"
[[ "${root_permissions:1:3}" == "rwx" ]] || die "restored State root lacks owner rwx permissions: $root_permissions"
[[ "${database_permissions:1:2}" == "rw" ]] || die "restored SQLite database lacks owner read/write permissions: $database_permissions"
[[ -s "$manifest_out" ]] || die "State manifest was not restored"

# Exercise the shared State validator against a minimal canonical State tree.
# Unexpected direct .config children and incorrect generated-config ownership
# must fail closed.
validator_state="$tmp/validator-state"
mkdir -p \
  "$validator_state/archive/packages" \
  "$validator_state/archive/repos" \
  "$validator_state/repository/$REPOSITORY/$ARCHITECTURE" \
  "$validator_state/.config/ahriman/pacman.conf.d"
printf 'synthetic-sqlite-database\n' > "$validator_state/ahriman.db"
chown -R "$AHRIMAN_UID:$AHRIMAN_GID" "$validator_state"
python3 "$ROOT_DIR/scripts/state/validate-state-tree.py" --permissions "$validator_state" >/dev/null \
  || die "valid canonical State tree was rejected"

mkdir "$validator_state/.config/unexpected"
if python3 "$ROOT_DIR/scripts/state/validate-state-tree.py" "$validator_state" >/dev/null 2>&1; then
  die "State validator accepted an unexpected direct .config child"
fi
rmdir "$validator_state/.config/unexpected"

printf 'unexpected-config-owner\n' > "$validator_state/.config/ahriman/unexpected-owner"
chown 0:0 "$validator_state/.config/ahriman/unexpected-owner"
if python3 "$ROOT_DIR/scripts/state/validate-state-tree.py" --permissions "$validator_state" >/dev/null 2>&1; then
  die "State validator accepted generated config with incorrect ownership"
fi

printf 'State permission test passed: restore ownership, canonical .config inventory, and recursive generated-config ownership are enforced.\n'
