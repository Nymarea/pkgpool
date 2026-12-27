#!/usr/bin/env bash
# Build and publish selected local package bases through Ahriman.
# Run only on the dedicated, trusted self-hosted runner.
set -Eeuo pipefail

readonly ROOT_DIR="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
readonly PACKAGES_DIR="$ROOT_DIR/packages"

die() {
    printf 'error: %s\n' "$*" >&2
    exit 1
}

usage() {
    cat <<'USAGE'
Usage:
  scripts/build-repository.sh all
  scripts/build-repository.sh <pkgbase> [<pkgbase> ...]

Required environment:
  PKGPOOL_STATE_DIR       Persistent host directory mounted at /var/lib/ahriman
  PKGPOOL_CONFIG_FILE     Active host Ahriman override file
  PKGPOOL_GNUPGHOME_DIR   Persistent GnuPG home for the Ahriman container user
  PKGPOOL_GITHUB_TOKEN    Token allowed to create/update Nymarea/pkgpool releases
  PKGPOOL_GPG_KEY         Repository signing-key fingerprint

Optional environment:
  PKGPOOL_AHRIMAN_IMAGE   Default: ghcr.io/arcan1s/ahriman:2.24.0
  PKGPOOL_REPOSITORY      Default: nymarea-stable
  PKGPOOL_ARCHITECTURE    Default: x86_64

This bootstrap supports nymarea-stable / x86_64 only.
USAGE
}

if (($# == 0)); then
    usage >&2
    exit 2
fi

: "${PKGPOOL_STATE_DIR:?PKGPOOL_STATE_DIR must point to persistent host storage}"
: "${PKGPOOL_CONFIG_FILE:?PKGPOOL_CONFIG_FILE must point to the active host Ahriman override}"
: "${PKGPOOL_GNUPGHOME_DIR:?PKGPOOL_GNUPGHOME_DIR must point to the persistent host GnuPG home}"
: "${PKGPOOL_GITHUB_TOKEN:?PKGPOOL_GITHUB_TOKEN is required to publish GitHub Releases}"
: "${PKGPOOL_GPG_KEY:?PKGPOOL_GPG_KEY must contain the signing-key fingerprint}"

readonly AHRIMAN_IMAGE="${PKGPOOL_AHRIMAN_IMAGE:-ghcr.io/arcan1s/ahriman:2.24.0}"
readonly AHRIMAN_REPOSITORY="${PKGPOOL_REPOSITORY:-nymarea-stable}"
readonly AHRIMAN_ARCHITECTURE="${PKGPOOL_ARCHITECTURE:-x86_64}"

[[ -d "$PKGPOOL_STATE_DIR" && -w "$PKGPOOL_STATE_DIR" ]] || die "Ahriman state directory must exist and be writable: $PKGPOOL_STATE_DIR"
[[ -f "$PKGPOOL_CONFIG_FILE" && -r "$PKGPOOL_CONFIG_FILE" ]] || die "active Ahriman config is not readable: $PKGPOOL_CONFIG_FILE"
[[ -d "$PKGPOOL_GNUPGHOME_DIR" && -r "$PKGPOOL_GNUPGHOME_DIR" && -w "$PKGPOOL_GNUPGHOME_DIR" ]] || die "GnuPG home must exist and be accessible: $PKGPOOL_GNUPGHOME_DIR"
[[ -d "$PACKAGES_DIR" ]] || die "package source directory is missing: $PACKAGES_DIR"
command -v docker >/dev/null 2>&1 || die "Docker is required on the self-hosted runner"

for host_path in "$PKGPOOL_STATE_DIR" "$PKGPOOL_CONFIG_FILE" "$PKGPOOL_GNUPGHOME_DIR" "$PACKAGES_DIR"; do
    [[ "$host_path" != *","* ]] || die "Docker bind-mount paths must not contain commas: $host_path"
done

[[ "$AHRIMAN_REPOSITORY" == "nymarea-stable" ]] || die "this bootstrap supports nymarea-stable only"
[[ "$AHRIMAN_ARCHITECTURE" == "x86_64" ]] || die "this bootstrap supports x86_64 only"

if [[ "$1" == "all" ]]; then
    (($# == 1)) || die "'all' cannot be combined with individual package bases"
    mapfile -t package_bases < <(
        find "$PACKAGES_DIR" -mindepth 2 -maxdepth 2 -type f -name PKGBUILD -printf '%h\n' |
            sed "s#^$PACKAGES_DIR/##" |
            sort -u
    )
else
    package_bases=("$@")
fi

if (("${#package_bases[@]}" == 0)); then
    printf 'No package bases selected; nothing to build.\n'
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
        --env "AHRIMAN_REPOSITORY=$AHRIMAN_REPOSITORY" \
        --env "AHRIMAN_ARCHITECTURE=$AHRIMAN_ARCHITECTURE" \
        --env "PKGPOOL_GITHUB_TOKEN=$PKGPOOL_GITHUB_TOKEN" \
        --env "PKGPOOL_GPG_KEY=$PKGPOOL_GPG_KEY" \
        --env "GNUPGHOME=/run/ahriman/gnupg" \
        --mount "type=bind,src=$PKGPOOL_STATE_DIR,dst=/var/lib/ahriman" \
        --mount "type=bind,src=$PKGPOOL_CONFIG_FILE,dst=/etc/ahriman.ini.d/10-pkgpool.ini,readonly" \
        --mount "type=bind,src=$PKGPOOL_GNUPGHOME_DIR,dst=/run/ahriman/gnupg" \
        --mount "type=bind,src=$PACKAGES_DIR,dst=/workspace/packages,readonly" \
        "$AHRIMAN_IMAGE" \
        --log-handler console \
        -a "$AHRIMAN_ARCHITECTURE" \
        -r "$AHRIMAN_REPOSITORY" \
        "$@"
}

printf 'Validating active Ahriman configuration...\n'
run_ahriman service-config-validate --exit-code

printf 'Registering and building: %s\n' "${package_bases[*]}"
# Ahriman treats local PKGBUILDs as manually managed sources. Re-register
# changed package bases explicitly; --no-increment leaves pkgrel to maintainers.
run_ahriman package-add --source local --no-increment --now "${package_dirs[@]}"

printf 'Ahriman finished the requested build and publication operation.\n'
