#!/usr/bin/env bash
# Snapshot /var/lib/ahriman into a data-only OCI image and push immutable state.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/../.." && pwd -P)"
readonly ROOT_DIR
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

: "${PKGPOOL_STATE_IMAGE:?PKGPOOL_STATE_IMAGE is required}"
: "${PKGPOOL_STATE_TAG:?PKGPOOL_STATE_TAG is required}"
: "${PKGPOOL_STATE_DIR:?PKGPOOL_STATE_DIR is required}"
: "${PKGPOOL_SOURCE_COMMIT:?PKGPOOL_SOURCE_COMMIT is required}"
: "${PKGPOOL_AHRIMAN_VERSION:?PKGPOOL_AHRIMAN_VERSION is required}"
: "${PKGPOOL_REPOSITORY:?PKGPOOL_REPOSITORY is required}"
: "${PKGPOOL_ARCHITECTURE:?PKGPOOL_ARCHITECTURE is required}"
: "${PKGPOOL_STATE_STAGE:?PKGPOOL_STATE_STAGE is required}"

[[ -s "$PKGPOOL_STATE_DIR/ahriman.db" ]] || die "Ahriman database is missing; refusing to snapshot"
[[ "$PKGPOOL_SOURCE_COMMIT" =~ ^[0-9a-f]{40}$ ]] || die "source commit must be a full Git SHA"
[[ "$PKGPOOL_STATE_STAGE" == candidate || "$PKGPOOL_STATE_STAGE" == published || "$PKGPOOL_STATE_STAGE" == initialized ]] || die "invalid state stage"
[[ "$PKGPOOL_REPOSITORY" == nymarea-stable && "$PKGPOOL_ARCHITECTURE" == x86_64 ]] || die "unsupported repository/architecture"
command -v docker >/dev/null 2>&1 || die "Docker is required"
command -v jq >/dev/null 2>&1 || die "jq is required"

if [[ -n "${PKGPOOL_GITHUB_TOKEN:-}" ]] && grep -R -F -l -- "$PKGPOOL_GITHUB_TOKEN" "$PKGPOOL_STATE_DIR" >/dev/null 2>&1; then
  die "GitHub token material was found in Ahriman state; refusing to publish state image"
fi
if grep -R -E -l -- 'BEGIN PGP PRIVATE KEY BLOCK|BEGIN OPENSSH PRIVATE KEY' "$PKGPOOL_STATE_DIR" >/dev/null 2>&1; then
  die "private-key material was found in Ahriman state; refusing to publish state image"
fi

state_kib="$(du -sk "$PKGPOOL_STATE_DIR" | awk '{print $1}')"
max_kib=$((9 * 1024 * 1024))
(( state_kib <= max_kib )) || die "Ahriman state exceeds the 9 GiB safety limit for a single OCI layer"

staging="$(mktemp -d "${RUNNER_TEMP:-/tmp}/pkgpool-state.XXXXXX")"
moved_state=false
cleanup() {
  status=$?
  if [[ "$moved_state" == true && -d "$staging/var/lib/ahriman" ]]; then
    rmdir "$PKGPOOL_STATE_DIR" 2>/dev/null || true
    mv "$staging/var/lib/ahriman" "$PKGPOOL_STATE_DIR"
  fi
  rm -rf -- "$staging"
  exit "$status"
}
trap cleanup EXIT

mkdir -p "$staging/var/lib"
mv "$PKGPOOL_STATE_DIR" "$staging/var/lib/ahriman"
moved_state=true
mkdir -p "$staging/metadata"
cp "$ROOT_DIR/oci/pkgpool-state/.dockerignore" "$staging/.dockerignore"

jq -n \
  --arg version "$PKGPOOL_AHRIMAN_VERSION" \
  --arg commit "$PKGPOOL_SOURCE_COMMIT" \
  --arg stage "$PKGPOOL_STATE_STAGE" \
  --arg run_id "${GITHUB_RUN_ID:-local}" \
  --arg run_attempt "${GITHUB_RUN_ATTEMPT:-1}" \
  --arg repository "$PKGPOOL_REPOSITORY" \
  --arg architecture "$PKGPOOL_ARCHITECTURE" \
  '{
    schema_version: 1,
    ahriman_version: $version,
    repository_root: "/var/lib/ahriman",
    source_commit: $commit,
    workflow_run_id: $run_id,
    workflow_run_attempt: $run_attempt,
    stage: $stage,
    repositories: [{name: $repository, architecture: $architecture}]
  }' > "$staging/metadata/manifest.json"

image="$PKGPOOL_STATE_IMAGE"
tagged_image="$image:$PKGPOOL_STATE_TAG"
docker build --pull=false \
  --label "org.opencontainers.image.source=https://github.com/Nymarea/pkgpool" \
  --label "org.opencontainers.image.title=Nymarea pkgpool Ahriman state" \
  --label "org.opencontainers.image.version=$PKGPOOL_AHRIMAN_VERSION" \
  --tag "$tagged_image" \
  --file "$ROOT_DIR/oci/pkgpool-state/Dockerfile" \
  "$staging"

docker push "$tagged_image"

if [[ "${PKGPOOL_UPDATE_MAIN:-false}" == "true" ]]; then
  docker tag "$tagged_image" "$image:main"
  docker push "$image:main"
fi

# On success, the runner is ephemeral; do not copy the full state back and
# double peak disk use. On failure, the trap restores it for diagnostics.
moved_state=false
rm -rf -- "$staging"
trap - EXIT
