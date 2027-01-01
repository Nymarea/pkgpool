#!/usr/bin/env bash
# Exercise the real State publisher with mocked Docker and verify its tar context.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/../.." && pwd -P)"
readonly ROOT_DIR
# shellcheck source=scripts/lib/pkgpool-config.sh
source "$ROOT_DIR/scripts/lib/pkgpool-config.sh"
REPOSITORY="$(pkgpool_repository)"
ARCHITECTURE="$(pkgpool_architecture)"
AHRIMAN_UID="$(pkgpool_ahriman_uid)"
AHRIMAN_GID="$(pkgpool_ahriman_gid)"
readonly REPOSITORY ARCHITECTURE AHRIMAN_UID AHRIMAN_GID
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

for command_name in jq tar df du find grep awk; do
  command -v "$command_name" >/dev/null 2>&1 || die "$command_name is required"
done

tmp="$(mktemp -d /tmp/pkgpool-state-context.XXXXXX)"
cleanup() { rm -rf -- "$tmp"; }
trap cleanup EXIT

state_dir="$tmp/state"
fake_bin="$tmp/bin"
mkdir -p \
  "$state_dir/archive/packages" \
  "$state_dir/archive/repos" \
  "$state_dir/repository/$REPOSITORY/$ARCHITECTURE" \
  "$state_dir/.config/ahriman/pacman.conf.d" \
  "$state_dir/chroot" "$state_dir/cache" "$state_dir/pacman" \
  "$fake_bin"
printf 'synthetic-state-db\\n' > "$state_dir/ahriman.db"
chown -R "$AHRIMAN_UID:$AHRIMAN_GID" "$state_dir"

cat > "$fake_bin/sudo" <<'SUDO'
#!/usr/bin/env bash
set -Eeuo pipefail
if [[ "${1:-}" == install ]]; then
  shift
  args=()
  while (($#)); do
    case "$1" in
      -o|-g|-m) shift 2 ;;
      *) args+=("$1"); shift ;;
    esac
  done
  exec install "${args[@]}"
fi
exec "$@"
SUDO

cat > "$fake_bin/docker" <<'DOCKER'
#!/usr/bin/env bash
set -Eeuo pipefail
command_name="${1:-}"
shift || true
case "$command_name" in
  build)
    cat > "$PKGPOOL_TEST_CONTEXT_TAR"
    tar -tf "$PKGPOOL_TEST_CONTEXT_TAR" > "$PKGPOOL_TEST_CONTEXT_LIST"
    grep -Fxq 'Dockerfile' "$PKGPOOL_TEST_CONTEXT_LIST" || {
      echo "State context is missing Dockerfile" >&2
      exit 1
    }
    grep -Fxq 'metadata/manifest.json' "$PKGPOOL_TEST_CONTEXT_LIST" || {
      echo "State context is missing metadata/manifest.json" >&2
      exit 1
    }
    if grep -Eq '(^|/)(chroot|cache|pacman)(/|$)' "$PKGPOOL_TEST_CONTEXT_LIST"; then
      echo "Disposable Cache leaked into Repository State OCI context" >&2
      exit 1
    fi
    if grep -Fxq 'manifest.json' "$PKGPOOL_TEST_CONTEXT_LIST"; then
      echo "State manifest must not be placed at the context root" >&2
      exit 1
    fi
    ;;
  push|tag|image)
    ;;
  *)
    printf 'unexpected docker command in State context test: %s\n' "$command_name" >&2
    exit 1
    ;;
esac
DOCKER
chmod 755 "$fake_bin/sudo" "$fake_bin/docker"

export PATH="$fake_bin:$PATH"
export PKGPOOL_TEST_CONTEXT_TAR="$tmp/state-context.tar"
export PKGPOOL_TEST_CONTEXT_LIST="$tmp/state-context.list"
export PKGPOOL_STATE_IMAGE=ghcr.io/example/pkgpool-state
export PKGPOOL_STATE_TAG=context-test
export PKGPOOL_STATE_DIR="$state_dir"
export PKGPOOL_SOURCE_COMMIT=0000000000000000000000000000000000000000
PKGPOOL_AHRIMAN_VERSION="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" ahriman.version)"
PKGPOOL_AHRIMAN_IMAGE_DIGEST="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" ahriman.image_digest)"
export PKGPOOL_AHRIMAN_VERSION PKGPOOL_AHRIMAN_IMAGE_DIGEST
export PKGPOOL_REPOSITORY="$REPOSITORY"
export PKGPOOL_ARCHITECTURE="$ARCHITECTURE"
export PKGPOOL_STATE_STAGE=initialized
export PKGPOOL_UPDATE_MAIN=false
export RUNNER_TEMP="$tmp"

bash "$ROOT_DIR/scripts/state/publish.sh"

printf 'Repository State OCI context test passed: Dockerfile and metadata/manifest.json are present at their expected paths.\n'
