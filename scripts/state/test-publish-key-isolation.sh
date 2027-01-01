#!/usr/bin/env bash
# Prove that untrusted State cannot redirect the temporary signing key into its snapshot.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/../.." && pwd -P)"
readonly ROOT_DIR
REPOSITORY="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" repository.name)"
ARCHITECTURE="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" repository.architecture)"
AHRIMAN_UID="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" ahriman.uid)"
AHRIMAN_GID="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" ahriman.gid)"
readonly REPOSITORY ARCHITECTURE AHRIMAN_UID AHRIMAN_GID
export REPOSITORY ARCHITECTURE AHRIMAN_UID AHRIMAN_GID
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

for command_name in bash realpath mktemp stat find grep awk python3 chown; do
  command -v "$command_name" >/dev/null 2>&1 || die "$command_name is required"
done
(( EUID == 0 )) || die "this test must run as root"

tmp="$(mktemp -d /tmp/pkgpool-publish-key-isolation.XXXXXX)"
cleanup() { rm -rf -- "$tmp"; }
trap cleanup EXIT

state="$tmp/state"
runner_temp="$tmp/runner-temp"
fake_bin="$tmp/bin"
mkdir -p "$state/archive/packages" "$state/archive/repos" \
  "$state/repository/$REPOSITORY/$ARCHITECTURE" "$state/.config/ahriman/pacman.conf.d" \
  "$runner_temp" "$fake_bin"
printf 'synthetic Ahriman database\n' > "$state/ahriman.db"
printf 'stale legacy database signature\n' > "$state/repository/$REPOSITORY/$ARCHITECTURE/$REPOSITORY.db.sig"
printf 'stale archive database signature\n' > "$state/repository/$REPOSITORY/$ARCHITECTURE/$REPOSITORY.db.tar.gz.sig"
chown -R "$AHRIMAN_UID:$AHRIMAN_GID" "$state"

cat > "$fake_bin/sudo" <<'SUDO'
#!/usr/bin/env bash
set -Eeuo pipefail
exec "$@"
SUDO

