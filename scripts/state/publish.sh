#!/usr/bin/env bash
# Snapshot authoritative Repository State into a data-only OCI image.
# Build caches are deliberately excluded and published by publish-cache.sh.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/../.." && pwd -P)"
readonly ROOT_DIR

# shellcheck source=scripts/lib/pkgpool-config.sh
source "$ROOT_DIR/scripts/lib/pkgpool-config.sh"
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

PKGPOOL_STATE_IMAGE="${PKGPOOL_STATE_IMAGE:-$(pkgpool_state_image)}"
: "${PKGPOOL_STATE_TAG:?PKGPOOL_STATE_TAG is required}"
: "${PKGPOOL_STATE_DIR:?PKGPOOL_STATE_DIR is required}"
: "${PKGPOOL_SOURCE_COMMIT:?PKGPOOL_SOURCE_COMMIT is required}"
PKGPOOL_AHRIMAN_VERSION="$(pkgpool_ahriman_version)"
PKGPOOL_AHRIMAN_IMAGE_DIGEST="$(pkgpool_ahriman_image_digest)"
readonly PKGPOOL_AHRIMAN_VERSION PKGPOOL_AHRIMAN_IMAGE_DIGEST
PKGPOOL_REPOSITORY="$(pkgpool_repository)"
PKGPOOL_ARCHITECTURE="$(pkgpool_architecture)"
readonly PKGPOOL_REPOSITORY PKGPOOL_ARCHITECTURE
PKGPOOL_GITHUB_REPOSITORY="$(pkgpool_github_repository)"
readonly PKGPOOL_GITHUB_REPOSITORY
AHRIMAN_UID="$(pkgpool_ahriman_uid)"
AHRIMAN_GID="$(pkgpool_ahriman_gid)"
readonly AHRIMAN_UID AHRIMAN_GID
PKGPOOL_TOML_CONFIG_PATH="$(pkgpool_toml_config_path)"
readonly PKGPOOL_TOML_CONFIG_PATH
: "${PKGPOOL_STATE_STAGE:?PKGPOOL_STATE_STAGE is required}"

[[ -s "$PKGPOOL_STATE_DIR/ahriman.db" ]] || die "Ahriman database is missing; refusing to snapshot"
[[ ! -e "$PKGPOOL_STATE_DIR/.gnupg" && ! -L "$PKGPOOL_STATE_DIR/.gnupg" ]] || die "GnuPG home must not be stored in Repository State"
[[ ! -e "$PKGPOOL_STATE_DIR/ahriman.db-journal" && ! -e "$PKGPOOL_STATE_DIR/ahriman.db-wal" && ! -e "$PKGPOOL_STATE_DIR/ahriman.db-shm" ]] || die "SQLite journal/WAL/SHM sidecars remain; close Ahriman cleanly before snapshotting"
[[ "$PKGPOOL_SOURCE_COMMIT" =~ ^[0-9a-f]{40}$ ]] || die "source commit must be a full Git SHA"
[[ "$PKGPOOL_STATE_STAGE" == candidate || "$PKGPOOL_STATE_STAGE" == published || "$PKGPOOL_STATE_STAGE" == initialized ]] || die "invalid state stage"
command -v docker >/dev/null 2>&1 || die "Docker is required"
command -v jq >/dev/null 2>&1 || die "jq is required"
command -v tar >/dev/null 2>&1 || die "tar is required"
command -v sudo >/dev/null 2>&1 || die "sudo is required"
command -v python3 >/dev/null 2>&1 || die "Python 3 is required"

queue="$PKGPOOL_STATE_DIR/packages/$PKGPOOL_REPOSITORY/$PKGPOOL_ARCHITECTURE"
if [[ -d "$queue" ]]; then
  queue_entry="$(sudo find "$queue" -mindepth 1 -print -quit)"
  [[ -z "$queue_entry" ]] || die "Ahriman's transient package queue is not empty: $queue"
fi

