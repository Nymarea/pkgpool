#!/usr/bin/env bash
# Sign and publish an already-built candidate. This script never runs PKGBUILD builds.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
readonly ROOT_DIR

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

: "${PKGPOOL_STATE_DIR:?PKGPOOL_STATE_DIR is required}"
: "${PKGPOOL_CONFIG_FILE:?PKGPOOL_CONFIG_FILE is required}"
: "${PKGPOOL_GPG_KEY:?PKGPOOL_GPG_KEY must contain the signing fingerprint}"
: "${PKGPOOL_GPG_PRIVATE_KEY:?PKGPOOL_GPG_PRIVATE_KEY is required}"
: "${PKGPOOL_GITHUB_TOKEN:?PKGPOOL_GITHUB_TOKEN is required}"

readonly IMAGE="${PKGPOOL_AHRIMAN_IMAGE:?PKGPOOL_AHRIMAN_IMAGE is required}"
readonly REPOSITORY="${PKGPOOL_REPOSITORY:-nymarea-stable}"
readonly ARCHITECTURE="${PKGPOOL_ARCHITECTURE:-x86_64}"
readonly GNUPGHOME_DIR="$PKGPOOL_STATE_DIR/.gnupg"

[[ "$REPOSITORY" == nymarea-stable ]] || die "only nymarea-stable is supported"
[[ "$ARCHITECTURE" == x86_64 ]] || die "only x86_64 is supported"
[[ "$PKGPOOL_GPG_KEY" =~ ^[A-F0-9]{40}$ ]] || die "PKGPOOL_GPG_KEY must be a full uppercase 40-character fingerprint"
[[ -s "$PKGPOOL_STATE_DIR/ahriman.db" ]] || die "candidate Ahriman database is missing"
[[ -r "$PKGPOOL_CONFIG_FILE" ]] || die "publish configuration is missing"
command -v docker >/dev/null 2>&1 || die "Docker is required"

umask 077
sudo install -d -o 643 -g 643 -m 0700 "$GNUPGHOME_DIR"
sudo chown 643:643 "$PKGPOOL_STATE_DIR"

cleanup() { sudo rm -rf -- "$GNUPGHOME_DIR"; }
trap cleanup EXIT

key_file="$GNUPGHOME_DIR/private-key.asc"
printf '%s\n' "$PKGPOOL_GPG_PRIVATE_KEY" | sudo tee "$key_file" >/dev/null
sudo chown 643:643 "$key_file"
sudo chmod 0600 "$key_file"

docker run --rm --init --user 643:643 \
  --entrypoint gpg \
  --env GNUPGHOME=/var/lib/ahriman/.gnupg \
  --mount "type=bind,src=$GNUPGHOME_DIR,dst=/var/lib/ahriman/.gnupg" \
  "$IMAGE" --batch --import /var/lib/ahriman/.gnupg/private-key.asc

key_listing="$(docker run --rm --init --user 643:643 \
  --entrypoint gpg \
  --env GNUPGHOME=/var/lib/ahriman/.gnupg \
  --mount "type=bind,src=$GNUPGHOME_DIR,dst=/var/lib/ahriman/.gnupg" \
  "$IMAGE" --batch --with-colons --list-secret-keys "$PKGPOOL_GPG_KEY")"
awk -F: -v expected="$PKGPOOL_GPG_KEY" '$1 == "fpr" && $10 == expected { found = 1 } END { exit !found }' <<<"$key_listing" || die "the imported GPG secret key fingerprint does not match PKGPOOL_GPG_KEY"

# Ahriman expects its signing key to be ultimately trusted in its GnuPG home.
printf '%s:6:\n' "$PKGPOOL_GPG_KEY" | docker run --rm --init -i --user 643:643 --entrypoint gpg --env GNUPGHOME=/var/lib/ahriman/.gnupg --mount "type=bind,src=$GNUPGHOME_DIR,dst=/var/lib/ahriman/.gnupg" "$IMAGE" --batch --import-ownertrust

docker run --rm --init \
  --entrypoint ahriman \
  --env "AHRIMAN_REPOSITORY=$REPOSITORY" \
  --env "AHRIMAN_ARCHITECTURE=$ARCHITECTURE" \
  --env "PKGPOOL_GITHUB_TOKEN=$PKGPOOL_GITHUB_TOKEN" \
  --env "PKGPOOL_GPG_KEY=$PKGPOOL_GPG_KEY" \
  --env GNUPGHOME=/var/lib/ahriman/.gnupg \
  --mount "type=bind,src=$PKGPOOL_STATE_DIR,dst=/var/lib/ahriman" \
  --mount "type=bind,src=$PKGPOOL_CONFIG_FILE,dst=/etc/ahriman.ini.d/10-pkgpool.ini,readonly" \
  --mount "type=bind,src=$GNUPGHOME_DIR,dst=/var/lib/ahriman/.gnupg" \
  "$IMAGE" --log-handler console -a "$ARCHITECTURE" -r "$REPOSITORY" service-config-validate --exit-code

