#!/usr/bin/env bash
# Ensure State restore never overlays stale or symlinked destination paths.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/../.." && pwd -P)"
readonly ROOT_DIR
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

for command_name in bash find stat; do
  command -v "$command_name" >/dev/null 2>&1 || die "$command_name is required"
done

tmp="$(mktemp -d /tmp/pkgpool-state-pull.XXXXXX)"
cleanup() { rm -rf -- "$tmp"; }
trap cleanup EXIT

fake_bin="$tmp/bin"
mkdir -p "$fake_bin"
cat > "$fake_bin/docker" <<'DOCKER'
#!/usr/bin/env bash
set -Eeuo pipefail
printf '%s\n' "$*" >> "$PKGPOOL_TEST_DOCKER_LOG"
case "${1:-}" in
  pull)
    printf 'Error response from daemon: manifest unknown\n' >&2
    exit 1
    ;;
  *)
    printf 'unexpected Docker command: %s\n' "$*" >&2
    exit 90
    ;;
esac
DOCKER
cat > "$fake_bin/sudo" <<'SUDO'
#!/usr/bin/env bash
set -Eeuo pipefail
exec "$@"
SUDO
chmod 755 "$fake_bin/docker" "$fake_bin/sudo"

export PATH="$fake_bin:$PATH"
export PKGPOOL_TEST_DOCKER_LOG="$tmp/docker.log"
export PKGPOOL_STATE_IMAGE=ghcr.io/example/pkgpool-state
export PKGPOOL_STATE_TAG=main
export PKGPOOL_STATE_MANIFEST="$tmp/state-manifest.json"
export PKGPOOL_ALLOW_MISSING_STATE=true
export PKGPOOL_CONFIG_FILE="$ROOT_DIR/config/pkgpool.toml"

# A non-empty destination must fail before Docker is contacted or its contents
# are modified. This protects against mixing old files with a new image.
state_dir="$tmp/non-empty-state"
mkdir -p "$state_dir"
printf 'keep-this-data\n' > "$state_dir/sentinel"
export PKGPOOL_STATE_DIR="$state_dir"
if bash "$ROOT_DIR/scripts/state/pull.sh" >/dev/null 2>&1; then
  die "non-empty State destination was accepted"
fi
[[ "$(cat "$state_dir/sentinel")" == keep-this-data ]] || die "existing State data was modified"
[[ ! -e "$PKGPOOL_TEST_DOCKER_LOG" ]] || die "Docker was contacted before destination validation"

# An empty destination remains valid for first-time initialization when the
# canonical State image does not exist yet.
state_dir="$tmp/empty-state"
mkdir -p "$state_dir"
export PKGPOOL_STATE_DIR="$state_dir"
bash "$ROOT_DIR/scripts/state/pull.sh" >/dev/null
[[ -d "$state_dir" ]] || die "empty State destination was not retained"
[[ ! -e "$PKGPOOL_STATE_MANIFEST" ]] || die "missing State image unexpectedly produced a manifest"
grep -Fxq "pull ghcr.io/example/pkgpool-state:main" "$PKGPOOL_TEST_DOCKER_LOG" || die "expected canonical State pull was not attempted"

# A symlinked destination must not redirect extraction into an unrelated tree.
target_dir="$tmp/redirect-target"
mkdir -p "$target_dir"
ln -s "$target_dir" "$tmp/symlink-state"
export PKGPOOL_STATE_DIR="$tmp/symlink-state"
if bash "$ROOT_DIR/scripts/state/pull.sh" >/dev/null 2>&1; then
  die "symlinked State destination was accepted"
fi
[[ "$(wc -l < "$PKGPOOL_TEST_DOCKER_LOG")" -eq 1 ]] || die "symlink destination reached Docker"

printf 'State pull safety test passed: non-empty and symlinked destinations are rejected; empty initialization remains supported.\n'