# Restored Ahriman files are owned by the configured service UID/GID. Create only the stable
# directory skeleton with that owner; do not recursively rewrite State.
[[ -d "$PKGPOOL_STATE_DIR/archive/packages" ]] || die "authoritative archive/packages directory is missing"
[[ -d "$PKGPOOL_STATE_DIR/repository/$PKGPOOL_REPOSITORY/$PKGPOOL_ARCHITECTURE" ]] || die "Ahriman repository directory is missing"
[[ -d "$PKGPOOL_STATE_DIR/.config/ahriman" ]] || die "generated Ahriman service configuration is missing"
[[ -d "$PKGPOOL_STATE_DIR/.config/ahriman/pacman.conf.d" ]] || die "Ahriman devtools pacman configuration directory is missing"
sudo install -d -o "$AHRIMAN_UID" -g "$AHRIMAN_GID" "$PKGPOOL_STATE_DIR/archive/repos"

state_root="$(sudo realpath -e -- "$PKGPOOL_STATE_DIR")"
# Enforce the same canonical link and ownership contract used by restore and
# candidate extraction. Optional Cache roots are validated here but omitted from the State OCI allowlist.
sudo python3 "$ROOT_DIR/scripts/state/validate-state-tree.py" --allow-cache --permissions --config "$PKGPOOL_TOML_CONFIG_PATH" "$state_root"

# The State image is built from an explicit allowlist. The GPG home and
# GitHub credentials are mounted only outside this tree in the Publish job.
if sudo grep -R -E -l -- 'BEGIN PGP PRIVATE KEY BLOCK|BEGIN OPENSSH PRIVATE KEY' \
  "$PKGPOOL_STATE_DIR/.config/ahriman" >/dev/null 2>&1; then
  die "private-key material was found in generated Ahriman configuration"
fi

# Each COPY becomes its own OCI layer. Stay conservatively below GHCR's
# per-layer limit; never omit authoritative data to make an image fit.
max_kib=$((8 * 1024 * 1024))
state_total_kib=0
for path in ahriman.db archive/packages archive/repos repository .config/ahriman; do
  size_kib="$(sudo du -sk "$PKGPOOL_STATE_DIR/$path" | awk '{print $1}')"
  (( size_kib <= max_kib )) || die "Repository State layer '$path' exceeds the 8 GiB safety limit"
  state_total_kib=$((state_total_kib + size_kib))
done
available_kib="$(df -Pk "$PKGPOOL_STATE_DIR" | awk 'NR == 2 {print $4}')"
required_kib=$((2 * state_total_kib + 1024 * 1024))
[[ "$available_kib" =~ ^[0-9]+$ ]] || die "could not determine available runner disk space"
(( available_kib >= required_kib )) || die "insufficient runner disk headroom for Repository State image: need at least $((required_kib / 1024)) MiB free, have $((available_kib / 1024)) MiB"

metadata_dir="$(mktemp -d "${RUNNER_TEMP:-/tmp}/pkgpool-state-meta.XXXXXX")"
container_id=""
cleanup() {
  [[ -z "$container_id" ]] || docker rm -f "$container_id" >/dev/null 2>&1 || true
  rm -rf -- "$metadata_dir"
  if [[ -n "${tagged_image:-}" ]]; then
    docker image rm "$tagged_image" "$PKGPOOL_STATE_IMAGE:main" >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT

# Keep the archive path aligned with the Dockerfile's COPY metadata/manifest.json.
mkdir -p "$metadata_dir/metadata"
jq -n \
  --arg version "$PKGPOOL_AHRIMAN_VERSION" \
  --arg image_digest "$PKGPOOL_AHRIMAN_IMAGE_DIGEST" \
  --arg commit "$PKGPOOL_SOURCE_COMMIT" \
  --arg stage "$PKGPOOL_STATE_STAGE" \
  --arg run_id "${PKGPOOL_WORKFLOW_RUN_ID:-${GITHUB_RUN_ID:-local}}" \
  --arg run_attempt "${PKGPOOL_WORKFLOW_RUN_ATTEMPT:-${GITHUB_RUN_ATTEMPT:-1}}" \
  --arg repository "$PKGPOOL_REPOSITORY" \
  --arg architecture "$PKGPOOL_ARCHITECTURE" \
  '{
    schema_version: 2,
    kind: "state",
    ahriman_version: $version,
    ahriman_image_digest: $image_digest,
    repository_root: "/var/lib/ahriman",
    source_commit: $commit,
    workflow_run_id: $run_id,
    workflow_run_attempt: $run_attempt,
    stage: $stage,
    repositories: [{name: $repository, architecture: $architecture}]
  }' > "$metadata_dir/metadata/manifest.json"

