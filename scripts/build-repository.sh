#!/usr/bin/env bash
# Build and publish selected local package bases through Ahriman.
set -Eeuo pipefail

readonly ROOT_DIR="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
readonly PACKAGES_DIR="$ROOT_DIR/packages"
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

if (($# == 0)); then
  echo "Usage: scripts/build-repository.sh all | <pkgbase> [<pkgbase> ...]" >&2
  exit 2
fi

: "${PKGPOOL_STATE_DIR:?PKGPOOL_STATE_DIR is required}"
: "${PKGPOOL_CONFIG_FILE:?PKGPOOL_CONFIG_FILE is required}"
: "${PKGPOOL_GNUPGHOME_DIR:?PKGPOOL_GNUPGHOME_DIR is required}"
: "${PKGPOOL_GITHUB_TOKEN:?PKGPOOL_GITHUB_TOKEN is required}"
: "${PKGPOOL_GPG_KEY:?PKGPOOL_GPG_KEY is required}"

readonly IMAGE="${PKGPOOL_AHRIMAN_IMAGE:-ghcr.io/arcan1s/ahriman:2.24.0}"
readonly REPOSITORY="${PKGPOOL_REPOSITORY:-nymarea-stable}"
readonly ARCHITECTURE="${PKGPOOL_ARCHITECTURE:-x86_64}"

[[ -d "$PKGPOOL_STATE_DIR" && -w "$PKGPOOL_STATE_DIR" ]] || die "Ahriman state directory is missing or not writable"
[[ -f "$PKGPOOL_CONFIG_FILE" && -r "$PKGPOOL_CONFIG_FILE" ]] || die "Ahriman config is missing or unreadable"
[[ -d "$PKGPOOL_GNUPGHOME_DIR" && -r "$PKGPOOL_GNUPGHOME_DIR" && -w "$PKGPOOL_GNUPGHOME_DIR" ]] || die "GnuPG home is missing or inaccessible"
[[ -f "${PKGPOOL_CONFIG_FILE}.initialized" ]] || die "Ahriman is not initialized; run Initialize Ahriman workflow first"
[[ -d "$PACKAGES_DIR" ]] || die "package sources directory is missing"
command -v docker >/dev/null 2>&1 || die "Docker is required"
[[ "$REPOSITORY" == nymarea-stable ]] || die "only nymarea-stable is supported"
[[ "$ARCHITECTURE" == x86_64 ]] || die "only x86_64 is supported"

for path in "$PKGPOOL_STATE_DIR" "$PKGPOOL_CONFIG_FILE" "$PKGPOOL_GNUPGHOME_DIR" "$PACKAGES_DIR"; do
  [[ "$path" != *","* ]] || die "Docker bind-mount paths must not contain commas: $path"
done

if [[ "$1" == all ]]; then
  (($# == 1)) || die "'all' cannot be combined with package names"
  mapfile -t package_bases < <(find "$PACKAGES_DIR" -mindepth 2 -maxdepth 2 -type f -name PKGBUILD -printf '%h\n' | sed "s#^$PACKAGES_DIR/##" | sort -u)
else
  package_bases=("$@")
fi

if (("${#package_bases[@]}" == 0)); then
  echo "No package bases selected; nothing to build."
  exit 0
fi

package_dirs=()
for package_base in "${package_bases[@]}"; do
  [[ "$package_base" =~ ^[A-Za-z0-9][A-Za-z0-9@._+-]*$ ]] || die "invalid package-base name: $package_base"
  package_dir="$PACKAGES_DIR/$package_base"
  [[ -d "$package_dir" && -f "$package_dir/PKGBUILD" ]] || die "missing PKGBUILD for package base '$package_base'"
  package_dirs+=("/workspace/packages/$package_base")
done

run_ahriman() {
  docker run --rm --privileged --init \
    --env "AHRIMAN_REPOSITORY=$REPOSITORY" \
    --env "AHRIMAN_ARCHITECTURE=$ARCHITECTURE" \
    --env "PKGPOOL_GITHUB_TOKEN=$PKGPOOL_GITHUB_TOKEN" \
    --env "PKGPOOL_GPG_KEY=$PKGPOOL_GPG_KEY" \
    --env GNUPGHOME=/run/ahriman/gnupg \
    --mount "type=bind,src=$PKGPOOL_STATE_DIR,dst=/var/lib/ahriman" \
    --mount "type=bind,src=$PKGPOOL_CONFIG_FILE,dst=/etc/ahriman.ini.d/10-pkgpool.ini,readonly" \
    --mount "type=bind,src=$PKGPOOL_GNUPGHOME_DIR,dst=/run/ahriman/gnupg" \
    --mount "type=bind,src=$PACKAGES_DIR,dst=/workspace/packages,readonly" \
    "$IMAGE" --log-handler console -a "$ARCHITECTURE" -r "$REPOSITORY" "$@"
}

run_ahriman service-config-validate --exit-code
printf 'Registering and building: %s\n' "${package_bases[*]}"
# Local PKGBUILDs are manually managed by Ahriman; re-register changed bases.
# Keep pkgrel under maintainer control and refresh the build package databases.
run_ahriman package-add --source local --no-increment --refresh --now "${package_dirs[@]}"
