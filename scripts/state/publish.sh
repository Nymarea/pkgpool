#!/usr/bin/env bash
# Build a State or Cache OCI image directly from its restored Ahriman root.
# A temporary .dockerignore prevents unrelated paths from entering the build context.
set -Eeuo pipefail

kind="${1:?Usage: publish.sh state|cache <ahriman-root> <manifest> <image-tag>}"
ahriman_root="${2:?Ahriman root is required}"
manifest="${3:?Manifest path is required}"
image_tag="${4:?Image tag is required}"

ROOT_DIR="$(cd -- "$(dirname -- "$0")/../.." && pwd -P)"
readonly ROOT_DIR
readonly LAYER_LIMIT_BYTES="${PKGPOOL_LAYER_LIMIT_BYTES:-8589934592}"
context="$ahriman_root"
dockerignore="$context/.dockerignore"
metadata_dir="$context/metadata"

die() { printf 'error: %s\n' "$*" >&2; exit 1; }
size_guard() {
    local path="$1"
    [[ -d "$path" ]] || die "Required directory is missing: $path"
    local bytes
    bytes="$(sudo du -sb "$path" | awk '{print $1}')"
    (( bytes < LAYER_LIMIT_BYTES )) ||
        die "OCI layer source exceeds safety limit ($bytes bytes): $path"
}

[[ -d "$context" && -s "$manifest" ]] || die "Ahriman root or manifest is missing"
[[ ! -e "$dockerignore" && ! -e "$metadata_dir" ]] ||
    die "Refusing to overwrite temporary OCI context paths in $context"

cleanup() {
    sudo rm -rf -- "$metadata_dir"
    sudo rm -f -- "$dockerignore"
}
trap cleanup EXIT

sudo install -d "$metadata_dir"
sudo cp -- "$manifest" "$metadata_dir/manifest.json"

case "$kind" in
    state)
        [[ -s "$context/ahriman.db" ]] || die "ahriman.db is missing"
        size_guard "$context/archive/packages"
        size_guard "$context/repository"
        size_guard "$context/.config"
        printf '%s\n' \
            '**' \
            '!ahriman.db' \
            '!archive/' \
            '!archive/packages/' \
            '!archive/packages/**' \
            '!repository/' \
            '!repository/**' \
            '!.config/' \
            '!.config/**' \
            '!metadata/' \
            '!metadata/**' |
            sudo tee "$dockerignore" >/dev/null
        dockerfile="$ROOT_DIR/oci/state/Dockerfile"
        ;;
    cache)
        for directory in chroot cache pacman; do
            size_guard "$context/$directory"
        done
        printf '%s\n' \
            '**' \
            '!chroot/' \
            '!chroot/**' \
            '!cache/' \
            '!cache/**' \
            '!pacman/' \
            '!pacman/**' \
            '!metadata/' \
            '!metadata/**' |
            sudo tee "$dockerignore" >/dev/null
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
