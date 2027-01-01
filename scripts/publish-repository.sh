#!/usr/bin/env bash
# Sign and publish an already-built candidate. This script never runs PKGBUILD builds.
# Keep GNUPGHOME outside the State mount: nested bind-mount targets can create
# their mountpoint in the host State tree and make it fail the snapshot policy.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
readonly ROOT_DIR

# shellcheck source=scripts/lib/pkgpool-config.sh
source "$ROOT_DIR/scripts/lib/pkgpool-config.sh"

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

: "${PKGPOOL_STATE_DIR:?PKGPOOL_STATE_DIR is required}"
: "${PKGPOOL_CONFIG_FILE:?PKGPOOL_CONFIG_FILE is required}"
: "${PKGPOOL_RELEASE_SIGNING_KEY:?PKGPOOL_RELEASE_SIGNING_KEY is required}"
: "${PKGPOOL_GITHUB_TOKEN:?PKGPOOL_GITHUB_TOKEN is required}"

PKGPOOL_GPG_KEY="$(pkgpool_config_value signing.public_key_fingerprint)"
readonly PKGPOOL_GPG_KEY
[[ "$PKGPOOL_GPG_KEY" =~ ^[A-F0-9]{40}$ ]] || die "config/pkgpool.toml signing.public_key_fingerprint must be a full uppercase 40-character fingerprint"

IMAGE="$(pkgpool_ahriman_image)"
readonly IMAGE
REPOSITORY="$(pkgpool_repository)"
ARCHITECTURE="$(pkgpool_architecture)"
readonly REPOSITORY ARCHITECTURE
AHRIMAN_UID="$(pkgpool_ahriman_uid)"
AHRIMAN_GID="$(pkgpool_ahriman_gid)"
AHRIMAN_OWNER="$AHRIMAN_UID:$AHRIMAN_GID"
readonly AHRIMAN_UID AHRIMAN_GID AHRIMAN_OWNER
PKGPOOL_GITHUB_OWNER="$(pkgpool_github_owner)"
PKGPOOL_GITHUB_REPOSITORY_NAME="$(pkgpool_github_repository_name)"
PKGPOOL_GITHUB_USERNAME="$PKGPOOL_GITHUB_OWNER"
readonly PKGPOOL_GITHUB_OWNER PKGPOOL_GITHUB_REPOSITORY_NAME PKGPOOL_GITHUB_USERNAME

[[ "$PKGPOOL_GPG_KEY" =~ ^[A-F0-9]{40}$ ]] || die "PKGPOOL_GPG_KEY must be a full uppercase 40-character fingerprint"
[[ -s "$PKGPOOL_STATE_DIR/ahriman.db" ]] || die "candidate Ahriman database is missing"
[[ -r "$PKGPOOL_CONFIG_FILE" ]] || die "publish configuration is missing"
[[ ! -e "$PKGPOOL_STATE_DIR/.gnupg" && ! -L "$PKGPOOL_STATE_DIR/.gnupg" ]] ||
  die "unexpected GnuPG home exists inside Repository State"
command -v docker >/dev/null 2>&1 || die "Docker is required"
command -v mktemp >/dev/null 2>&1 || die "mktemp is required"
command -v realpath >/dev/null 2>&1 || die "realpath is required"

umask 077
GNUPGHOME_DIR="$(mktemp -d "${RUNNER_TEMP:-/tmp}/pkgpool-gnupg.XXXXXX")"
readonly GNUPGHOME_DIR
cleanup() { sudo rm -rf -- "$GNUPGHOME_DIR"; }
trap cleanup EXIT

