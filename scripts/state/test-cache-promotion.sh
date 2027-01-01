#!/usr/bin/env bash
# Verify Build Cache promotion is bound to the exact successful build run.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/../.." && pwd -P)"
readonly ROOT_DIR
REPOSITORY="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" repository.name)"
ARCHITECTURE="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" repository.architecture)"
readonly REPOSITORY ARCHITECTURE
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
for command_name in bash jq grep; do
  command -v "$command_name" >/dev/null 2>&1 || die "$command_name is required"
done

tmp="$(mktemp -d /tmp/pkgpool-cache-promotion.XXXXXX)"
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
    exit 0
    ;;
  create)
    printf 'fake-cache-container\n'
    ;;
  cp)
    cp "$PKGPOOL_TEST_MANIFEST" "$3"
    ;;
  rm|tag|push)
    exit 0
    ;;
  image)
    exit 0
    ;;
  *)
    printf 'unexpected Docker command: %s\n' "$*" >&2
    exit 90
    ;;
esac
DOCKER
chmod 755 "$fake_bin/docker"

export PATH="$fake_bin:$PATH"
export PKGPOOL_CONFIG_FILE="$ROOT_DIR/config/pkgpool.toml"
export PKGPOOL_TEST_DOCKER_LOG="$tmp/docker.log"
export PKGPOOL_CACHE_IMAGE=ghcr.io/example/pkgpool-build-cache
export PKGPOOL_CACHE_CANDIDATE_TAG=candidate-12345-2
export PKGPOOL_CACHE_SNAPSHOT_TAG=snapshot-12345-2
PKGPOOL_AHRIMAN_VERSION="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" ahriman.version)"
PKGPOOL_AHRIMAN_IMAGE_DIGEST="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" ahriman.image_digest)"
export PKGPOOL_AHRIMAN_VERSION PKGPOOL_AHRIMAN_IMAGE_DIGEST
export PKGPOOL_SOURCE_COMMIT=0123456789abcdef0123456789abcdef01234567
export PKGPOOL_WORKFLOW_RUN_ID=12345
export PKGPOOL_WORKFLOW_RUN_ATTEMPT=2
export RUNNER_TEMP="$tmp"

write_manifest() {
  local run_id="$1" attempt="$2" commit="$3"
  jq -n \
    --arg version "$PKGPOOL_AHRIMAN_VERSION" \
    --arg digest "$PKGPOOL_AHRIMAN_IMAGE_DIGEST" \
    --arg run_id "$run_id" \
    --arg attempt "$attempt" \
    --arg commit "$commit" \
    --arg repository "$REPOSITORY" \
    --arg architecture "$ARCHITECTURE" \
    '{
      schema_version: 1,
      kind: "build-cache",
      ahriman_version: $version,
      ahriman_image_digest: $digest,
      source_commit: $commit,
      workflow_run_id: $run_id,
      workflow_run_attempt: $attempt,
      repositories: [{name: $repository, architecture: $architecture}]
    }' > "$tmp/manifest.json"
  export PKGPOOL_TEST_MANIFEST="$tmp/manifest.json"
}

# Exact run provenance is accepted and promoted to immutable snapshot then main.
write_manifest "$PKGPOOL_WORKFLOW_RUN_ID" "$PKGPOOL_WORKFLOW_RUN_ATTEMPT" "$PKGPOOL_SOURCE_COMMIT"
bash "$ROOT_DIR/scripts/state/promote-cache.sh"
grep -Fxq "push $PKGPOOL_CACHE_IMAGE:$PKGPOOL_CACHE_SNAPSHOT_TAG" "$PKGPOOL_TEST_DOCKER_LOG" ||
  die "verified snapshot tag was not pushed"
grep -Fxq "push $PKGPOOL_CACHE_IMAGE:main" "$PKGPOOL_TEST_DOCKER_LOG" ||
  die "verified main tag was not pushed"

# A candidate with the right version/digest but a different run must never be promoted.
: > "$PKGPOOL_TEST_DOCKER_LOG"
write_manifest "12346" "$PKGPOOL_WORKFLOW_RUN_ATTEMPT" "$PKGPOOL_SOURCE_COMMIT"
if bash "$ROOT_DIR/scripts/state/promote-cache.sh" >/dev/null 2>&1; then
  die "cache candidate from another workflow run was accepted"
fi
if grep -Eq '^(tag|push) ' "$PKGPOOL_TEST_DOCKER_LOG"; then
  die "mismatched cache candidate was tagged or pushed"
fi

# A rerun attempt is a distinct candidate and must match exactly as well.
: > "$PKGPOOL_TEST_DOCKER_LOG"
write_manifest "$PKGPOOL_WORKFLOW_RUN_ID" "1" "$PKGPOOL_SOURCE_COMMIT"
if bash "$ROOT_DIR/scripts/state/promote-cache.sh" >/dev/null 2>&1; then
  die "cache candidate from another workflow attempt was accepted"
fi
if grep -Eq '^(tag|push) ' "$PKGPOOL_TEST_DOCKER_LOG"; then
  die "wrong-attempt cache candidate was tagged or pushed"
fi

# The source commit is independently bound, not inferred from the image tag.
: > "$PKGPOOL_TEST_DOCKER_LOG"
write_manifest "$PKGPOOL_WORKFLOW_RUN_ID" "$PKGPOOL_WORKFLOW_RUN_ATTEMPT" "ffffffffffffffffffffffffffffffffffffffff"
if bash "$ROOT_DIR/scripts/state/promote-cache.sh" >/dev/null 2>&1; then
  die "cache candidate from another source commit was accepted"
fi
if grep -Eq '^(tag|push) ' "$PKGPOOL_TEST_DOCKER_LOG"; then
  die "wrong-commit cache candidate was tagged or pushed"
fi

printf 'Build Cache promotion test passed: run ID, attempt, source commit, and runtime identity are verified before promotion.\n'
