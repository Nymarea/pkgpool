#!/usr/bin/env bash
# Sign and publish an already-built candidate. This script never runs PKGBUILD builds.
set -Eeuo pipefail

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

: "${PKGPOOL_STATE_DIR:?PKGPOOL_STATE_DIR is required}"
: "${PKGPOOL_CONFIG_FILE:?PKGPOOL_CONFIG_FILE is required}"
: "${PKGPOOL_GPG_KEY:?PKGPOOL_GPG_KEY must contain the signing fingerprint}"
: "${PKGPOOL_GPG_PRIVATE_KEY:?PKGPOOL_GPG_PRIVATE_KEY is required}"
: "${PKGPOOL_GITHUB_TOKEN:?PKGPOOL_GITHUB_TOKEN is required}"

readonly IMAGE="${PKGPOOL_AHRIMAN_IMAGE:?PKGPOOL_AHRIMAN_IMAGE is required}"
readonly REPOSITORY="${PKGPOOL_REPOSITORY:-nymarea-stable}"
readonly ARCHITECTURE="${PKGPOOL_ARCHITECTURE:-x86_64}"
readonly GNUPGHOME_DIR="${RUNNER_TEMP:-/tmp}/pkgpool-gnupg"

[[ "$REPOSITORY" == nymarea-stable ]] || die "only nymarea-stable is supported"
[[ "$ARCHITECTURE" == x86_64 ]] || die "only x86_64 is supported"
[[ -s "$PKGPOOL_STATE_DIR/ahriman.db" ]] || die "candidate Ahriman database is missing"
[[ -r "$PKGPOOL_CONFIG_FILE" ]] || die "publish configuration is missing"
command -v docker >/dev/null 2>&1 || die "Docker is required"

umask 077
mkdir -p "$GNUPGHOME_DIR"
chmod 0700 "$GNUPGHOME_DIR"
sudo chown -R 643:643 "$GNUPGHOME_DIR"
sudo chown -R 643:643 "$PKGPOOL_STATE_DIR"

key_file="$GNUPGHOME_DIR/private-key.asc"
printf '%s\n' "$PKGPOOL_GPG_PRIVATE_KEY" > "$key_file"
sudo chown 643:643 "$key_file"
chmod 0600 "$key_file"

cleanup() { rm -rf -- "$GNUPGHOME_DIR"; }
trap cleanup EXIT

docker run --rm --init --user 643:643 \
  --entrypoint gpg \
  --env GNUPGHOME=/run/ahriman/gnupg \
  --mount "type=bind,src=$GNUPGHOME_DIR,dst=/run/ahriman/gnupg" \
  "$IMAGE" --batch --import /run/ahriman/gnupg/private-key.asc

key_listing="$(docker run --rm --init --user 643:643 \
  --entrypoint gpg \
  --env GNUPGHOME=/run/ahriman/gnupg \
  --mount "type=bind,src=$GNUPGHOME_DIR,dst=/run/ahriman/gnupg" \
  "$IMAGE" --batch --with-colons --list-secret-keys "$PKGPOOL_GPG_KEY")"
grep -q '^sec:' <<<"$key_listing" || die "the imported GPG key does not match PKGPOOL_GPG_KEY"

docker run --rm --init \
  --entrypoint ahriman \
  --env "AHRIMAN_REPOSITORY=$REPOSITORY" \
  --env "AHRIMAN_ARCHITECTURE=$ARCHITECTURE" \
  --env "PKGPOOL_GITHUB_TOKEN=$PKGPOOL_GITHUB_TOKEN" \
  --env "PKGPOOL_GPG_KEY=$PKGPOOL_GPG_KEY" \
  --env GNUPGHOME=/run/ahriman/gnupg \
  --mount "type=bind,src=$PKGPOOL_STATE_DIR,dst=/var/lib/ahriman" \
  --mount "type=bind,src=$PKGPOOL_CONFIG_FILE,dst=/etc/ahriman.ini.d/10-pkgpool.ini,readonly" \
  --mount "type=bind,src=$GNUPGHOME_DIR,dst=/run/ahriman/gnupg" \
  "$IMAGE" --log-handler console -a "$ARCHITECTURE" -r "$REPOSITORY" service-config-validate --exit-code

printf 'Signing the current repository database for %s / %s...\n' "$REPOSITORY" "$ARCHITECTURE"
docker run --rm --init \
  --entrypoint ahriman \
  --env "AHRIMAN_REPOSITORY=$REPOSITORY" \
  --env "AHRIMAN_ARCHITECTURE=$ARCHITECTURE" \
  --env "PKGPOOL_GITHUB_TOKEN=$PKGPOOL_GITHUB_TOKEN" \
  --env "PKGPOOL_GPG_KEY=$PKGPOOL_GPG_KEY" \
  --env GNUPGHOME=/run/ahriman/gnupg \
  --mount "type=bind,src=$PKGPOOL_STATE_DIR,dst=/var/lib/ahriman" \
  --mount "type=bind,src=$PKGPOOL_CONFIG_FILE,dst=/etc/ahriman.ini.d/10-pkgpool.ini,readonly" \
  --mount "type=bind,src=$GNUPGHOME_DIR,dst=/run/ahriman/gnupg" \
  "$IMAGE" --log-handler console -a "$ARCHITECTURE" -r "$REPOSITORY" repo-sign

printf 'Uploading the already-built repository assets to GitHub Releases...\n'
docker run --rm --init \
  --entrypoint ahriman \
  --env "AHRIMAN_REPOSITORY=$REPOSITORY" \
  --env "AHRIMAN_ARCHITECTURE=$ARCHITECTURE" \
  --env "PKGPOOL_GITHUB_TOKEN=$PKGPOOL_GITHUB_TOKEN" \
  --env "PKGPOOL_GPG_KEY=$PKGPOOL_GPG_KEY" \
  --env GNUPGHOME=/run/ahriman/gnupg \
  --mount "type=bind,src=$PKGPOOL_STATE_DIR,dst=/var/lib/ahriman" \
  --mount "type=bind,src=$PKGPOOL_CONFIG_FILE,dst=/etc/ahriman.ini.d/10-pkgpool.ini,readonly" \
  --mount "type=bind,src=$GNUPGHOME_DIR,dst=/run/ahriman/gnupg" \
  "$IMAGE" --log-handler console -a "$ARCHITECTURE" -r "$REPOSITORY" repo-triggers ahriman.core.upload.UploadTrigger

[[ -s "$PKGPOOL_STATE_DIR/ahriman.db" ]] || die "Ahriman state disappeared after repository update"
docker image rm "$IMAGE" >/dev/null 2>&1 || true
