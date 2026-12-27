#!/usr/bin/env bash
# Pull an OCI State/Cache image and extract its Ahriman root and manifest.
set -Eeuo pipefail

image="${1:?Usage: pull.sh <image> <destination> <manifest-output> [optional]}"
destination="${2:?Destination directory is required}"
manifest_output="${3:?Manifest output path is required}"
optional="${4:-false}"

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

if ! docker pull "$image"; then
    if [[ "$optional" == true ]]; then
        printf 'Optional image unavailable; continuing without it: %s\n' "$image"
        exit 0
    fi
    die "Required OCI image could not be pulled: $image"
fi

container_id="$(docker create --entrypoint /bin/true "$image")"
cleanup() {
    docker rm -f "$container_id" >/dev/null 2>&1 || true
    docker image rm "$image" >/dev/null 2>&1 || true
}
trap cleanup EXIT

install -d "$destination" "$(dirname -- "$manifest_output")"
docker cp -a "$container_id:/var/lib/ahriman/." "$destination/"
docker cp "$container_id:/metadata/manifest.json" "$manifest_output"
sudo chown 643:643 "$destination"

printf 'Restored %s into %s\n' "$image" "$destination"
