#!/usr/bin/env bash
# Verify package retirement and build commands without running Docker or Ahriman.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
tmp="$(mktemp -d)"
trap 'rm -rf -- "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/state"
printf 'database\n' > "$tmp/state/ahriman.db"
printf '[build]\n' > "$tmp/ahriman.ini"
chown -R 643:643 "$tmp/state"

cat > "$tmp/bin/docker" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
printf '%s\n' "$*" >> "$PKGPOOL_DOCKER_LOG"
MOCK
chmod +x "$tmp/bin/docker"

export PATH="$tmp/bin:$PATH"
export PKGPOOL_DOCKER_LOG="$tmp/docker.log"
export PKGPOOL_STATE_DIR="$tmp/state"
export PKGPOOL_CONFIG_FILE="$tmp/ahriman.ini"
export PKGPOOL_AHRIMAN_IMAGE="example.invalid/ahriman:test"
export PKGPOOL_REPOSITORY="nymarea-stable"
export PKGPOOL_ARCHITECTURE="x86_64"

# Remove and build in one State candidate; removal must precede package-add.
PKGPOOL_REMOVED_PACKAGE_BASES=retired \
  bash "$ROOT_DIR/scripts/build-repository.sh" bootc
grep -Fq 'package-remove retired' "$PKGPOOL_DOCKER_LOG"
grep -Fq 'package-add --source local --no-changes --no-increment --refresh --now /workspace/packages/bootc' "$PKGPOOL_DOCKER_LOG"
! grep -Fq -- '--privileged' "$PKGPOOL_DOCKER_LOG"
! grep -F 'service-config-validate' "$PKGPOOL_DOCKER_LOG" | grep -Eq -- '--cap-add=SYS_ADMIN|/sys/fs/cgroup'
grep -F 'package-remove retired' "$PKGPOOL_DOCKER_LOG" | grep -Eq -- '--cap-add=SYS_ADMIN|/sys/fs/cgroup' && {
  printf 'error: package-remove must not receive devtools capabilities\\n' >&2; exit 1;
} || true
grep -F 'package-add --source local' "$PKGPOOL_DOCKER_LOG" | grep -Fq -- '--cap-add=SYS_ADMIN'
grep -F 'package-add --source local' "$PKGPOOL_DOCKER_LOG" | grep -Fq '/sys/fs/cgroup'
remove_line="$(grep -nF 'package-remove retired' "$PKGPOOL_DOCKER_LOG" | cut -d: -f1)"
add_line="$(grep -nF 'package-add --source local' "$PKGPOOL_DOCKER_LOG" | cut -d: -f1)"
(( remove_line < add_line ))

# A retirement-only candidate must not invoke package-add.
: > "$PKGPOOL_DOCKER_LOG"
PKGPOOL_REMOVED_PACKAGE_BASES=retired \
  bash "$ROOT_DIR/scripts/build-repository.sh"
grep -Fq 'package-remove retired' "$PKGPOOL_DOCKER_LOG"
if grep -Fq 'package-add' "$PKGPOOL_DOCKER_LOG"; then
  printf 'error: retirement-only candidate unexpectedly invoked package-add\n' >&2
  exit 1
fi

# A full rebuild and pending retirements are independent operations in
# one candidate. Ahriman must retire first, then receive every current source.
: > "$PKGPOOL_DOCKER_LOG"
PKGPOOL_REMOVED_PACKAGE_BASES=retired \
  bash "$ROOT_DIR/scripts/build-repository.sh" all
grep -Fq 'package-remove retired' "$PKGPOOL_DOCKER_LOG"
grep -Fq 'package-add --source local --no-changes --no-increment --refresh --now' "$PKGPOOL_DOCKER_LOG"
remove_line="$(grep -nF 'package-remove retired' "$PKGPOOL_DOCKER_LOG" | cut -d: -f1)"
add_line="$(grep -nF 'package-add --source local' "$PKGPOOL_DOCKER_LOG" | cut -d: -f1)"
(( remove_line < add_line ))

printf 'Package retirement/build command tests passed.\n'
