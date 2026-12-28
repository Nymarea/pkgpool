#!/usr/bin/env bash
# Test Release asset name and SHA-256 verification without contacting GitHub.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/../.." && pwd -P)"
readonly ROOT_DIR
die() { printf 'error: %s\n' "$*" >&2; exit 1; }
for command_name in bash jq sha256sum find; do
  command -v "$command_name" >/dev/null 2>&1 || die "$command_name is required"
done

tmp="$(mktemp -d /tmp/pkgpool-release-verification.XXXXXX)"
cleanup() { rm -rf -- "$tmp"; }
trap cleanup EXIT
chmod 755 "$tmp"
local_state="$tmp/state"
remote_assets="$tmp/remote-assets"
fake_bin="$tmp/bin"
mkdir -p "$local_state/repository/nymarea-stable/x86_64" "$remote_assets" "$fake_bin"
repository_dir="$local_state/repository/nymarea-stable/x86_64"

printf 'database bytes\n' > "$repository_dir/nymarea-stable.db"
printf 'database signature bytes\n' > "$repository_dir/nymarea-stable.db.sig"
printf 'package bytes\n' > "$repository_dir/example-1-1-any.pkg.tar.zst"
printf 'package signature bytes\n' > "$repository_dir/example-1-1-any.pkg.tar.zst.sig"
cp -a "$repository_dir/." "$remote_assets/"

cat > "$fake_bin/sudo" <<'SUDO'
#!/usr/bin/env bash
set -Eeuo pipefail
exec "$@"
SUDO

cat > "$fake_bin/gh" <<'GH'
#!/usr/bin/env bash
set -Eeuo pipefail
command_name="\${1:-}"
shift || true
case "$command_name" in
  api)
    if [[ "$*" == *"/assets"* ]]; then
      find "$PKGPOOL_TEST_REMOTE_ASSETS" -maxdepth 1 -type f -printf '%f\n' | sort
    else
      printf '{"id":123}\n'
    fi
    ;;
  release)
    [[ "\${1:-}" == download ]] || exit 2
    shift
    tag="\${1:-}"
    [[ "$tag" == "$PKGPOOL_RELEASE_TAG" ]] || exit 3
    shift
    destination=""
    while (($#)); do
      case "$1" in
        --repo) shift 2 ;;
        --dir) destination="$2"; shift 2 ;;
        *) echo "unexpected gh release argument: $1" >&2; exit 4 ;;
      esac
    done
    [[ -n "$destination" ]] || exit 5
    mkdir -p "$destination"
    cp -a "$PKGPOOL_TEST_REMOTE_ASSETS/." "$destination/"
    ;;
  *)
    echo "unexpected gh command: $command_name" >&2
    exit 6
    ;;
esac
GH
chmod 755 "$fake_bin/sudo" "$fake_bin/gh"

export PATH="$fake_bin:$PATH"
export RUNNER_TEMP="$tmp"
export PKGPOOL_STATE_DIR="$local_state"
export PKGPOOL_REPOSITORY=nymarea-stable
export PKGPOOL_ARCHITECTURE=x86_64
export PKGPOOL_RELEASE_TAG=nymarea-stable-x86_64
export PKGPOOL_GITHUB_TOKEN=test-token
export PKGPOOL_TEST_REMOTE_ASSETS="$remote_assets"

bash "$ROOT_DIR/scripts/verify-release.sh"

printf 'tampered package bytes\n' > "$remote_assets/example-1-1-any.pkg.tar.zst"
if bash "$ROOT_DIR/scripts/verify-release.sh" >/dev/null 2>&1; then
  die "Release verification accepted an asset whose bytes differ from local State"
fi

printf 'Release verification test passed: matching assets succeed and tampered assets fail.\n'
