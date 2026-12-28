#!/usr/bin/env bash
# Regression tests for partial manual package builds and source watermarking.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
tmp="$(mktemp -d)"
trap 'rm -rf -- "$tmp"' EXIT

repo="$tmp/repo"
mkdir -p "$repo/packages/alpha" "$repo/packages/beta"
git -C "$repo" init -q
git -C "$repo" config user.name "pkgpool test"
git -C "$repo" config user.email "pkgpool-test@example.invalid"
printf 'pkgname=alpha\n' > "$repo/packages/alpha/PKGBUILD"
printf 'pkgname=beta\n' > "$repo/packages/beta/PKGBUILD"
git -C "$repo" add packages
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
grep -Fx "source_commit=$base" "$tmp/partial"

run_selection workflow_dispatch all "$tmp/all"
grep -Fx "package_bases=all" "$tmp/all"
grep -Fx "source_commit=$head" "$tmp/all"

run_selection workflow_dispatch "beta alpha beta" "$tmp/deduplicated"
grep -Fx "package_bases=alpha beta" "$tmp/deduplicated"
grep -Fx "source_commit=$base" "$tmp/deduplicated"

if (
  cd "$repo"
  EVENT_NAME=workflow_dispatch REQUESTED_BASES=grep -Fx "package_bases=alpha beta" "$tmp/push"
grep -Fx "source_commit=$head" "$tmp/push"

printf 'Package selection and source watermark tests passed.\n'
alpha\nsource_commit=forged' \
    PKGPOOL_STATE_MANIFEST="$tmp/state.json" GITHUB_SHA="$head" \
    GITHUB_RUN_ID=123 GITHUB_RUN_ATTEMPT=1 GITHUB_OUTPUT="$tmp/invalid" \
    bash "$ROOT_DIR/scripts/select-package-bases.sh"
); then
  echo "unsafe manual package input was accepted" >&2
  exit 1
fi

run_selection push "" "$tmp/push"
grep -Fx "package_bases=alpha beta" "$tmp/push"
grep -Fx "source_commit=$head" "$tmp/push"

printf 'Package selection and source watermark tests passed.\n'
