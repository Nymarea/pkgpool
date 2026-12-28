#!/usr/bin/env bash
# Verify the build runner can use State owned by the Ahriman container identity.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/../.." && pwd -P)"
readonly ROOT_DIR
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

command -v setpriv >/dev/null 2>&1 || die "setpriv is required"
command -v chown >/dev/null 2>&1 || die "chown is required"
command -v stat >/dev/null 2>&1 || die "stat is required"

tmp="$(mktemp -d /tmp/pkgpool-state-access.XXXXXX)"
cleanup() { rm -rf -- "$tmp"; }
trap cleanup EXIT
chmod 755 "$tmp"

state_dir="$tmp/state"
fake_bin="$tmp/bin"
mkdir -p "$state_dir" "$fake_bin"
printf 'synthetic-ahriman-db\\n' > "$state_dir/ahriman.db"
chown 643:643 "$state_dir" "$state_dir/ahriman.db"
chmod 755 "$state_dir"

cat > "$fake_bin/docker" <<'DOCKER'
#!/usr/bin/env bash
set -Eeuo pipefail
case "${1:-}" in
  run|image) exit 0 ;;
  *)
    printf 'unexpected docker command in State access test: %s\n' "${1:-}" >&2
    exit 1
    ;;
esac
DOCKER
chmod 755 "$fake_bin/docker"

[[ "$(stat -c '%u:%g' "$state_dir")" == "643:643" ]] || die "test State directory ownership setup failed"
if setpriv --reuid=1000 --regid=1000 --clear-groups test -w "$state_dir"; then
  die "test State directory unexpectedly writable by the runner identity"
fi

setpriv --reuid=1000 --regid=1000 --clear-groups \
  env \
    PATH="$fake_bin:$PATH" \
    PKGPOOL_STATE_DIR="$state_dir" \
    PKGPOOL_CONFIG_FILE="$ROOT_DIR/config/ahriman/pkgpool-build.ini.example" \
    PKGPOOL_AHRIMAN_IMAGE="ghcr.io/arcan1s/ahriman:test" \
    PKGPOOL_REPOSITORY="nymarea-stable" \
    PKGPOOL_ARCHITECTURE="x86_64" \
  bash "$ROOT_DIR/scripts/build-repository.sh" nymarea-keyring

printf 'Ahriman State access test passed: non-owner runner accepted UID/GID 643:643 State without requiring runner write access.\n'
