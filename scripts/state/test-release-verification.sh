#!/usr/bin/env bash
# Test Release asset name and SHA-256 verification without contacting GitHub.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/../.." && pwd -P)"
readonly ROOT_DIR
REPOSITORY="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" repository.name)"
ARCHITECTURE="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" repository.architecture)"
AHRIMAN_UID="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" ahriman.uid)"
AHRIMAN_GID="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" ahriman.gid)"
readonly REPOSITORY ARCHITECTURE AHRIMAN_UID AHRIMAN_GID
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
mkdir -p "$local_state/repository/$REPOSITORY/$ARCHITECTURE" "$remote_assets" "$fake_bin"
repository_dir="$local_state/repository/$REPOSITORY/$ARCHITECTURE"

printf 'database bytes\n' > "$repository_dir/$REPOSITORY.db"
printf 'database signature bytes\n' > "$repository_dir/$REPOSITORY.db.sig"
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
command_name="${1:-}"
shift || true
case "$command_name" in
  api)
    if [[ "$*" == *"/assets"* ]]; then
      while IFS= read -r -d '' asset; do
        digest="$(sha256sum -- "$asset" | awk '{print $1}')"
        printf '%s\tsha256:%s\n' "$(basename -- "$asset")" "$digest"
      done < <(find "$PKGPOOL_TEST_REMOTE_ASSETS" -maxdepth 1 -type f -print0 | sort -z)
    else
      printf '{"id":123}\n'
    fi
    ;;
  *)
    echo "unexpected gh command: $command_name" >&2
    exit 2
    ;;
esac
GH
chmod 755 "$fake_bin/sudo" "$fake_bin/gh"

export PATH="$fake_bin:$PATH"
export PKGPOOL_STATE_DIR="$local_state"
export PKGPOOL_REPOSITORY="$REPOSITORY"
export PKGPOOL_ARCHITECTURE="$ARCHITECTURE"
export PKGPOOL_RELEASE_TAG="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" repository.release_tag)"
export PKGPOOL_GITHUB_TOKEN=test-token
export PKGPOOL_TEST_REMOTE_ASSETS="$remote_assets"

bash "$ROOT_DIR/scripts/verify-release.sh"

# A stale package left in the mutable GitHub Release must block promotion.
printf 'retired package bytes\n' > "$remote_assets/retired-0.1-1-any.pkg.tar.zst"
if output="$(bash "$ROOT_DIR/scripts/verify-release.sh" 2>&1)"; then
  die "Release verification accepted an asset absent from candidate State"
fi
grep -Fq 'assets absent from the candidate State' <<<"$output" ||
  die "stale Release asset was rejected for an unexpected reason: $output"
rm "$remote_assets/retired-0.1-1-any.pkg.tar.zst"

printf 'tampered package bytes\n' > "$remote_assets/example-1-1-any.pkg.tar.zst"
if bash "$ROOT_DIR/scripts/verify-release.sh" >/dev/null 2>&1; then
  die "Release verification accepted an asset whose digest differs from local State"
fi

printf 'Release verification test passed: exact inventory succeeds; stale and tampered assets fail.\n'