state_root="$(realpath -e -- "$PKGPOOL_STATE_DIR")"
gnupg_root="$(realpath -e -- "$GNUPGHOME_DIR")"
case "$gnupg_root" in
  "$state_root"/*) die "temporary GnuPG home must be outside Repository State" ;;
esac
sudo chmod 0700 "$GNUPGHOME_DIR"
sudo chown "$AHRIMAN_OWNER" "$PKGPOOL_STATE_DIR"

key_file="$GNUPGHOME_DIR/private-key.asc"
printf '%s\n' "$PKGPOOL_RELEASE_SIGNING_KEY" | sudo tee "$key_file" >/dev/null
sudo chown "$AHRIMAN_OWNER" "$key_file"
sudo chmod 0600 "$key_file"
install -d -m 0755 "$GNUPGHOME_DIR/bin"
install -m 0755 "$ROOT_DIR/scripts/ahriman-gpg-wrapper.sh" "$GNUPGHOME_DIR/bin/gpg"
sudo chown -R "$AHRIMAN_OWNER" "$GNUPGHOME_DIR"
sudo chmod 0700 "$GNUPGHOME_DIR"

docker run --rm --init --user "$AHRIMAN_OWNER" \
  --entrypoint gpg \
  --env GNUPGHOME=/run/ahriman-gnupg \
  --env PATH=/run/ahriman-gnupg/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin \
  --mount "type=bind,src=$GNUPGHOME_DIR,dst=/run/ahriman-gnupg" \
  "$IMAGE" --batch --import /run/ahriman-gnupg/private-key.asc

key_listing="$(docker run --rm --init --user "$AHRIMAN_OWNER" \
  --entrypoint gpg \
  --env GNUPGHOME=/run/ahriman-gnupg \
  --env PATH=/run/ahriman-gnupg/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin \
  --mount "type=bind,src=$GNUPGHOME_DIR,dst=/run/ahriman-gnupg" \
  "$IMAGE" --batch --with-colons --list-secret-keys "$PKGPOOL_GPG_KEY")"
awk -F: -v expected="$PKGPOOL_GPG_KEY" '$1 == "fpr" && $10 == expected { found = 1 } END { exit !found }' <<<"$key_listing" || die "the imported GPG secret key fingerprint does not match PKGPOOL_GPG_KEY"

# Ahriman expects its signing key to be ultimately trusted in its GnuPG home.
printf '%s:6:\n' "$PKGPOOL_GPG_KEY" | docker run --rm --init -i --user "$AHRIMAN_OWNER" --entrypoint gpg --env GNUPGHOME=/run/ahriman-gnupg --env PATH=/run/ahriman-gnupg/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin --mount "type=bind,src=$GNUPGHOME_DIR,dst=/run/ahriman-gnupg" "$IMAGE" --batch --import-ownertrust

docker run --rm --init \
  --entrypoint ahriman \
  --env "AHRIMAN_REPOSITORY=$REPOSITORY" \
  --env "AHRIMAN_ARCHITECTURE=$ARCHITECTURE" \
  --env "PKGPOOL_GITHUB_TOKEN=$PKGPOOL_GITHUB_TOKEN" \
  --env "PKGPOOL_GITHUB_OWNER=$PKGPOOL_GITHUB_OWNER" \
  --env "PKGPOOL_GITHUB_REPOSITORY_NAME=$PKGPOOL_GITHUB_REPOSITORY_NAME" \
  --env "PKGPOOL_GITHUB_USERNAME=$PKGPOOL_GITHUB_USERNAME" \
  --env "PKGPOOL_GPG_KEY=$PKGPOOL_GPG_KEY" \
  --env GNUPGHOME=/run/ahriman-gnupg \
  --env PATH=/run/ahriman-gnupg/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin \
  --mount "type=bind,src=$PKGPOOL_STATE_DIR,dst=/var/lib/ahriman" \
  --mount "type=bind,src=$PKGPOOL_CONFIG_FILE,dst=/etc/ahriman.ini.d/10-pkgpool.ini,readonly" \
  --mount "type=bind,src=$GNUPGHOME_DIR,dst=/run/ahriman-gnupg" \
  "$IMAGE" --log-handler console -a "$ARCHITECTURE" -r "$REPOSITORY" service-config-validate --exit-code

# Package paths exposed by Ahriman's repository database are symlinks into
# archive/packages. Keep Nymarea's narrow signer for package signatures so the
# detached signatures live beside the canonical archive files, not beside the
# repository symlinks.
printf 'Signing canonical package archives...\n'
docker run --rm --init --user "$AHRIMAN_OWNER" \
  --entrypoint bash \
  --env "PKGPOOL_REPOSITORY=$REPOSITORY" \
  --env "PKGPOOL_ARCHITECTURE=$ARCHITECTURE" \
  --env "PKGPOOL_GPG_KEY=$PKGPOOL_GPG_KEY" \
  --env GNUPGHOME=/run/ahriman-gnupg \
  --env PATH=/run/ahriman-gnupg/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin \
  --mount "type=bind,src=$PKGPOOL_STATE_DIR,dst=/var/lib/ahriman" \
  --mount "type=bind,src=$GNUPGHOME_DIR,dst=/run/ahriman-gnupg" \
  --mount "type=bind,src=$ROOT_DIR/scripts/sign-package-archives.sh,dst=/tmp/sign-package-archives.sh,readonly" \
  "$IMAGE" /tmp/sign-package-archives.sh

# The supported Ahriman runtime uses GPG without --yes for repository signatures. Remove only
# the exact database signature so repo-sign can recreate it non-interactively.
repository_dir="$PKGPOOL_STATE_DIR/repository/$REPOSITORY/$ARCHITECTURE"
repository_dir_real="$(realpath -e -- "$repository_dir")"
[[ "$repository_dir_real" == "$state_root/repository/$REPOSITORY/$ARCHITECTURE" ]] ||
  die "repository directory resolves outside its expected State location: $repository_dir -> $repository_dir_real"

# The supported Ahriman runtime signs Repo.repo_path (<repo>.db.tar.gz). Remove both
# the legacy flat signature and any previous archive signature before signing.
database_signature="$repository_dir/$REPOSITORY.db.sig"
database_archive_signature="$repository_dir/$REPOSITORY.db.tar.gz.sig"
if [[ -L "$database_signature" ]]; then
  expected_target="$(realpath -m -- "$database_archive_signature")"
  actual_target="$(realpath -m -- "$database_signature")"
  [[ "$actual_target" == "$expected_target" ]] ||
    die "repository database signature symlink has an unexpected target: $database_signature -> $actual_target"
fi
for signature_path in "$database_signature" "$database_archive_signature"; do
  [[ ! -L "$signature_path" || "$signature_path" == "$database_signature" ]] ||
    die "repository archive database signature must not be a symlink: $signature_path"
  [[ ! -e "$signature_path" || -f "$signature_path" ]] ||
    die "repository database signature is not a regular file: $signature_path"
  sudo rm -f -- "$signature_path"
done

printf 'Signing the repository database with Ahriman...\n'
docker run --rm --init --user "$AHRIMAN_OWNER" \
  --entrypoint ahriman \
  --env "AHRIMAN_REPOSITORY=$REPOSITORY" \
  --env "AHRIMAN_ARCHITECTURE=$ARCHITECTURE" \
  --env "PKGPOOL_GITHUB_TOKEN=$PKGPOOL_GITHUB_TOKEN" \
  --env "PKGPOOL_GITHUB_OWNER=$PKGPOOL_GITHUB_OWNER" \
  --env "PKGPOOL_GITHUB_REPOSITORY_NAME=$PKGPOOL_GITHUB_REPOSITORY_NAME" \
  --env "PKGPOOL_GITHUB_USERNAME=$PKGPOOL_GITHUB_USERNAME" \
  --env "PKGPOOL_GPG_KEY=$PKGPOOL_GPG_KEY" \
  --env GNUPGHOME=/run/ahriman-gnupg \
  --env PATH=/run/ahriman-gnupg/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin \
  --mount "type=bind,src=$PKGPOOL_STATE_DIR,dst=/var/lib/ahriman" \
  --mount "type=bind,src=$PKGPOOL_CONFIG_FILE,dst=/etc/ahriman.ini.d/10-pkgpool.ini,readonly" \
  --mount "type=bind,src=$GNUPGHOME_DIR,dst=/run/ahriman-gnupg" \
  "$IMAGE" --log-handler console -a "$ARCHITECTURE" -r "$REPOSITORY" repo-sign

# ALPM's canonical database name is <repo>.db.sig, a symlink to the signature
# of the compressed database. Ahriman signs the archive itself; create only
# this compatibility link, atomically, without generating a second signature.
[[ -s "$database_archive_signature" && ! -L "$database_archive_signature" ]] ||
  die "Ahriman did not create the expected repository archive signature: $database_archive_signature"
[[ ! -e "$database_signature" && ! -L "$database_signature" ]] ||
  die "repository database signature path unexpectedly exists: $database_signature"
temporary_signature_link="$(sudo mktemp "$repository_dir/.pkgpool-db-signature.XXXXXX")"
sudo rm -f -- "$temporary_signature_link"
if ! sudo ln -s -- "$REPOSITORY.db.tar.gz.sig" "$temporary_signature_link" ||
   ! sudo mv -fT -- "$temporary_signature_link" "$database_signature"; then
  sudo rm -f -- "$temporary_signature_link"
  die "could not create the canonical pacman database signature symlink"
fi
# chown follows symlinks by default. The State validator uses lstat(), so
# explicitly change the link itself to Ahriman's UID/GID without touching its
# signed archive target.
sudo chown -h "$AHRIMAN_OWNER" "$database_signature"
[[ "$(stat -c '%u:%g' "$database_signature")" == "$AHRIMAN_OWNER" ]] ||
  die "canonical pacman database signature link has incorrect ownership"
[[ -L "$database_signature" ]] ||
  die "canonical pacman database signature link was not created"
[[ "$(realpath -e -- "$database_signature")" == "$(realpath -e -- "$database_archive_signature")" ]] ||
  die "canonical pacman database signature link resolves to the wrong file"

printf 'Verifying repository database and package signatures before upload...\n'
docker run --rm --init --user "$AHRIMAN_OWNER" \
  --entrypoint bash \
  --env "PKGPOOL_REPOSITORY=$REPOSITORY" \
  --env "PKGPOOL_ARCHITECTURE=$ARCHITECTURE" \
  --env GNUPGHOME=/run/ahriman-gnupg \
  --env PATH=/run/ahriman-gnupg/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin \
  --mount "type=bind,src=$PKGPOOL_STATE_DIR,dst=/var/lib/ahriman,readonly" \
  --mount "type=bind,src=$GNUPGHOME_DIR,dst=/run/ahriman-gnupg" \
  --mount "type=bind,src=$ROOT_DIR/scripts/verify-repository-signatures.sh,dst=/tmp/verify-repository-signatures.sh,readonly" \
  "$IMAGE" /tmp/verify-repository-signatures.sh

printf 'Synchronizing the verified repository with GitHub Releases...\n'
docker run --rm --init --user "$AHRIMAN_OWNER" \
  --entrypoint ahriman \
  --env "AHRIMAN_REPOSITORY=$REPOSITORY" \
  --env "AHRIMAN_ARCHITECTURE=$ARCHITECTURE" \
  --env "PKGPOOL_GITHUB_TOKEN=$PKGPOOL_GITHUB_TOKEN" \
  --env "PKGPOOL_GITHUB_OWNER=$PKGPOOL_GITHUB_OWNER" \
  --env "PKGPOOL_GITHUB_REPOSITORY_NAME=$PKGPOOL_GITHUB_REPOSITORY_NAME" \
  --env "PKGPOOL_GITHUB_USERNAME=$PKGPOOL_GITHUB_USERNAME" \
  --env GNUPGHOME=/run/ahriman-gnupg \
  --env PATH=/run/ahriman-gnupg/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin \
  --mount "type=bind,src=$PKGPOOL_STATE_DIR,dst=/var/lib/ahriman" \
  --mount "type=bind,src=$PKGPOOL_CONFIG_FILE,dst=/etc/ahriman.ini.d/10-pkgpool.ini,readonly" \
  --mount "type=bind,src=$GNUPGHOME_DIR,dst=/run/ahriman-gnupg" \
  "$IMAGE" --log-handler console -a "$ARCHITECTURE" -r "$REPOSITORY" repo-sync

[[ -s "$PKGPOOL_STATE_DIR/ahriman.db" ]] || die "Ahriman state disappeared after repository update"
docker image rm "$IMAGE" >/dev/null 2>&1 || true
