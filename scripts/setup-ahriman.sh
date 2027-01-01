#!/usr/bin/env bash
# Initialize an empty, unsigned Ahriman state and publish its first OCI snapshot.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
readonly ROOT_DIR

# shellcheck source=scripts/lib/pkgpool-config.sh
source "$ROOT_DIR/scripts/lib/pkgpool-config.sh"
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

PKGPOOL_STATE_IMAGE="${PKGPOOL_STATE_IMAGE:-$(pkgpool_state_image)}"
: "${PKGPOOL_STATE_TAG:?PKGPOOL_STATE_TAG is required}"
: "${PKGPOOL_STATE_DIR:?PKGPOOL_STATE_DIR is required}"
: "${PKGPOOL_STATE_MANIFEST:?PKGPOOL_STATE_MANIFEST is required}"
: "${PKGPOOL_CONFIG_FILE:?PKGPOOL_CONFIG_FILE is required}"
PKGPOOL_AHRIMAN_IMAGE="$(pkgpool_ahriman_image)"
readonly PKGPOOL_AHRIMAN_IMAGE

REPOSITORY="$(pkgpool_repository)"
ARCHITECTURE="$(pkgpool_architecture)"
readonly REPOSITORY ARCHITECTURE

AHRIMAN_UID="$(pkgpool_ahriman_uid)"
AHRIMAN_GID="$(pkgpool_ahriman_gid)"
readonly AHRIMAN_UID AHRIMAN_GID
command -v git >/dev/null 2>&1 || die "Git is required to record the initialized source revision"
PKGPOOL_SOURCE_COMMIT="$(git -C "$ROOT_DIR" rev-parse --verify 'HEAD^{commit}' 2>/dev/null)" ||
  die "could not determine the checked-out source commit for the initial State watermark"
[[ "$PKGPOOL_SOURCE_COMMIT" =~ ^[0-9a-f]{40}$ ]] ||
  die "the initial State source watermark is not a full Git commit SHA"
[[ -r "$PKGPOOL_CONFIG_FILE" ]] || die "build-only Ahriman config is missing"
command -v docker >/dev/null 2>&1 || die "Docker is required"

mkdir -p "$PKGPOOL_STATE_DIR"
if [[ "${PKGPOOL_STATE_ALREADY_PULLED:-false}" != "true" ]]; then
  bash "$ROOT_DIR/scripts/state/pull.sh"
fi
[[ ! -e "$PKGPOOL_STATE_MANIFEST" ]] || die "Ahriman state already exists; refusing to initialize over it"
[[ ! -s "$PKGPOOL_STATE_DIR/ahriman.db" ]] || die "Ahriman database already exists; refusing to initialize over it"
sudo chown -R "$AHRIMAN_UID:$AHRIMAN_GID" "$PKGPOOL_STATE_DIR"

docker run --rm --init \
  --entrypoint ahriman \
  --env "AHRIMAN_REPOSITORY=$REPOSITORY" \
  --env "AHRIMAN_ARCHITECTURE=$ARCHITECTURE" \
  --mount "type=bind,src=$PKGPOOL_STATE_DIR,dst=/var/lib/ahriman" \
  --mount "type=bind,src=$PKGPOOL_CONFIG_FILE,dst=/etc/ahriman.ini.d/10-pkgpool.ini,readonly" \
  "$PKGPOOL_AHRIMAN_IMAGE" --log-handler console -a "$ARCHITECTURE" -r "$REPOSITORY" \
  service-setup --build-as-user ahriman --packager "Nymarea pkgpool <packages@localhost>"

docker run --rm --init \
  --entrypoint ahriman \
  --env "AHRIMAN_REPOSITORY=$REPOSITORY" \
  --env "AHRIMAN_ARCHITECTURE=$ARCHITECTURE" \
  --mount "type=bind,src=$PKGPOOL_STATE_DIR,dst=/var/lib/ahriman" \
  --mount "type=bind,src=$PKGPOOL_CONFIG_FILE,dst=/etc/ahriman.ini.d/10-pkgpool.ini,readonly" \
  "$PKGPOOL_AHRIMAN_IMAGE" --log-handler console -a "$ARCHITECTURE" -r "$REPOSITORY" service-config-validate --exit-code

# Ahriman creates the service configuration; ensure the empty repository's
# stable archive and repository roots exist before the first State snapshot.
sudo install -d -o "$AHRIMAN_UID" -g "$AHRIMAN_GID" \
  "$PKGPOOL_STATE_DIR/archive/packages" \
  "$PKGPOOL_STATE_DIR/archive/repos" \
  "$PKGPOOL_STATE_DIR/repository/$REPOSITORY/$ARCHITECTURE"

docker image rm "$PKGPOOL_AHRIMAN_IMAGE" >/dev/null 2>&1 || true

export PKGPOOL_SOURCE_COMMIT
export PKGPOOL_STATE_STAGE=initialized
export PKGPOOL_UPDATE_MAIN=true
PKGPOOL_AHRIMAN_VERSION="$(pkgpool_ahriman_version)"
export PKGPOOL_AHRIMAN_VERSION
export PKGPOOL_REPOSITORY="$REPOSITORY"
export PKGPOOL_ARCHITECTURE="$ARCHITECTURE"
bash "$ROOT_DIR/scripts/state/publish.sh"
printf 'Initial unsigned Ahriman state published as %s:main\n' "$PKGPOOL_STATE_IMAGE"
