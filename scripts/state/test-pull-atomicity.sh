#!/usr/bin/env bash
# Verify failed State extraction leaves no partial destination and can be retried.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/../.." && pwd -P)"
readonly ROOT_DIR
REPOSITORY="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" repository.name)"
ARCHITECTURE="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" repository.architecture)"
AHRIMAN_UID="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" ahriman.uid)"
AHRIMAN_GID="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" ahriman.gid)"
readonly REPOSITORY ARCHITECTURE AHRIMAN_UID AHRIMAN_GID
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

for command_name in bash chown stat find grep; do
  command -v "$command_name" >/dev/null 2>&1 || die "$command_name is required"
done

tmp="$(mktemp -d /tmp/pkgpool-state-pull-atomicity.XXXXXX)"
cleanup() { rm -rf -- "$tmp"; }
trap cleanup EXIT

source_state="$tmp/source-state"
fake_bin="$tmp/bin"
state_dir="$tmp/restored-state"
manifest="$tmp/state-manifest.json"
mkdir -p \
  "$source_state/archive/packages" \
  "$source_state/archive/repos" \
  "$source_state/repository/$REPOSITORY/$ARCHITECTURE" \
  "$source_state/.config/ahriman/pacman.conf.d" \
  "$fake_bin"
printf 'synthetic database\n' > "$source_state/ahriman.db"
printf 'synthetic manifest\n' > "$tmp/source-manifest.json"
chown -R "$AHRIMAN_UID:$AHRIMAN_GID" "$source_state"

cat > "$fake_bin/sudo" <<'SUDO'
#!/usr/bin/env bash
set -Eeuo pipefail
printf '%s\\n' "$*" >> "$PKGPOOL_TEST_SUDO_LOG"
exec "$@"
SUDO

cat > "$fake_bin/docker" <<'DOCKER'
#!/usr/bin/env bash
set -Eeuo pipefail
printf '%s\n' "$*" >> "$PKGPOOL_TEST_DOCKER_LOG"
case "${1:-}" in
  pull)
    printf 'synthetic State image pulled\n'
    ;;
  create)
    printf 'state-test-container\n'
    ;;
  cp)
    shift
    [[ "${1:-}" == -a ]] || exit 90
    shift
    case "$1" in
      state-test-container:/var/lib/ahriman/.)
        [[ ! -e "$2" ]] || { printf "expected a fresh staging destination\\n" >&2; exit 92; }
        cp -a "$PKGPOOL_TEST_SOURCE_STATE/." "$2"
        if [[ "${PKGPOOL_TEST_FAIL_STATE_COPY:-false}" == true ]]; then
          printf 'simulated interrupted docker cp\n' >&2
          exit 42
        fi
        ;;
      state-test-container:/metadata/manifest.json)
        cp "$PKGPOOL_TEST_SOURCE_MANIFEST" "$2"
        ;;
      *)
        printf 'unexpected docker cp source: %s\n' "$1" >&2
        exit 91
        ;;
    esac
    ;;
  rm|image)
    ;;
  *)
    printf 'unexpected Docker command: %s\n' "$*" >&2
    exit 90
    ;;
esac
DOCKER
chmod 755 "$fake_bin/sudo" "$fake_bin/docker"

export PATH="$fake_bin:$PATH"
export PKGPOOL_CONFIG_FILE="$ROOT_DIR/config/pkgpool.toml"
export PKGPOOL_TEST_DOCKER_LOG="$tmp/docker.log"
export PKGPOOL_TEST_SUDO_LOG="$tmp/sudo.log"
export PKGPOOL_TEST_SOURCE_STATE="$source_state"
export PKGPOOL_TEST_SOURCE_MANIFEST="$tmp/source-manifest.json"
export PKGPOOL_STATE_IMAGE=ghcr.io/example/pkgpool-state
export PKGPOOL_STATE_TAG=main
export PKGPOOL_STATE_DIR="$state_dir"
export PKGPOOL_STATE_MANIFEST="$manifest"
export PKGPOOL_ALLOW_MISSING_STATE=false

# Simulate docker cp writing part of the tree and then failing.
export PKGPOOL_TEST_FAIL_STATE_COPY=true
if output="$(bash "$ROOT_DIR/scripts/state/pull.sh" 2>&1)"; then
  die "interrupted State extraction unexpectedly succeeded"
fi
[[ ! -e "$state_dir" ]] || die "failed extraction left a final State destination"
[[ ! -e "$manifest" ]] || die "failed extraction left a published State manifest"
leftover="$(find "$tmp" -maxdepth 1 -name '.pkgpool-state-restore.*' -print -quit)"
[[ -z "$leftover" ]] || die "failed extraction left a staging directory: $leftover"
grep -Fq 'simulated interrupted docker cp' <<<"$output" ||
  die "restore failed for an unexpected reason: $output"

# The same destination can be restored successfully on the next attempt.
export PKGPOOL_TEST_FAIL_STATE_COPY=false
bash "$ROOT_DIR/scripts/state/pull.sh"
[[ -s "$state_dir/ahriman.db" ]] || die "retry did not restore the Ahriman database"
[[ -s "$manifest" ]] || die "retry did not restore the State manifest"
grep -Fq "mv -T --" "$PKGPOOL_TEST_SUDO_LOG" || die "State directory promotion did not use privileged rename"
[[ "$(stat -c '%u:%g' "$state_dir")" == "$AHRIMAN_UID:$AHRIMAN_GID" ]] || die "restored State root has incorrect ownership"
[[ "$(stat -c '%u:%g' "$state_dir/ahriman.db")" == "$AHRIMAN_UID:$AHRIMAN_GID" ]] || die "restored database has incorrect ownership"

printf 'State pull atomicity test passed: partial extraction is discarded and the same destination can be retried.\n'
