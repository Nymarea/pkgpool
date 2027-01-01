#!/usr/bin/env bash
# A malformed optional Cache must not destroy legacy Cache or authoritative State.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/../.." && pwd -P)"
readonly ROOT_DIR
REPOSITORY="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" repository.name)"
ARCHITECTURE="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" repository.architecture)"
readonly REPOSITORY ARCHITECTURE
export PKGPOOL_REPOSITORY="$REPOSITORY"
export PKGPOOL_ARCHITECTURE="$ARCHITECTURE"
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

for command_name in bash python3 jq sha256sum find; do
  command -v "$command_name" >/dev/null 2>&1 || die "$command_name is required"
done

tmp="$(mktemp -d /tmp/pkgpool-cache-fallback.XXXXXX)"
cleanup() { rm -rf -- "$tmp"; }
trap cleanup EXIT

fake_bin="$tmp/bin"
export_tar="$tmp/unsafe-cache-export.tar"
cache_manifest_source="$tmp/cache-manifest.json"
mkdir -p "$fake_bin"

python3 - "$export_tar" <<'PY'
import os
import sys
import tarfile

repository = os.environ["PKGPOOL_REPOSITORY"]
with tarfile.open(sys.argv[1], "w") as archive:
    for name in (
        "var/lib/ahriman/chroot",
        "var/lib/ahriman/cache",
        "var/lib/ahriman/pacman",
        f"var/lib/ahriman/chroot/{repository}",
        f"var/lib/ahriman/chroot/{repository}/root",
        f"var/lib/ahriman/chroot/{repository}/root/etc",
    ):
        member = tarfile.TarInfo(name)
        member.type = tarfile.DIRTYPE
        archive.addfile(member)
    link = tarfile.TarInfo(f"var/lib/ahriman/chroot/{repository}/root/etc/escape")
    link.type = tarfile.SYMTYPE
    link.linkname = "../../../../../../outside"
    archive.addfile(link)
PY

jq -n \
  --arg repository "$PKGPOOL_REPOSITORY" \
  --arg architecture "$PKGPOOL_ARCHITECTURE" \
  --arg version "$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" ahriman.version)" \
  --arg digest "$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" ahriman.image_digest)" \
  '{
    schema_version: 1,
    kind: "build-cache",
    ahriman_version: $version,
    ahriman_image_digest: $digest,
    repositories: [{name: $repository, architecture: $architecture}]
  }' > "$cache_manifest_source"

cat > "$fake_bin/sudo" <<'SUDO'
#!/usr/bin/env bash
set -Eeuo pipefail
exec "$@"
SUDO

cat > "$fake_bin/docker" <<'DOCKER'
#!/usr/bin/env bash
set -Eeuo pipefail
case "${1:-}" in
  pull)
    printf 'synthetic Build Cache pulled\n'
    ;;
  create)
    printf 'cache-test-container\n'
    ;;
  cp)
    shift
    [[ "${1:-}" == -a ]] || exit 91
    shift
    [[ "$1" == cache-test-container:/metadata/manifest.json ]] || exit 92
    cp "$PKGPOOL_TEST_CACHE_MANIFEST_SOURCE" "$2"
    ;;
  export)
    cat "$PKGPOOL_TEST_EXPORT_TAR"
    ;;
  rm|image)
    ;;
  *)
    printf 'unexpected Docker command: %s\n' "$*" >&2
    exit 90
    ;;
esac
DOCKER
chmod 755 "$fake_bin/sudo" "$fake_bin/docker"

export PATH="$fake_bin:$PATH"
export PKGPOOL_CONFIG_FILE="$ROOT_DIR/config/pkgpool.toml"
export PKGPOOL_TEST_CACHE_MANIFEST_SOURCE="$cache_manifest_source"
export PKGPOOL_TEST_EXPORT_TAR="$export_tar"
export PKGPOOL_CACHE_IMAGE=ghcr.io/example/pkgpool-cache
export PKGPOOL_CACHE_TAG=main
PKGPOOL_AHRIMAN_VERSION="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" ahriman.version)"
PKGPOOL_AHRIMAN_IMAGE_DIGEST="$(python3 "$ROOT_DIR/scripts/pkgpool-config.py" ahriman.image_digest)"
export PKGPOOL_AHRIMAN_VERSION PKGPOOL_AHRIMAN_IMAGE_DIGEST
export RUNNER_TEMP="$tmp"

for schema in 1 2; do
  state_dir="$tmp/state-$schema"
  state_manifest="$tmp/state-$schema-manifest.json"
  cache_manifest="$tmp/cache-$schema-manifest.json"
  mkdir -p "$state_dir/chroot" "$state_dir/cache" "$state_dir/pacman"
  printf 'authoritative database schema %s\n' "$schema" > "$state_dir/ahriman.db"
  for cache_name in chroot cache pacman; do
    printf 'legacy cache %s\n' "$cache_name" > "$state_dir/$cache_name/legacy.marker"
  done
  printf '{"schema_version":%s}\n' "$schema" > "$state_manifest"
  before="$(sha256sum "$state_dir/ahriman.db" | awk '{print $1}')"

  export PKGPOOL_STATE_DIR="$state_dir"
  export PKGPOOL_STATE_MANIFEST="$state_manifest"
  export PKGPOOL_CACHE_MANIFEST="$cache_manifest"

  output="$(bash "$ROOT_DIR/scripts/state/pull-cache.sh" 2>&1)" ||
    die "optional Cache failure became fatal for State schema $schema: $output"
  grep -Fq 'unsafe paths or file types' <<<"$output" ||
    die "malformed Cache export was not rejected for schema $schema: $output"

  after="$(sha256sum "$state_dir/ahriman.db" | awk '{print $1}')"
  [[ "$before" == "$after" ]] || die "authoritative Ahriman database changed for schema $schema"

  for cache_name in chroot cache pacman; do
    [[ -d "$state_dir/$cache_name" ]] || die "Cache root $cache_name is missing after fallback"
    if [[ "$schema" == 1 ]]; then
      [[ -s "$state_dir/$cache_name/legacy.marker" ]] ||
        die "schema-1 legacy Cache was lost for $cache_name"
    else
      [[ ! -e "$state_dir/$cache_name/legacy.marker" ]] ||
        die "schema-2 invalid Cache was not discarded for $cache_name"
    fi
  done
done

leftover="$(find "$tmp" -maxdepth 1 \( -name '.pkgpool-cache-restore.*' -o -name '.pkgpool-cache-backup.*' -o -name 'pkgpool-cache-members.*' \) -print -quit)"
[[ -z "$leftover" ]] || die "Cache fallback left temporary data behind: $leftover"

printf 'Build Cache fallback test passed: schema-1 legacy Cache is preserved, schema-2 Cache is reset, and authoritative State remains unchanged.\n'
