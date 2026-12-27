#!/usr/bin/env bash
# Build a State or Cache OCI image from a validated Ahriman root.
set -Eeuo pipefail

kind="${1:?Usage: publish.sh state|cache <ahriman-root> <manifest> <image-tag>}"
ahriman_root="${2:?Ahriman root is required}"
manifest="${3:?Manifest path is required}"
image_tag="${4:?Image tag is required}"

ROOT_DIR="$(cd -- "$(dirname -- "$0")/../.." && pwd -P)"
readonly ROOT_DIR
readonly LAYER_LIMIT_BYTES="${PKGPOOL_LAYER_LIMIT_BYTES:-8589934592}"
context="${RUNNER_TEMP:-/tmp}/pkgpool-${kind}-context"

die() { printf 'error: %s\n' "$*" >&2; exit 1; }
size_guard() {
    local path="$1"
    [[ -d "$path" ]] || die "Required directory is missing: $path"
    local bytes
    bytes="$(sudo du -sb "$path" | awk '{print $1}')"
    (( bytes < LAYER_LIMIT_BYTES )) ||
        die "OCI layer source exceeds safety limit ($bytes bytes): $path"
}

[[ -s "$manifest" ]] || die "Manifest is missing"
sudo rm -rf -- "$context"
trap 'sudo rm -rf -- "$context"' EXIT
sudo install -d "$context/root" "$context/metadata"
sudo cp -- "$manifest" "$context/metadata/manifest.json"

case "$kind" in
    state)
        [[ -s "$ahriman_root/ahriman.db" ]] || die "ahriman.db is missing"
        size_guard "$ahriman_root/archive/packages"
        size_guard "$ahriman_root/repository"
        size_guard "$ahriman_root/.config"
        sudo cp -a -- "$ahriman_root/ahriman.db" "$context/root/"
        sudo install -d "$context/root/archive"
        sudo cp -a -- "$ahriman_root/archive/packages" "$context/root/archive/"
        sudo cp -a -- "$ahriman_root/repository" "$context/root/"
        sudo cp -a -- "$ahriman_root/.config" "$context/root/"
        dockerfile="$ROOT_DIR/oci/state/Dockerfile"
        ;;
    cache)
        for directory in chroot cache pacman; do
            size_guard "$ahriman_root/$directory"
            sudo cp -a -- "$ahriman_root/$directory" "$context/root/"
        done
        dockerfile="$ROOT_DIR/oci/build-cache/Dockerfile"
        ;;
    *)
        die "Unknown image kind: $kind"
        ;;
esac

revision="$(jq -r '.source_commit // "unknown"' "$manifest")"
sudo docker build --pull=false \
    --build-arg "OCI_REVISION=$revision" \
    --file "$dockerfile" --tag "$image_tag" "$context"
printf 'Built %s image %s\n' "$kind" "$image_tag"
