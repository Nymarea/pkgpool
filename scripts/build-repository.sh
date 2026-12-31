#!/usr/bin/env bash
# Apply package additions/updates and explicit retirements to an isolated State candidate.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
readonly ROOT_DIR

# shellcheck source=scripts/lib/pkgpool-config.sh
source "$ROOT_DIR/scripts/lib/pkgpool-config.sh"

readonly PACKAGES_DIR="$(realpath -e -- "${PKGPOOL_PACKAGES_DIR:-$ROOT_DIR/packages}")"
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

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

package_bases=("$@")
removed_package_bases=()
if [[ -n "${PKGPOOL_REMOVED_PACKAGE_BASES:-}" ]]; then
  read -r -a removed_package_bases <<< "$PKGPOOL_REMOVED_PACKAGE_BASES"
fi
if (("${#package_bases[@]}" == 0 && "${#removed_package_bases[@]}" == 0)); then
  die "at least one package base to build or retire is required"
fi

if (("${#package_bases[@]}" == 1)) && [[ "${package_bases[0]}" == all ]]; then
  # Expand the complete source inventory independently of pending retirements.
  mapfile -t package_bases < <(find "$PACKAGES_DIR" -mindepth 2 -maxdepth 2 -type f -name PKGBUILD -printf '%h\n' | sed "s#^$PACKAGES_DIR/##" | sort -u)
elif [[ " ${package_bases[*]} " == *" all "* ]]; then
  die "'all' cannot be combined with explicit package bases"
fi

declare -A seen=()
for package_base in "${package_bases[@]}" "${removed_package_bases[@]}"; do
  [[ "$package_base" =~ ^[A-Za-z0-9][A-Za-z0-9@._+-]*$ ]] || die "invalid package-base name: $package_base"
  [[ -z "${seen[$package_base]+present}" ]] || die "package base '$package_base' appears more than once or in both build and retirement lists"
  seen["$package_base"]=1
done

package_dirs=()
for package_base in "${package_bases[@]}"; do
  package_dir="$PACKAGES_DIR/$package_base"
  [[ -d "$package_dir" && -f "$package_dir/PKGBUILD" ]] || die "missing PKGBUILD for package base '$package_base'"
  package_dirs+=("/workspace/packages/$package_base")
done
for package_base in "${removed_package_bases[@]}"; do
  [[ ! -f "$PACKAGES_DIR/$package_base/PKGBUILD" ]] || die "retired package '$package_base' still has a PKGBUILD"
done

run_ahriman() {
  local privilege_profile="$1"
  shift
  local -a docker_permissions=()
  case "$privilege_profile" in
    routine)
      # Configuration validation and repository bookkeeping do not run devtools.
      ;;
    build)
      # Ahriman's official Docker guidance identifies SYS_ADMIN for tmpfs and
      # cgroup access for systemd-nspawn. Grant these only to package-add.
      docker_permissions=(
        --cap-add=SYS_ADMIN
        --mount "type=bind,src=/sys/fs/cgroup,dst=/sys/fs/cgroup"
      )
      ;;
    *)
      die "unknown Ahriman Docker permission profile: $privilege_profile"
      ;;
  esac

  docker run --rm --init "${docker_permissions[@]}" \
    --entrypoint ahriman \
    --env "AHRIMAN_REPOSITORY=$REPOSITORY" \
    --env "AHRIMAN_ARCHITECTURE=$ARCHITECTURE" \
    --env GNUPGHOME=/run/ahriman/gnupg \
    --mount "type=bind,src=$PKGPOOL_STATE_DIR,dst=/var/lib/ahriman" \
    --mount "type=bind,src=$PKGPOOL_CONFIG_FILE,dst=/etc/ahriman.ini.d/10-pkgpool.ini,readonly" \
    --mount "type=bind,src=$PACKAGES_DIR,dst=/workspace/packages,readonly" \
    "$IMAGE" --log-handler console -a "$ARCHITECTURE" -r "$REPOSITORY" "$@"
}

run_ahriman routine service-config-validate --exit-code

if (("${#removed_package_bases[@]}" > 0)); then
  printf 'Retiring package bases from Ahriman: %s\n' "${removed_package_bases[*]}"
  # Ahriman updates its local repository database and removes archived package
  # files. No UploadTrigger is configured in this credential-isolated Build profile; this bookkeeping command runs without devtools capabilities.
  run_ahriman routine package-remove "${removed_package_bases[@]}"
fi

if (("${#package_dirs[@]}" > 0)); then
  printf 'Building package bases: %s\n' "${package_bases[*]}"
  # No UploadTrigger, signing key, or Release token is available in this job. Only this devtools build invocation receives SYS_ADMIN and the cgroup mount.
  run_ahriman build package-add --source local --no-changes --no-increment --refresh --now "${package_dirs[@]}"
fi

docker image rm "$IMAGE" >/dev/null 2>&1 || true

# Expose the actual expanded package list so the trusted publisher can bind
# candidate metadata to the State contents (including full "all" rebuilds).
if [[ -n "${PKGPOOL_RESOLVED_PACKAGE_BASES_OUTPUT:-}" ]]; then
  printf 'resolved_package_bases=%s\n' "${package_bases[*]}" >> "$PKGPOOL_RESOLVED_PACKAGE_BASES_OUTPUT"
fi
