#!/usr/bin/env bash
# Build selected package bases without signing or publishing credentials.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
readonly ROOT_DIR

# shellcheck source=scripts/lib/pkgpool-config.sh
source "$ROOT_DIR/scripts/lib/pkgpool-config.sh"

readonly PACKAGES_DIR="$ROOT_DIR/packages"
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

if (($# == 0)); then
  echo "Usage: scripts/build-repository.sh all | <pkgbase> [<pkgbase> ...]" >&2
  exit 2
fi

: "${PKGPOOL_STATE_DIR:?PKGPOOL_STATE_DIR is required}"
: "${PKGPOOL_CONFIG_FILE:?PKGPOOL_CONFIG_FILE is required}"

readonly IMAGE="${PKGPOOL_AHRIMAN_IMAGE:?PKGPOOL_AHRIMAN_IMAGE is required}"
REPOSITORY="$(pkgpool_repository)"
ARCHITECTURE="$(pkgpool_architecture)"
readonly REPOSITORY ARCHITECTURE

[[ -d "$PKGPOOL_STATE_DIR" ]] || die "Ahriman state directory is missing"
state_owner="$(stat -c '%u:%g' "$PKGPOOL_STATE_DIR")"
[[ "$state_owner" == "643:643" ]] || die "Ahriman state directory must be owned by UID/GID 643:643, got $state_owner"
[[ -s "$PKGPOOL_STATE_DIR/ahriman.db" ]] || die "Ahriman database is missing; initialize the state first"
[[ -f "$PKGPOOL_CONFIG_FILE" && -r "$PKGPOOL_CONFIG_FILE" ]] || die "build-only Ahriman config is missing or unreadable"
[[ -d "$PACKAGES_DIR" ]] || die "package sources directory is missing"
command -v docker >/dev/null 2>&1 || die "Docker is required"
[[ "$REPOSITORY" == nymarea-stable ]] || die "only nymarea-stable is supported"
[[ "$ARCHITECTURE" == x86_64 ]] || die "only x86_64 is supported"

for path in "$PKGPOOL_STATE_DIR" "$PKGPOOL_CONFIG_FILE" "$PACKAGES_DIR"; do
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
    --entrypoint ahriman \
    --env "AHRIMAN_REPOSITORY=$REPOSITORY" \
    --env "AHRIMAN_ARCHITECTURE=$ARCHITECTURE" \
    --env GNUPGHOME=/run/ahriman/gnupg \
    --mount "type=bind,src=$PKGPOOL_STATE_DIR,dst=/var/lib/ahriman" \
    --mount "type=bind,src=$PKGPOOL_CONFIG_FILE,dst=/etc/ahriman.ini.d/10-pkgpool.ini,readonly" \
    --mount "type=bind,src=$PACKAGES_DIR,dst=/workspace/packages,readonly" \
    "$IMAGE" --log-handler console -a "$ARCHITECTURE" -r "$REPOSITORY" "$@"
}

run_ahriman service-config-validate --exit-code
printf 'Building package bases: %s\n' "${package_bases[*]}"
# No UploadTrigger, signing key, or Release token is available in this job.
run_ahriman package-add --source local --no-increment --refresh --now "${package_dirs[@]}"
docker image rm "$IMAGE" >/dev/null 2>&1 || true
