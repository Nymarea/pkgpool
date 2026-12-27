#!/usr/bin/env bash
# Sign and upload a previously built candidate. This script must run only in Publish job.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
readonly ROOT_DIR
readonly STATE_DIR="${PKGPOOL_STATE_DIR:?PKGPOOL_STATE_DIR is required}"
readonly GNUPGHOME_DIR="${PKGPOOL_GNUPGHOME_DIR:?PKGPOOL_GNUPGHOME_DIR is required}"
readonly CONFIG_FILE="${PKGPOOL_PUBLISH_CONFIG_FILE:-$ROOT_DIR/config/ahriman/pkgpool-publish.ini.example}"
readonly AHRIMAN_IMAGE="${PKGPOOL_AHRIMAN_IMAGE:-ghcr.io/arcan1s/ahriman@sha256:2a0f935c3e4638097e63d19a156b2b19456f4fe1f21f6303648272f3fc38b7ba}"
readonly REPOSITORY="${PKGPOOL_REPOSITORY:-nymarea-stable}"
readonly ARCHITECTURE="${PKGPOOL_ARCHITECTURE:-x86_64}"

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

: "${PKGPOOL_GPG_KEY:?PKGPOOL_GPG_KEY is required}"
: "${PKGPOOL_GITHUB_TOKEN:?PKGPOOL_GITHUB_TOKEN is required}"
[[ -d "$STATE_DIR" && -r "$STATE_DIR/ahriman.db" ]] || die "Candidate State is missing or invalid"
[[ -r "$CONFIG_FILE" ]] || die "Publish configuration is not readable"
[[ -d "$GNUPGHOME_DIR" && -r "$GNUPGHOME_DIR" ]] || die "Temporary GnuPG home is missing"
command -v docker >/dev/null 2>&1 || die "Docker is required"
sudo install -d -o 643 -g 643 -m 0755 "$STATE_DIR/packages/$REPOSITORY/$ARCHITECTURE"

run_ahriman() {
    docker run --rm --privileged --init \
        --env "GNUPGHOME=/run/ahriman/gnupg" \
        --env "PKGPOOL_GPG_KEY=$PKGPOOL_GPG_KEY" \
        --env "PKGPOOL_GITHUB_TOKEN=$PKGPOOL_GITHUB_TOKEN" \
        --mount "type=bind,src=$STATE_DIR,dst=/var/lib/ahriman" \
        --mount "type=bind,src=$GNUPGHOME_DIR,dst=/run/ahriman/gnupg" \
        --mount "type=bind,src=$CONFIG_FILE,dst=/etc/ahriman.ini.d/10-pkgpool-publish.ini,readonly" \
        --entrypoint ahriman \
        "$AHRIMAN_IMAGE" \
        --log-handler console -a "$ARCHITECTURE" -r "$REPOSITORY" "$@"
}

run_ahriman service-config-validate --exit-code
run_ahriman repo-sign
run_ahriman repo-triggers ahriman.core.upload.UploadTrigger
