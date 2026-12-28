#!/usr/bin/env bash
# Verify pull.sh restores a writable SQLite database for Ahriman UID/GID 643.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/../.." && pwd -P)"
readonly ROOT_DIR
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

for command_name in setpriv chown chmod stat cp; do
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
mkdir -p "$source_state" "$restored_state" "$fake_bin"
printf 'synthetic-sqlite-database\n' > "$source_state/ahriman.db"
printf '{"schema_version":2,"kind":"state"}\n' > "$source_manifest"
chown 643:643 "$source_state" "$source_state/ahriman.db"
chmod 555 "$source_state"
chmod 444 "$source_state/ahriman.db"

cat > "$fake_bin/sudo" <<'SUDO'
#!/usr/bin/env bash
set -Eeuo pipefail
if [[ "${1:-}" == -u && "${2:-}" == '#643' ]]; then
  shift 2
  exec setpriv --reuid=643 --regid=643 --clear-groups "$@"
fi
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

[[ "$(stat -c '%u:%g' "$restored_state")" == "643:643" ]] || die "restored State root has incorrect ownership"
[[ "$(stat -c '%u:%g' "$restored_state/ahriman.db")" == "643:643" ]] || die "restored SQLite database has incorrect ownership"
setpriv --reuid=643 --regid=643 --clear-groups test -w "$restored_state" || die "Ahriman UID 643 cannot write to restored State root"
setpriv --reuid=643 --regid=643 --clear-groups test -w "$restored_state/ahriman.db" || die "Ahriman UID 643 cannot write to restored SQLite database"
[[ -s "$manifest_out" ]] || die "State manifest was not restored"

printf 'State permission test passed: root and SQLite database are writable by Ahriman UID/GID 643.\n'
