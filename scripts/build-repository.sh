#!/usr/bin/env bash
# Build selected local package bases with Ahriman. No signing or upload credentials.
set -Eeuo pipefail

readonly ROOT_DIR="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
readonly PACKAGES_DIR="$ROOT_DIR/packages"
readonly STATE_DIR="${PKGPOOL_STATE_DIR:?PKGPOOL_STATE_DIR is required}"
readonly CACHE_DIR="${PKGPOOL_CACHE_DIR:?PKGPOOL_CACHE_DIR is required}"
readonly CONFIG_FILE="${PKGPOOL_BUILD_CONFIG_FILE:-$ROOT_DIR/config/ahriman/pkgpool-build.ini.example}"
readonly AHRIMAN_IMAGE="${PKGPOOL_AHRIMAN_IMAGE:-ghcr.io/arcan1s/ahriman@sha256:2a0f935c3e4638097e63d19a156b2b19456f4fe1f21f6303648272f3fc38b7ba}"
readonly REPOSITORY="${PKGPOOL_REPOSITORY:-nymarea-stable}"
readonly ARCHITECTURE="${PKGPOOL_ARCHITECTURE:-x86_64}"

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

(($# > 0)) || die "Usage: $0 all | <pkgbase> [<pkgbase> ...]"
[[ -d "$STATE_DIR" && -d "$CACHE_DIR" ]] || die "State and Cache directories must exist"
[[ -r "$CONFIG_FILE" ]] || die "Build configuration is not readable: $CONFIG_FILE"
command -v docker >/dev/null 2>&1 || die "Docker is required"

[[ "$REPOSITORY" == nymarea-stable && "$ARCHITECTURE" == x86_64 ]] ||
    die "This bootstrap supports nymarea-stable / x86_64 only"

for directory in chroot cache pacman; do
    sudo install -d -o 643 -g 643 -m 0755 "$CACHE_DIR/$directory"
done
sudo install -d -o 643 -g 643 -m 0755 "$STATE_DIR/packages/$REPOSITORY/$ARCHITECTURE"

if [[ "$1" == all ]]; then
    (($# == 1)) || die "'all' cannot be combined with package names"
    mapfile -t package_bases < <(
        find "$PACKAGES_DIR" -mindepth 2 -maxdepth 2 -type f -name PKGBUILD -printf '%h\n' |
            sed "s#^$PACKAGES_DIR/##" | sort -u
    )
else
    package_bases=("$@")
fi

(("${#package_bases[@]}" > 0)) || die "No package bases were selected"

package_dirs=()
for package_base in "${package_bases[@]}"; do
    [[ "$package_base" =~ ^[A-Za-z0-9][A-Za-z0-9@._+-]*$ ]] ||
        die "Invalid package-base name: $package_base"
    package_dir="$PACKAGES_DIR/$package_base"
    [[ -d "$package_dir" && -f "$package_dir/PKGBUILD" && ! -L "$package_dir" ]] ||
        die "Missing or invalid PKGBUILD directory: $package_base"
    package_dirs+=("/workspace/packages/$package_base")
done

run_ahriman() {
    docker run --rm --privileged --init \
        --mount "type=bind,src=$STATE_DIR,dst=/var/lib/ahriman" \
        --mount "type=bind,src=$CACHE_DIR/chroot,dst=/var/lib/ahriman/chroot" \
        --mount "type=bind,src=$CACHE_DIR/cache,dst=/var/lib/ahriman/cache" \
        --mount "type=bind,src=$CACHE_DIR/pacman,dst=/var/lib/ahriman/pacman" \
        --mount "type=bind,src=$CONFIG_FILE,dst=/etc/ahriman.ini.d/10-pkgpool-build.ini,readonly" \
        --mount "type=bind,src=$PACKAGES_DIR,dst=/workspace/packages,readonly" \
        --entrypoint ahriman \
        "$AHRIMAN_IMAGE" \
        --log-handler console -a "$ARCHITECTURE" -r "$REPOSITORY" "$@"
}

printf 'Validating build-only Ahriman configuration...\n'
run_ahriman service-config-validate --exit-code

printf 'Building package bases: %s\n' "${package_bases[*]}"
run_ahriman package-add --source local --no-increment --refresh --now "${package_dirs[@]}"

printf 'Ahriman package build completed.\n'