printf 'Signing the current repository database for %s / %s...\n' "$REPOSITORY" "$ARCHITECTURE"
docker run --rm --init \
  --entrypoint ahriman \
  --env "AHRIMAN_REPOSITORY=$REPOSITORY" \
  --env "AHRIMAN_ARCHITECTURE=$ARCHITECTURE" \
  --env "PKGPOOL_GITHUB_TOKEN=$PKGPOOL_GITHUB_TOKEN" \
  --env "PKGPOOL_GPG_KEY=$PKGPOOL_GPG_KEY" \
  --env GNUPGHOME=/var/lib/ahriman/.gnupg \
  --mount "type=bind,src=$PKGPOOL_STATE_DIR,dst=/var/lib/ahriman" \
  --mount "type=bind,src=$PKGPOOL_CONFIG_FILE,dst=/etc/ahriman.ini.d/10-pkgpool.ini,readonly" \
  --mount "type=bind,src=$GNUPGHOME_DIR,dst=/var/lib/ahriman/.gnupg" \
  --workdir "/var/lib/ahriman/repository/$REPOSITORY/$ARCHITECTURE" \
  "$IMAGE" --log-handler console -a "$ARCHITECTURE" -r "$REPOSITORY" repo-sign

printf 'Signing package archives with absolute repository paths...\n'
docker run --rm --init --user 643:643 \
  --entrypoint bash \
  --env "PKGPOOL_REPOSITORY=$REPOSITORY" \
  --env "PKGPOOL_ARCHITECTURE=$ARCHITECTURE" \
  --env "PKGPOOL_GPG_KEY=$PKGPOOL_GPG_KEY" \
  --env GNUPGHOME=/var/lib/ahriman/.gnupg \
  --mount "type=bind,src=$PKGPOOL_STATE_DIR,dst=/var/lib/ahriman" \
  --mount "type=bind,src=$GNUPGHOME_DIR,dst=/var/lib/ahriman/.gnupg" \
  --mount "type=bind,src=$ROOT_DIR/scripts/sign-package-archives.sh,dst=/tmp/sign-package-archives.sh,readonly" \
  "$IMAGE" /tmp/sign-package-archives.sh

printf 'Verifying package and database signatures before upload...\n'
docker run --rm --init --user 643:643 \
  --entrypoint bash \
  --env GNUPGHOME=/var/lib/ahriman/.gnupg \
  --mount "type=bind,src=$PKGPOOL_STATE_DIR,dst=/var/lib/ahriman,readonly" \
  --mount "type=bind,src=$GNUPGHOME_DIR,dst=/var/lib/ahriman/.gnupg" \
  "$IMAGE" -euo pipefail -c '
    repo_dir="/var/lib/ahriman/repository/$1/$2"
    database="$repo_dir/$1.db"
    [[ -s "$database" && -s "$database.sig" ]]
    gpg --batch --verify "$database.sig" "$database"
    shopt -s nullglob
    packages=("$repo_dir"/*.pkg.tar.*)
    package_count=0
    for package in "${packages[@]}"; do
      [[ "$package" == *.sig ]] && continue
      [[ -s "$package.sig" ]] || { echo "missing package signature: $package.sig" >&2; exit 1; }
      gpg --batch --verify "$package.sig" "$package"
      ((package_count += 1))
    done
    (( package_count > 0 )) || { echo "no package archives found in repository" >&2; exit 1; }
  ' bash "$REPOSITORY" "$ARCHITECTURE"

printf 'Uploading the already-built repository assets to GitHub Releases...\n'
docker run --rm --init \
  --entrypoint ahriman \
  --env "AHRIMAN_REPOSITORY=$REPOSITORY" \
  --env "AHRIMAN_ARCHITECTURE=$ARCHITECTURE" \
  --env "PKGPOOL_GITHUB_TOKEN=$PKGPOOL_GITHUB_TOKEN" \
  --env "PKGPOOL_GPG_KEY=$PKGPOOL_GPG_KEY" \
  --env GNUPGHOME=/var/lib/ahriman/.gnupg \
  --mount "type=bind,src=$PKGPOOL_STATE_DIR,dst=/var/lib/ahriman" \
  --mount "type=bind,src=$PKGPOOL_CONFIG_FILE,dst=/etc/ahriman.ini.d/10-pkgpool.ini,readonly" \
  --mount "type=bind,src=$GNUPGHOME_DIR,dst=/var/lib/ahriman/.gnupg" \
  "$IMAGE" --log-handler console -a "$ARCHITECTURE" -r "$REPOSITORY" repo-triggers ahriman.core.upload.UploadTrigger

[[ -s "$PKGPOOL_STATE_DIR/ahriman.db" ]] || die "Ahriman state disappeared after repository update"
docker image rm "$IMAGE" >/dev/null 2>&1 || true