cat > "$fake_bin/docker" <<'DOCKER'
#!/usr/bin/env bash
set -Eeuo pipefail
printf '%s\n' "$*" >> "$PKGPOOL_TEST_DOCKER_LOG"
case "${1:-}" in
  run)
    for argument in "$@"; do
      case "$argument" in
        type=bind,src=*,dst=/run/ahriman-gnupg)
          source_path="${argument#type=bind,src=}"
          source_path="${source_path%,dst=/run/ahriman-gnupg}"
          state_real="$(realpath -e -- "$PKGPOOL_STATE_DIR")"
          source_real="$(realpath -e -- "$source_path")"
          case "$source_real" in
            "$state_real"|"$state_real"/*)
              printf 'GnuPG home is inside Repository State: %s\n' "$source_real" >&2
              exit 91
              ;;
          esac
          [[ "$(stat -c '%u:%g' "$source_real")" == "$AHRIMAN_UID:$AHRIMAN_GID" ]] || exit 92
          [[ "$(stat -c '%a' "$source_real")" == 700 ]] || exit 93
          [[ -s "$source_real/private-key.asc" ]] || exit 94
          [[ "$(stat -c '%a' "$source_real/private-key.asc")" == 600 ]] || exit 95
          [[ -x "$source_real/bin/gpg" ]] || exit 98
          grep -Fq -- "--homedir /run/ahriman-gnupg" "$source_real/bin/gpg" || exit 99
          printf '%s\n' "$source_real" >> "$PKGPOOL_TEST_GNUPG_PATHS"
          ;;
      esac
    done
    [[ " $* " == *"PATH=/run/ahriman-gnupg/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin"* ]] || {
      printf 'Docker command did not expose the isolated GPG wrapper through PATH\n' >&2
      exit 100
    }
    [[ " $* " == *"GNUPGHOME=/run/ahriman-gnupg"* ]] || {
      printf 'Docker command did not set the external GNUPGHOME path\n' >&2
      exit 96
    }
    [[ " $* " == *"dst=/run/ahriman-gnupg"* ]] || {
      printf 'Docker command is missing the external GnuPG bind mount\n' >&2
      exit 97
    }
    if [[ " $* " == *" --list-secret-keys "* ]]; then
      fingerprint_argument=""
      for argument in "$@"; do
        if [[ "$argument" =~ ^[A-F0-9]{40}$ ]]; then
          fingerprint_argument="$argument"
        fi
      done
      [[ -n "$fingerprint_argument" ]] || exit 96
      printf 'fpr:::::::::%s:\n' "$fingerprint_argument"
    fi
    if [[ " $* " == *" repo-sign "* ]]; then
      printf 'synthetic Ahriman database signature\n' \
        > "$PKGPOOL_STATE_DIR/repository/$REPOSITORY/$ARCHITECTURE/$REPOSITORY.db.tar.gz.sig"
      chown "$AHRIMAN_UID:$AHRIMAN_GID" "$PKGPOOL_STATE_DIR/repository/$REPOSITORY/$ARCHITECTURE/$REPOSITORY.db.tar.gz.sig"
    fi
    ;;
  image)
    ;;
  *)
    printf 'unexpected Docker command: %s\n' "$*" >&2
    exit 90
    ;;
esac
DOCKER
chmod 755 "$fake_bin/sudo" "$fake_bin/docker"

export PATH="$fake_bin:$PATH"
export PKGPOOL_STATE_DIR="$state"
export PKGPOOL_CONFIG_FILE="$ROOT_DIR/config/ahriman/pkgpool-publish.ini.example"
export PKGPOOL_RELEASE_SIGNING_KEY=synthetic-private-key-material
export PKGPOOL_GITHUB_TOKEN=validation-token
export PKGPOOL_TEST_DOCKER_LOG="$tmp/docker.log"
export PKGPOOL_TEST_GNUPG_PATHS="$tmp/gnupg-paths"
export RUNNER_TEMP="$runner_temp"

# An attacker-controlled State symlink must be rejected before the signing
# secret is written anywhere inside the State tree.
ln -s "$state/archive/packages" "$state/.gnupg"
if output="$(bash "$ROOT_DIR/scripts/publish-repository.sh" 2>&1)"; then
  die "publisher accepted a State-controlled .gnupg symlink"
fi
grep -Fq 'unexpected GnuPG home exists inside Repository State' <<<"$output" ||
  die "publisher rejected the symlink for an unexpected reason: $output"
[[ ! -e "$state/archive/packages/private-key.asc" ]] ||
  die "publisher wrote the signing key through the State-controlled symlink"

export PKGPOOL_STATE_IMAGE=ghcr.io/example/pkgpool-state
export PKGPOOL_STATE_TAG=candidate-test
export PKGPOOL_SOURCE_COMMIT=0123456789abcdef0123456789abcdef01234567
PKGPOOL_AHRIMAN_VERSION="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" ahriman.version)"
PKGPOOL_AHRIMAN_IMAGE_DIGEST="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" ahriman.image_digest)"
export PKGPOOL_AHRIMAN_VERSION PKGPOOL_AHRIMAN_IMAGE_DIGEST
export PKGPOOL_STATE_STAGE=candidate
if output="$(bash "$ROOT_DIR/scripts/state/publish.sh" 2>&1)"; then
  die "State publisher accepted a State-controlled .gnupg symlink"
fi
grep -Fq 'GnuPG home must not be stored in Repository State' <<<"$output" ||
  die "State publisher rejected the symlink for an unexpected reason: $output"

rm "$state/.gnupg"
: > "$PKGPOOL_TEST_DOCKER_LOG"
: > "$PKGPOOL_TEST_GNUPG_PATHS"

# The normal signing flow must use a fresh directory outside State and remove
# it on exit, while all Docker consumers see only that external directory.
bash "$ROOT_DIR/scripts/publish-repository.sh"

line_for() {
  awk -v needle="$1" 'index($0, needle) { print NR; exit }' "$PKGPOOL_TEST_DOCKER_LOG"
}
package_sign_line="$(line_for /tmp/sign-package-archives.sh)"
repo_sign_line="$(line_for repo-sign)"
verify_line="$(line_for /tmp/verify-repository-signatures.sh)"
repo_sync_line="$(line_for repo-sync)"
grep -Fq 'PKGPOOL_GITHUB_OWNER=Nymarea' "$PKGPOOL_TEST_DOCKER_LOG" || die "Ahriman publisher did not receive the configured GitHub owner"
grep -Fq 'PKGPOOL_GITHUB_REPOSITORY_NAME=pkgpool' "$PKGPOOL_TEST_DOCKER_LOG" || die "Ahriman publisher did not receive the configured GitHub repository"
grep -Fq 'PKGPOOL_GITHUB_USERNAME=Nymarea' "$PKGPOOL_TEST_DOCKER_LOG" || die "Ahriman publisher did not receive the configured GitHub username"
[[ -n "$package_sign_line" && -n "$repo_sign_line" && -n "$verify_line" && -n "$repo_sync_line" ]] ||
  die "publisher did not invoke the complete Ahriman signing and synchronization flow"
(( package_sign_line < repo_sign_line && repo_sign_line < verify_line && verify_line < repo_sync_line )) ||
  die "publisher invoked signing, verification, or synchronization out of order"
if grep -Fq 'repo-triggers' "$PKGPOOL_TEST_DOCKER_LOG"; then
  die "publisher must use Ahriman repo-sync instead of direct repo-triggers"
fi
database_signature="$state/repository/$REPOSITORY/$ARCHITECTURE/$REPOSITORY.db.sig"
database_archive_signature="$state/repository/$REPOSITORY/$ARCHITECTURE/$REPOSITORY.db.tar.gz.sig"
[[ -L "$database_signature" && -s "$database_archive_signature" ]] ||
  die "publisher did not create the canonical pacman database signature symlink"
[[ "$(realpath -e -- "$database_signature")" == "$(realpath -e -- "$database_archive_signature")" ]] ||
  die "pacman database signature symlink does not target Ahriman's archive signature"
[[ "$(cat "$database_archive_signature")" == "synthetic Ahriman database signature" ]] ||
  die "publisher did not replace the stale Ahriman database signature"
[[ "$(stat -c '%u:%g' "$database_signature")" == "$AHRIMAN_UID:$AHRIMAN_GID" ]] ||
  die "canonical pacman database signature symlink is not owned by Ahriman"
[[ "$(stat -c '%u:%g' "$database_archive_signature")" == "$AHRIMAN_UID:$AHRIMAN_GID" ]] ||
  die "canonical database archive signature owner changed unexpectedly"
python3 "$ROOT_DIR/scripts/state/validate-state-tree.py" --permissions "$state" ||
  die "publisher output does not satisfy the complete State ownership validator"

[[ ! -e "$state/.gnupg" && ! -L "$state/.gnupg" ]] ||
  die "publisher left a GnuPG home inside Repository State"
[[ ! -e "$state/archive/packages/private-key.asc" ]] ||
  die "signing key leaked into archive/packages"
[[ -s "$PKGPOOL_TEST_GNUPG_PATHS" ]] || die "Docker never received the isolated GnuPG home"
while IFS= read -r path; do
  case "$path" in
    "$state"/*) die "GnuPG home was mounted from inside State: $path" ;;
  esac
  [[ ! -e "$path" ]] || die "temporary GnuPG home was not cleaned up: $path"
done < "$PKGPOOL_TEST_GNUPG_PATHS"
leftover="$(find "$runner_temp" -maxdepth 1 -name 'pkgpool-gnupg.*' -print -quit)"
[[ -z "$leftover" ]] || die "temporary GnuPG home remains after publication: $leftover"

if grep -Fq '/var/lib/ahriman/.gnupg' "$PKGPOOL_TEST_DOCKER_LOG"; then
  die "publisher still uses a nested GnuPG mount inside the Ahriman State bind mount"
fi
[[ ! -e "$state/.gnupg" && ! -L "$state/.gnupg" ]] ||
  die "Docker GnuPG mountpoint leaked into the host Repository State tree"

printf 'Publish key isolation test passed: State symlinks are rejected and GnuPG is mounted outside the State bind mount for every Docker command.\n'