tagged_image="$PKGPOOL_STATE_IMAGE:$PKGPOOL_STATE_TAG"

# A previous attempt may have pushed the immutable run-scoped snapshot but
# failed while advancing :main. Reuse only that exact, provenance-matched image.
# Treat registry/network errors as fatal; only a genuine missing manifest may
# fall through to a fresh image build.
if [[ "${PKGPOOL_UPDATE_MAIN:-false}" == "true" && "$PKGPOOL_STATE_STAGE" == "published" ]]; then
  snapshot_pull_output=""
  if snapshot_pull_output="$(docker pull "$tagged_image" 2>&1)"; then
    printf '%s\n' "$snapshot_pull_output"
    container_id="$(docker create "$tagged_image" /bin/true)"
    recovered_manifest="$metadata_dir/recovered-manifest.json"
    docker cp "$container_id:/metadata/manifest.json" "$recovered_manifest"
    jq -e \
      --arg version "$PKGPOOL_AHRIMAN_VERSION" \
      --arg digest "$PKGPOOL_AHRIMAN_IMAGE_DIGEST" \
      --arg commit "$PKGPOOL_SOURCE_COMMIT" \
      --arg run_id "${PKGPOOL_WORKFLOW_RUN_ID:-${GITHUB_RUN_ID:-local}}" \
      --arg attempt "${PKGPOOL_WORKFLOW_RUN_ATTEMPT:-${GITHUB_RUN_ATTEMPT:-1}}" \
      --arg repository "$PKGPOOL_REPOSITORY" \
      --arg architecture "$PKGPOOL_ARCHITECTURE" '
        .schema_version == 2 and .kind == "state" and .stage == "published" and
        .ahriman_version == $version and .ahriman_image_digest == $digest and
        .repository_root == "/var/lib/ahriman" and .source_commit == $commit and
        .workflow_run_id == $run_id and .workflow_run_attempt == $attempt and
        .repositories == [{name: $repository, architecture: $architecture}]
      ' "$recovered_manifest" >/dev/null || die "existing State snapshot has unexpected or mismatched provenance; refusing to advance :main"
    docker rm "$container_id" >/dev/null
    container_id=""
    docker tag "$tagged_image" "$PKGPOOL_STATE_IMAGE:main"
    docker push "$PKGPOOL_STATE_IMAGE:main"
    printf 'Recovered State promotion from existing snapshot %s; :main now references the verified run snapshot.\n' "$tagged_image"
    exit 0
  fi
  if ! grep -Eqi 'manifest unknown|manifest not found|not found: manifest|no such manifest' <<<"$snapshot_pull_output"; then
    printf '%s\n' "$snapshot_pull_output" >&2
    die "could not determine whether the run-scoped State snapshot exists; refusing to rebuild or advance :main"
  fi
  printf 'No prior State snapshot exists for this run; creating it before advancing :main.\n'
fi

# Stream selected authoritative paths into Docker. This avoids a second full
# copy of the package archive on the runner's limited SSD.
sudo tar -cf - \
  -C "$ROOT_DIR/oci/pkgpool-state" Dockerfile \
  -C "$PKGPOOL_STATE_DIR" ahriman.db archive/packages archive/repos repository .config/ahriman \
  -C "$metadata_dir" metadata/manifest.json |
  docker build --pull=false \
    --build-arg "AHRIMAN_UID=$AHRIMAN_UID" \
    --build-arg "AHRIMAN_GID=$AHRIMAN_GID" \
    --build-arg "PKGPOOL_SOURCE_REPOSITORY=$PKGPOOL_GITHUB_REPOSITORY" \
    --label "org.opencontainers.image.source=https://github.com/Nymarea/pkgpool" \
    --label "org.opencontainers.image.title=Nymarea pkgpool Repository State" \
    --label "org.opencontainers.image.version=$PKGPOOL_AHRIMAN_VERSION" \
    --tag "$tagged_image" --file Dockerfile -

docker push "$tagged_image"
if [[ "${PKGPOOL_UPDATE_MAIN:-false}" == "true" ]]; then
  docker tag "$tagged_image" "$PKGPOOL_STATE_IMAGE:main"
  docker push "$PKGPOOL_STATE_IMAGE:main"
fi
printf 'Published Repository State image %s.\n' "$tagged_image"
