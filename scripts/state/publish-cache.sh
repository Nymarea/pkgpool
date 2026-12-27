#!/usr/bin/env bash
# Build and push an optional cache-only OCI image without copying the data tree.
set -Eeuo pipefail
ROOT_DIR="$(cd -- "$(dirname -- "$0")/../.." && pwd -P)"
readonly ROOT_DIR
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
: "${PKGPOOL_CACHE_IMAGE:?PKGPOOL_CACHE_IMAGE is required}"
: "${PKGPOOL_CACHE_TAG:?PKGPOOL_CACHE_TAG is required}"
: "${PKGPOOL_STATE_DIR:?PKGPOOL_STATE_DIR is required}"
: "${PKGPOOL_SOURCE_COMMIT:?PKGPOOL_SOURCE_COMMIT is required}"
: "${PKGPOOL_AHRIMAN_VERSION:?PKGPOOL_AHRIMAN_VERSION is required}"
: "${PKGPOOL_REPOSITORY:?PKGPOOL_REPOSITORY is required}"
: "${PKGPOOL_ARCHITECTURE:?PKGPOOL_ARCHITECTURE is required}"
: "${PKGPOOL_AHRIMAN_IMAGE_DIGEST:?PKGPOOL_AHRIMAN_IMAGE_DIGEST is required}"
command -v docker >/dev/null 2>&1 || die "Docker is required"
command -v jq >/dev/null 2>&1 || die "jq is required"
[[ -d "$PKGPOOL_STATE_DIR" ]] || die "Ahriman state directory is missing"
[[ "$PKGPOOL_SOURCE_COMMIT" =~ ^[0-9a-f]{40}$ ]] || die "source commit must be a full Git SHA"
sudo install -d -o 643 -g 643 "$PKGPOOL_STATE_DIR/chroot" "$PKGPOOL_STATE_DIR/cache" "$PKGPOOL_STATE_DIR/pacman"
max_kib=$((8 * 1024 * 1024))
for path in chroot cache pacman; do
  size_kib="$(du -sk "$PKGPOOL_STATE_DIR/$path" | awk '{print $1}')"
  if (( size_kib > max_kib )); then
    printf 'warning: %s cache layer exceeds 8 GiB; skipping Cache publication.\n' "$path" >&2
    [[ -n "${GITHUB_OUTPUT:-}" ]] && printf 'cache_published=false\n' >> "$GITHUB_OUTPUT"
    exit 0
  fi
done
if [[ -n "${PKGPOOL_GITHUB_TOKEN:-}" ]] &&
   grep -R -F -l -- "$PKGPOOL_GITHUB_TOKEN" "$PKGPOOL_STATE_DIR/chroot" "$PKGPOOL_STATE_DIR/cache" "$PKGPOOL_STATE_DIR/pacman" >/dev/null 2>&1; then
  printf 'warning: GitHub token material found in Build Cache; skipping publication.\n' >&2
  [[ -n "${GITHUB_OUTPUT:-}" ]] && printf 'cache_published=false\n' >> "$GITHUB_OUTPUT"
  exit 0
fi
if grep -R -E -l -- 'BEGIN PGP PRIVATE KEY BLOCK|BEGIN OPENSSH PRIVATE KEY' \
  "$PKGPOOL_STATE_DIR/chroot" "$PKGPOOL_STATE_DIR/cache" "$PKGPOOL_STATE_DIR/pacman" >/dev/null 2>&1; then
  printf 'warning: private-key material found in Build Cache; skipping publication.\n' >&2
  [[ -n "${GITHUB_OUTPUT:-}" ]] && printf 'cache_published=false\n' >> "$GITHUB_OUTPUT"
  exit 0
fi
metadata_dir="$(mktemp -d "${RUNNER_TEMP:-/tmp}/pkgpool-cache-meta.XXXXXX")"
cleanup() { rm -rf -- "$metadata_dir"; }
trap cleanup EXIT
jq -n \
  --arg version "$PKGPOOL_AHRIMAN_VERSION" \
  --arg digest "$PKGPOOL_AHRIMAN_IMAGE_DIGEST" \
  --arg commit "$PKGPOOL_SOURCE_COMMIT" \
  --arg run_id "${GITHUB_RUN_ID:-local}" \
  --arg attempt "${GITHUB_RUN_ATTEMPT:-1}" \
  --arg repo "$PKGPOOL_REPOSITORY" \
  --arg arch "$PKGPOOL_ARCHITECTURE" \
  '{
    schema_version: 1, kind: "build-cache",
    ahriman_version: $version, ahriman_image_digest: $digest,
    source_commit: $commit, workflow_run_id: $run_id,
    workflow_run_attempt: $attempt,
    repositories: [{name: $repo, architecture: $arch}]
  }' > "$metadata_dir/manifest.json"
tagged_image="$PKGPOOL_CACHE_IMAGE:$PKGPOOL_CACHE_TAG"
# Stream the build context to avoid a second full copy of a multi-GB chroot.
if ! tar -cf - \
  -C "$ROOT_DIR/oci/pkgpool-build-cache" Dockerfile \
  -C "$PKGPOOL_STATE_DIR" chroot cache pacman \
  -C "$metadata_dir" manifest.json |
  docker build --pull=false \
    --label "org.opencontainers.image.source=https://github.com/Nymarea/pkgpool" \
    --label "org.opencontainers.image.title=Nymarea pkgpool Build Cache" \
    --label "org.opencontainers.image.version=$PKGPOOL_AHRIMAN_VERSION" \
    --tag "$tagged_image" --file Dockerfile -; then
  printf "warning: Build Cache image build failed; Repository State can still be published.\\n" >&2
  [[ -n "${GITHUB_OUTPUT:-}" ]] && printf "cache_published=false\\n" >> "$GITHUB_OUTPUT"
  exit 0
fi
if ! docker push "$tagged_image"; then
  printf 'warning: Build Cache push failed; Repository State can still be published.\n' >&2
  [[ -n "${GITHUB_OUTPUT:-}" ]] && printf 'cache_published=false\n' >> "$GITHUB_OUTPUT"
  exit 0
fi
if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
  printf 'cache_published=true\n' >> "$GITHUB_OUTPUT"
  printf 'cache_candidate_tag=%s\n' "$PKGPOOL_CACHE_TAG" >> "$GITHUB_OUTPUT"
fi
printf 'Published optional Build Cache candidate %s.\n' "$tagged_image"
