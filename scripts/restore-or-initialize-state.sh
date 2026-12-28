#!/usr/bin/env bash
# Restore canonical State, or safely bootstrap it before the first public Release.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
readonly ROOT_DIR

# shellcheck source=scripts/lib/pkgpool-config.sh
source "$ROOT_DIR/scripts/lib/pkgpool-config.sh"
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

: "${PKGPOOL_STATE_IMAGE:?PKGPOOL_STATE_IMAGE is required}"
: "${PKGPOOL_STATE_DIR:?PKGPOOL_STATE_DIR is required}"
: "${PKGPOOL_STATE_MANIFEST:?PKGPOOL_STATE_MANIFEST is required}"
: "${PKGPOOL_CONFIG_FILE:?PKGPOOL_CONFIG_FILE is required}"
: "${PKGPOOL_AHRIMAN_IMAGE:?PKGPOOL_AHRIMAN_IMAGE is required}"
: "${PKGPOOL_AHRIMAN_IMAGE_DIGEST:?PKGPOOL_AHRIMAN_IMAGE_DIGEST is required}"
: "${PKGPOOL_AHRIMAN_VERSION:?PKGPOOL_AHRIMAN_VERSION is required}"
: "${GITHUB_TOKEN:?GITHUB_TOKEN is required}"

REPOSITORY="$(pkgpool_repository)"
ARCHITECTURE="$(pkgpool_architecture)"
readonly REPOSITORY ARCHITECTURE
RELEASE_TAG="$(pkgpool_release_tag)"
readonly RELEASE_TAG
readonly GITHUB_REPOSITORY="${PKGPOOL_GITHUB_REPOSITORY:-${GITHUB_REPOSITORY:-Nymarea/pkgpool}}"
export PKGPOOL_REPOSITORY="$REPOSITORY"
export PKGPOOL_ARCHITECTURE="$ARCHITECTURE"
export PKGPOOL_RELEASE_TAG="$RELEASE_TAG"

[[ "$REPOSITORY" == nymarea-stable && "$ARCHITECTURE" == x86_64 ]] || die "unsupported repository/architecture"
[[ "$RELEASE_TAG" == nymarea-stable-x86_64 ]] || die "unsupported initial Release tag"
[[ -r "$PKGPOOL_CONFIG_FILE" ]] || die "build-only Ahriman config is missing"
command -v curl >/dev/null 2>&1 || die "curl is required"

# A missing State is recoverable only before the first public repository
# Release. If a Release already exists, silently recreating State could
# overwrite the authoritative history behind published packages.
export PKGPOOL_STATE_TAG="snapshot-${GITHUB_RUN_ID:-local}-${GITHUB_RUN_ATTEMPT:-1}"
export PKGPOOL_STATE_PULL_TAG=main
export PKGPOOL_ALLOW_MISSING_STATE=true
bash "$ROOT_DIR/scripts/state/pull.sh"

if [[ -s "$PKGPOOL_STATE_MANIFEST" ]]; then
  printf 'Restored canonical Repository State; no initialization is needed.\n'
  exit 0
fi

[[ ! -s "$PKGPOOL_STATE_DIR/ahriman.db" ]] || die "Ahriman database exists without a State manifest; refusing initialization"
leftover="$(find "$PKGPOOL_STATE_DIR" -mindepth 1 -print -quit)"
[[ -z "$leftover" ]] || die "State directory is not empty but has no manifest: $leftover"

response_file="$(mktemp)"
cleanup() { rm -f -- "$response_file"; }
trap cleanup EXIT
http_status="$(curl --silent --show-error --output "$response_file" --write-out '%{http_code}' \
  --max-time 30 \
  --header "Authorization: Bearer $GITHUB_TOKEN" \
  --header 'Accept: application/vnd.github+json' \
  --header 'X-GitHub-Api-Version: 2022-11-28' \
  "https://api.github.com/repos/$GITHUB_REPOSITORY/releases/tags/$RELEASE_TAG")" \
  || die "could not query the public repository Release; refusing automatic initialization"

case "$http_status" in
  404)
    printf 'No prior State or public Release exists; bootstrapping the first State.\n'
    ;;
  200)
    die "the public Release '$RELEASE_TAG' already exists but canonical State is missing; restore a known-good State snapshot instead of reinitializing"
    ;;
  *)
    cat "$response_file" >&2
    die "GitHub Release lookup returned HTTP $http_status; refusing automatic initialization"
    ;;
esac

export PKGPOOL_STATE_ALREADY_PULLED=true
export PKGPOOL_SOURCE_COMMIT=0000000000000000000000000000000000000000
export PKGPOOL_STATE_STAGE=initialized
export PKGPOOL_UPDATE_MAIN=true
bash "$ROOT_DIR/scripts/setup-ahriman.sh"

# setup-ahriman publishes the initial image but its working tree is not the
# canonical State snapshot. Discard it and restore the exact image we pushed,
# including /metadata/manifest.json, before package selection continues.
sudo rm -rf -- "$PKGPOOL_STATE_DIR"
rm -f -- "$PKGPOOL_STATE_MANIFEST"
export PKGPOOL_ALLOW_MISSING_STATE=false
bash "$ROOT_DIR/scripts/state/pull.sh"

[[ -s "$PKGPOOL_STATE_MANIFEST" ]] || die "initialization published State but its manifest could not be restored"
[[ -s "$PKGPOOL_STATE_DIR/ahriman.db" ]] || die "initialization published State but its Ahriman database could not be restored"
printf 'First Repository State initialized, published, and restored; continuing with package build.\n'
