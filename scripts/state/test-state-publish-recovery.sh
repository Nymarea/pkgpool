#!/usr/bin/env bash
# Verify a published State snapshot is reused after a failed :main promotion.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/../.." && pwd -P)"
readonly ROOT_DIR
REPOSITORY="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" repository.name)"
ARCHITECTURE="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" repository.architecture)"
AHRIMAN_UID="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" ahriman.uid)"
AHRIMAN_GID="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" ahriman.gid)"
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
for command_name in bash jq tar du df python3; do
  command -v "$command_name" >/dev/null 2>&1 || die "$command_name is required"
done
(( EUID == 0 )) || die "this test must run as root"

tmp="$(mktemp -d /tmp/pkgpool-state-publish-recovery.XXXXXX)"
cleanup() { rm -rf -- "$tmp"; }
trap cleanup EXIT

state="$tmp/state"
fake_bin="$tmp/bin"
mkdir -p "$state/archive/packages" "$state/archive/repos" \
  "$state/repository/$REPOSITORY/$ARCHITECTURE" \
  "$state/.config/ahriman/pacman.conf.d" "$fake_bin"
printf 'synthetic Ahriman database\n' > "$state/ahriman.db"
chown -R "$AHRIMAN_UID:$AHRIMAN_GID" "$state"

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
printf '%s %s\n' "$command_name" "$*" >> "$PKGPOOL_TEST_DOCKER_LOG"
case "$command_name" in
  pull)
    if [[ "${PKGPOOL_TEST_PULL_ERROR:-}" != "" ]]; then
      printf '%s\n' "$PKGPOOL_TEST_PULL_ERROR" >&2
      exit 1
    fi
    if [[ "${PKGPOOL_TEST_SNAPSHOT_EXISTS:-false}" == "true" ]]; then
      exit 0
    fi
    printf 'manifest unknown: manifest not found\n' >&2
    exit 1
    ;;
  create)
    printf 'recovery-container\n'
    ;;
  cp)
    cp "$PKGPOOL_TEST_RECOVERED_MANIFEST" "$2"
    ;;
  push)
    if [[ "$1" == ghcr.io/example/pkgpool-state:main &&
          "${PKGPOOL_TEST_FAIL_MAIN_PUSH:-false}" == "true" ]]; then
      printf 'simulated :main registry push failure\n' >&2
      exit 1
    fi
    exit 0
    ;;
  rm|tag|image)
    exit 0
    ;;
  build)
    cat >/dev/null
    ;;
  *)
    printf 'unexpected Docker command: %s\n' "$command_name" >&2
    exit 90
    ;;
esac
DOCKER
chmod 755 "$fake_bin/sudo" "$fake_bin/docker"

export PATH="$fake_bin:$PATH"
export PKGPOOL_CONFIG_FILE="$ROOT_DIR/config/pkgpool.toml"
export PKGPOOL_STATE_IMAGE=ghcr.io/example/pkgpool-state
export PKGPOOL_STATE_TAG=snapshot-12345
export PKGPOOL_STATE_STAGE=published
export PKGPOOL_STATE_DIR="$state"
export PKGPOOL_SOURCE_COMMIT=0123456789abcdef0123456789abcdef01234567
PKGPOOL_AHRIMAN_VERSION="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" ahriman.version)"
PKGPOOL_AHRIMAN_IMAGE_DIGEST="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" ahriman.image_digest)"
export PKGPOOL_AHRIMAN_VERSION PKGPOOL_AHRIMAN_IMAGE_DIGEST
export PKGPOOL_WORKFLOW_RUN_ID=12345
export PKGPOOL_WORKFLOW_RUN_ATTEMPT=1
export PKGPOOL_UPDATE_MAIN=true
export PKGPOOL_TEST_DOCKER_LOG="$tmp/docker.log"
export RUNNER_TEMP="$tmp"

