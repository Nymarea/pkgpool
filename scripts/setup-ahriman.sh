#!/usr/bin/env bash
# Initialize the persistent Ahriman repository once on the trusted build host.
set -Eeuo pipefail

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

: "${PKGPOOL_STATE_DIR:?PKGPOOL_STATE_DIR is required}"
: "${PKGPOOL_CONFIG_FILE:?PKGPOOL_CONFIG_FILE is required}"
: "${PKGPOOL_GNUPGHOME_DIR:?PKGPOOL_GNUPGHOME_DIR is required}"
: "${PKGPOOL_GITHUB_TOKEN:?PKGPOOL_GITHUB_TOKEN is required}"
: "${PKGPOOL_GPG_KEY:?PKGPOOL_GPG_KEY must contain the signing-key fingerprint}"

readonly IMAGE="${PKGPOOL_AHRIMAN_IMAGE:-ghcr.io/arcan1s/ahriman:2.24.0}"
readonly REPOSITORY="${PKGPOOL_REPOSITORY:-nymarea-stable}"
readonly ARCHITECTURE="${PKGPOOL_ARCHITECTURE:-x86_64}"
readonly PACKAGER="${PKGPOOL_PACKAGER:-Nymarea pkgpool <packages@localhost>}"
readonly MARKER="${PKGPOOL_CONFIG_FILE}.initialized"

[[ "$REPOSITORY" == nymarea-stable ]] || die "only nymarea-stable is supported"
[[ "$ARCHITECTURE" == x86_64 ]] || die "only x86_64 is supported"
[[ -d "$PKGPOOL_STATE_DIR" && -w "$PKGPOOL_STATE_DIR" ]] || die "state directory must exist and be writable"
[[ -f "$PKGPOOL_CONFIG_FILE" && -r "$PKGPOOL_CONFIG_FILE" ]] || die "active Ahriman config is not readable"
[[ -d "$PKGPOOL_GNUPGHOME_DIR" && -r "$PKGPOOL_GNUPGHOME_DIR" && -w "$PKGPOOL_GNUPGHOME_DIR" ]] || die "GnuPG home must exist and be accessible"
command -v docker >/dev/null 2>&1 || die "Docker is required"
[[ ! -e "$MARKER" ]] || die "Ahriman is already initialized; refusing to run setup again"

for path in "$PKGPOOL_STATE_DIR" "$PKGPOOL_CONFIG_FILE" "$PKGPOOL_GNUPGHOME_DIR"; do
  [[ "$path" != *","* ]] || die "Docker bind-mount paths must not contain commas: $path"
done

run_ahriman() {
  docker run --rm --init \
    --env "AHRIMAN_REPOSITORY=$REPOSITORY" \
    --env "AHRIMAN_ARCHITECTURE=$ARCHITECTURE" \
    --env "PKGPOOL_GITHUB_TOKEN=$PKGPOOL_GITHUB_TOKEN" \
    --env "PKGPOOL_GPG_KEY=$PKGPOOL_GPG_KEY" \
    --env GNUPGHOME=/run/ahriman/gnupg \
    --mount "type=bind,src=$PKGPOOL_STATE_DIR,dst=/var/lib/ahriman" \
    --mount "type=bind,src=$PKGPOOL_CONFIG_FILE,dst=/etc/ahriman.ini.d/10-pkgpool.ini,readonly" \
    --mount "type=bind,src=$PKGPOOL_GNUPGHOME_DIR,dst=/run/ahriman/gnupg" \
    "$IMAGE" --log-handler console -a "$ARCHITECTURE" -r "$REPOSITORY" "$@"
}

printf 'Initializing Ahriman repository %s / %s...\n' "$REPOSITORY" "$ARCHITECTURE"
run_ahriman service-setup --build-as-user ahriman --packager "$PACKAGER" \
  --sign-target repository --sign-key "$PKGPOOL_GPG_KEY"

printf 'Validating generated and overridden configuration...\n'
run_ahriman service-config-validate --exit-code

umask 077
printf 'initialized repository=%s architecture=%s image=%s\n' "$REPOSITORY" "$ARCHITECTURE" "$IMAGE" > "$MARKER"
printf 'Ahriman initialization completed. Marker: %s\n' "$MARKER"
