#!/usr/bin/env bash
# Import an optional cache-only OCI image while preserving devtools ownership.
set -Eeuo pipefail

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
command -v sudo >/dev/null 2>&1 || die "sudo is required"
command -v tar >/dev/null 2>&1 || die "tar is required"
[[ -d "$PKGPOOL_STATE_DIR" ]] || die "Ahriman state directory is missing"
[[ "$PKGPOOL_SOURCE_COMMIT" =~ ^[0-9a-f]{40}$ ]] || die "source commit must be a full Git SHA"

# These are rebuildable paths. Keep the parent directories owned by Ahriman.
sudo install -d -o 643 -g 643 \
  "$PKGPOOL_STATE_DIR/chroot" "$PKGPOOL_STATE_DIR/cache" "$PKGPOOL_STATE_DIR/pacman"

# docker import creates one filesystem layer. Use a single aggregate limit
# below GHCR's 10 GB per-layer ceiling rather than checking each path separately.
cache_kib="$(du -sk "$PKGPOOL_STATE_DIR/chroot" "$PKGPOOL_STATE_DIR/cache" "$PKGPOOL_STATE_DIR/pacman" | awk '{sum += $1} END {print sum + 0}')"
max_kib=$((8 * 1024 * 1024))
if (( cache_kib > max_kib )); then
  printf 'warning: combined Build Cache exceeds 8 GiB; skipping Cache publication.\n' >&2
  [[ -n "${GITHUB_OUTPUT:-}" ]] && printf 'cache_published=false\n' >> "$GITHUB_OUTPUT"
  exit 0
fi

if [[ -n "${PKGPOOL_GITHUB_TOKEN:-}" ]] &&
   grep -R -F -l -- "$PKGPOOL_GITHUB_TOKEN" \
     "$PKGPOOL_STATE_DIR/chroot" "$PKGPOOL_STATE_DIR/cache" "$PKGPOOL_STATE_DIR/pacman" >/dev/null 2>&1; then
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
# Tar as root with numeric ownership: devtools chroot contains root-owned files
# and other UIDs. docker import preserves those owners and reads stdin directly,
# avoiding a second on-disk copy of the chroot.
if ! sudo tar --numeric-owner \
  --transform='s,^chroot,var/lib/ahriman/chroot,;s,^cache,var/lib/ahriman/cache,;s,^pacman,var/lib/ahriman/pacman,;s,^manifest.json,metadata/manifest.json,' \
  -cf - -C "$PKGPOOL_STATE_DIR" chroot cache pacman -C "$metadata_dir" manifest.json |
  docker import \
    --change "LABEL org.opencontainers.image.source=https://github.com/Nymarea/pkgpool" \
    --change "LABEL org.opencontainers.image.title=Nymarea pkgpool Build Cache" \
    --change "LABEL org.opencontainers.image.version=$PKGPOOL_AHRIMAN_VERSION" \
    - "$tagged_image"; then
  printf 'warning: Build Cache image import failed; Repository State can still be published.\n' >&2
  [[ -n "${GITHUB_OUTPUT:-}" ]] && printf 'cache_published=false\n' >> "$GITHUB_OUTPUT"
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