write_manifest() {
  local attempt="$1"
  jq -n \
    --arg version "$PKGPOOL_AHRIMAN_VERSION" \
    --arg digest "$PKGPOOL_AHRIMAN_IMAGE_DIGEST" \
    --arg commit "$PKGPOOL_SOURCE_COMMIT" \
    --arg run_id "$PKGPOOL_WORKFLOW_RUN_ID" \
    --arg attempt "$attempt" \
    --arg repository "$REPOSITORY" \
    --arg architecture "$ARCHITECTURE" \
    '{schema_version: 2, kind: "state", ahriman_version: $version,
      ahriman_image_digest: $digest, repository_root: "/var/lib/ahriman",
      source_commit: $commit, workflow_run_id: $run_id,
      workflow_run_attempt: $attempt, stage: "published",
      repositories: [{name: $repository, architecture: $architecture}]}' \
    > "$tmp/recovered-manifest.json"
  export PKGPOOL_TEST_RECOVERED_MANIFEST="$tmp/recovered-manifest.json"
}

# Simulate the real partial-promotion failure: the immutable run snapshot
# reaches GHCR, but the mutable :main push fails.
export PKGPOOL_TEST_SNAPSHOT_EXISTS=false
export PKGPOOL_TEST_FAIL_MAIN_PUSH=true
write_manifest 1
if bash "$ROOT_DIR/scripts/state/publish.sh" >/dev/null 2>&1; then
  die "simulated :main push failure was ignored"
fi
grep -Fq 'push ghcr.io/example/pkgpool-state:snapshot-12345' "$PKGPOOL_TEST_DOCKER_LOG" ||
  die "the run-scoped State snapshot was not pushed before :main"
grep -Fq 'push ghcr.io/example/pkgpool-state:main' "$PKGPOOL_TEST_DOCKER_LOG" ||
  die "the initial :main push was not attempted"
grep -Fq 'build ' "$PKGPOOL_TEST_DOCKER_LOG" ||
  die "the first publication did not build the run-scoped snapshot"

# A retry must reuse the already-pushed snapshot and retry only :main.
: > "$PKGPOOL_TEST_DOCKER_LOG"
export PKGPOOL_TEST_SNAPSHOT_EXISTS=true
export PKGPOOL_TEST_FAIL_MAIN_PUSH=false
bash "$ROOT_DIR/scripts/state/publish.sh"
grep -Fq 'tag ghcr.io/example/pkgpool-state:snapshot-12345 ghcr.io/example/pkgpool-state:main' "$PKGPOOL_TEST_DOCKER_LOG" ||
  die "verified snapshot was not tagged as :main"
grep -Fq 'push ghcr.io/example/pkgpool-state:main' "$PKGPOOL_TEST_DOCKER_LOG" ||
  die "State :main was not pushed during recovery"
if grep -Fq 'build ' "$PKGPOOL_TEST_DOCKER_LOG"; then
  die "State image was rebuilt even though the run snapshot already existed"
fi

# A snapshot from another attempt must never advance :main.
: > "$PKGPOOL_TEST_DOCKER_LOG"
write_manifest 2
if bash "$ROOT_DIR/scripts/state/publish.sh" >/dev/null 2>&1; then
  die "snapshot from another producer attempt was accepted"
fi
if grep -Eq '^(tag|push) ' "$PKGPOOL_TEST_DOCKER_LOG"; then
  die "mismatched snapshot was tagged or pushed"
fi

# An authentication/network failure is not the same as a missing manifest.
# The publisher must fail closed rather than silently rebuilding a new image.
: > "$PKGPOOL_TEST_DOCKER_LOG"
export PKGPOOL_TEST_SNAPSHOT_EXISTS=false
export PKGPOOL_TEST_PULL_ERROR='denied: registry authentication failed'
if bash "$ROOT_DIR/scripts/state/publish.sh" >/dev/null 2>&1; then
  die "registry authentication failure was treated as a missing snapshot"
fi
if grep -Eq '^(build|tag|push) ' "$PKGPOOL_TEST_DOCKER_LOG"; then
  die "publisher continued after an ambiguous registry pull failure"
fi

printf 'State publication recovery test passed: partial promotion resumes from the exact snapshot; mismatched and ambiguous registry states fail closed.\n'
