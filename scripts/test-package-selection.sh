#!/usr/bin/env bash
# Regression tests for package selection, retirements, and source watermarking.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
tmp="$(mktemp -d)"
trap 'rm -rf -- "$tmp"' EXIT

repo="$tmp/repo"
mkdir -p "$repo/packages/alpha" "$repo/packages/beta" "$repo/config/ahriman"
git -C "$repo" init -q
git -C "$repo" config user.name "pkgpool test"
git -C "$repo" config user.email "pkgpool-test@example.invalid"
printf 'pkgname=alpha\n' > "$repo/packages/alpha/PKGBUILD"
printf 'pkgname=beta\n' > "$repo/packages/beta/PKGBUILD"
printf '[build]\ninclude_debug_packages = no\n' > "$repo/config/ahriman/pkgpool-build.ini.example"
git -C "$repo" add packages config
git -C "$repo" commit -qm "initial packages"
base="$(git -C "$repo" rev-parse HEAD)"

printf 'pkgname=alpha\n# changed\n' > "$repo/packages/alpha/PKGBUILD"
printf 'pkgname=beta\n# changed\n' > "$repo/packages/beta/PKGBUILD"
git -C "$repo" add packages
git -C "$repo" commit -qm "change both packages"
head="$(git -C "$repo" rev-parse HEAD)"
printf '{"source_commit":"%s"}\n' "$base" > "$tmp/state.json"

run_selection() {
  local event="$1" requested="$2" output="$3"
  (
    cd "$repo"
    EVENT_NAME="$event" REQUESTED_BASES="$requested" \
      PKGPOOL_STATE_MANIFEST="$tmp/state.json" GITHUB_SHA="$head" \
      GITHUB_RUN_ID=123 GITHUB_RUN_ATTEMPT=1 GITHUB_OUTPUT="$output" \
      bash "$ROOT_DIR/scripts/select-package-bases.sh"
  )
}

run_selection workflow_dispatch alpha "$tmp/partial"
grep -Fx "package_bases=alpha" "$tmp/partial"
grep -Fx "removed_package_bases=" "$tmp/partial"
grep -Fx "source_commit=$base" "$tmp/partial"

run_selection workflow_dispatch all "$tmp/all"
grep -Fx "package_bases=all" "$tmp/all"
grep -Fx "removed_package_bases=" "$tmp/all"
grep -Fx "source_commit=$head" "$tmp/all"

run_selection push "" "$tmp/push"
grep -Fx "package_bases=alpha beta" "$tmp/push"
grep -Fx "removed_package_bases=" "$tmp/push"
grep -Fx "source_commit=$head" "$tmp/push"

# A build-profile change can affect every package output even when no PKGBUILD
# changed. Automatic selection must therefore rebuild the complete inventory.
printf '[build]\ninclude_debug_packages = yes\n' > "$repo/config/ahriman/pkgpool-build.ini.example"
git -C "$repo" add config/ahriman/pkgpool-build.ini.example
git -C "$repo" commit -qm "change Ahriman build profile"
profile_head="$(git -C "$repo" rev-parse HEAD)"
printf '{"source_commit":"%s"}\n' "$head" > "$tmp/state-profile.json"
(
  cd "$repo"
  EVENT_NAME=push PKGPOOL_STATE_MANIFEST="$tmp/state-profile.json" \
    GITHUB_SHA="$profile_head" GITHUB_RUN_ID=128 GITHUB_RUN_ATTEMPT=1 \
    GITHUB_OUTPUT="$tmp/profile-change" bash "$ROOT_DIR/scripts/select-package-bases.sh"
)
grep -Fx "package_bases=all" "$tmp/profile-change"
grep -Fx "removed_package_bases=" "$tmp/profile-change"
grep -Fx "source_commit=$profile_head" "$tmp/profile-change"
head="$profile_head"

# An initialized State contains no package inventory. Even though its
# watermark is already the current HEAD, the first build must enqueue all
# current PKGBUILDs rather than report an empty diff.
printf '{"source_commit":"%s","stage":"initialized"}\n' "$head" > "$tmp/state-initialized.json"
(
  cd "$repo"
  EVENT_NAME=push PKGPOOL_STATE_MANIFEST="$tmp/state-initialized.json" \
    GITHUB_SHA="$head" GITHUB_RUN_ID=126 GITHUB_RUN_ATTEMPT=1 \
    GITHUB_OUTPUT="$tmp/initialized" bash "$ROOT_DIR/scripts/select-package-bases.sh"
)
grep -Fx "package_bases=all" "$tmp/initialized"
grep -Fx "removed_package_bases=" "$tmp/initialized"
grep -Fx "source_commit=$head" "$tmp/initialized"

# Initialization must also override a manual partial request: bootstrap is
# incomplete until every source package has been imported into Ahriman.
(
  cd "$repo"
  EVENT_NAME=workflow_dispatch REQUESTED_BASES=alpha PKGPOOL_STATE_MANIFEST="$tmp/state-initialized.json" \
    GITHUB_SHA="$head" GITHUB_RUN_ID=127 GITHUB_RUN_ATTEMPT=1 \
    GITHUB_OUTPUT="$tmp/initialized-manual" bash "$ROOT_DIR/scripts/select-package-bases.sh"
)
grep -Fx "package_bases=all" "$tmp/initialized-manual"
grep -Fx "source_commit=$head" "$tmp/initialized-manual"

# Deleting a PKGBUILD is an explicit retirement. Deleting only a source file
# must not retire the package while its PKGBUILD remains.
git -C "$repo" rm -q packages/beta/PKGBUILD
git -C "$repo" commit -qm "retire beta"
retired_head="$(git -C "$repo" rev-parse HEAD)"
printf '{"source_commit":"%s"}\n' "$head" > "$tmp/state-retire.json"
(
  cd "$repo"
  EVENT_NAME=push PKGPOOL_STATE_MANIFEST="$tmp/state-retire.json" \
    GITHUB_SHA="$retired_head" GITHUB_RUN_ID=124 GITHUB_RUN_ATTEMPT=1 \
    GITHUB_OUTPUT="$tmp/retire" bash "$ROOT_DIR/scripts/select-package-bases.sh"
)
grep -Fx "package_bases=" "$tmp/retire"
grep -Fx "removed_package_bases=beta" "$tmp/retire"
grep -Fx "source_commit=$retired_head" "$tmp/retire"

# A full manual rebuild also applies pending retirements before advancing watermark.
(
  cd "$repo"
  EVENT_NAME=workflow_dispatch REQUESTED_BASES=all PKGPOOL_STATE_MANIFEST="$tmp/state-retire.json" \
    GITHUB_SHA="$retired_head" GITHUB_RUN_ID=125 GITHUB_RUN_ATTEMPT=1 \
    GITHUB_OUTPUT="$tmp/manual-all-retire" bash "$ROOT_DIR/scripts/select-package-bases.sh"
)
grep -Fx "package_bases=all" "$tmp/manual-all-retire"
grep -Fx "removed_package_bases=beta" "$tmp/manual-all-retire"
grep -Fx "source_commit=$retired_head" "$tmp/manual-all-retire"

printf 'Package selection, retirement, and source watermark tests passed.\n'
