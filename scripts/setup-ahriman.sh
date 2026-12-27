#!/usr/bin/env bash
# Initialize an empty Ahriman State. Refuses to overwrite existing data.
set -Eeuo pipefail

readonly STATE_DIR="${PKGPOOL_STATE_DIR:?PKGPOOL_STATE_DIR is required}"
readonly AHRIMAN_IMAGE="${PKGPOOL_AHRIMAN_IMAGE:-ghcr.io/arcan1s/ahriman@sha256:2a0f935c3e4638097e63d19a156b2b19456f4fe1f21f6303648272f3fc38b7ba}"
readonly REPOSITORY="${PKGPOOL_REPOSITORY:-nymarea-stable}"
readonly ARCHITECTURE="${PKGPOOL_ARCHITECTURE:-x86_64}"
readonly PACKAGER="${PKGPOOL_PACKAGER:-Nymarea Package Maintainers <pkgpool@localhost>}"

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

command -v docker >/dev/null 2>&1 || die "Docker is required"
[[ "$REPOSITORY" == nymarea-stable && "$ARCHITECTURE" == x86_64 ]] ||
    die "This initializer supports nymarea-stable / x86_64 only"

sudo install -d -o 643 -g 643 -m 0755 "$STATE_DIR"
if find "$STATE_DIR" -mindepth 1 -maxdepth 1 -print -quit | grep -q .; then
    die "Refusing to initialize a non-empty State directory: $STATE_DIR"
fi

docker run --rm --privileged --init \
    --mount "type=bind,src=$STATE_DIR,dst=/var/lib/ahriman" \
    --entrypoint ahriman \
    "$AHRIMAN_IMAGE" \
    --log-handler console -a "$ARCHITECTURE" -r "$REPOSITORY" \
    service-setup --packager "$PACKAGER" --sign-target disabled

sudo install -d -o 643 -g 643 -m 0755 \
    "$STATE_DIR/archive/packages" \
    "$STATE_DIR/repository/$REPOSITORY/$ARCHITECTURE" \
    "$STATE_DIR/packages/$REPOSITORY/$ARCHITECTURE" \
    "$STATE_DIR/.config/ahriman"

sudo chown -R 643:643 "$STATE_DIR"

docker run --rm \
    --mount "type=bind,src=$STATE_DIR,dst=/var/lib/ahriman" \
    --entrypoint ahriman \
    "$AHRIMAN_IMAGE" \
    --log-handler console -a "$ARCHITECTURE" -r "$REPOSITORY" \
    service-config-validate --exit-code

printf 'Initialized empty Ahriman State at %s\n' "$STATE_DIR"
