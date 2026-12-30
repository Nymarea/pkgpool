#!/usr/bin/env bash
# Remove only stale pacman repository assets after the new candidate is uploaded.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
readonly ROOT_DIR
# shellcheck source=scripts/lib/pkgpool-config.sh
source "$ROOT_DIR/scripts/lib/pkgpool-config.sh"

die() { printf 'error: %s\n' "$*" >&2; exit 1; }
: "${PKGPOOL_STATE_DIR:?PKGPOOL_STATE_DIR is required}"
: "${PKGPOOL_GITHUB_TOKEN:?PKGPOOL_GITHUB_TOKEN is required}"

PKGPOOL_REPOSITORY="$(pkgpool_repository)"
PKGPOOL_ARCHITECTURE="$(pkgpool_architecture)"
PKGPOOL_RELEASE_TAG="$(pkgpool_release_tag)"
GITHUB_REPOSITORY="$(pkgpool_github_repository)"
readonly PKGPOOL_REPOSITORY PKGPOOL_ARCHITECTURE PKGPOOL_RELEASE_TAG GITHUB_REPOSITORY

repository_dir="$PKGPOOL_STATE_DIR/repository/$PKGPOOL_REPOSITORY/$PKGPOOL_ARCHITECTURE"
[[ -d "$repository_dir" ]] || die "candidate repository directory is missing: $repository_dir"
command -v gh >/dev/null 2>&1 || die "GitHub CLI (gh) is required"
command -v jq >/dev/null 2>&1 || die "jq is required"
command -v sudo >/dev/null 2>&1 || die "sudo is required"

is_pacman_asset() {
  local name="$1"
  name="${name%.sig}"
  [[ "$name" == *.pkg.tar.* || "$name" == *.db || "$name" == *.files ||
     "$name" == *.db.tar.* || "$name" == *.files.tar.* ]]
}

mapfile -t expected_assets < <(
  sudo find "$repository_dir" -maxdepth 1 \( -type f -o -type l \) -printf '%f\n' | sort -u
)
(("${#expected_assets[@]}" > 0)) || die "candidate repository contains no assets"

declare -A expected_names=()
for name in "${expected_assets[@]}"; do
  [[ "$name" =~ ^[A-Za-z0-9._+@~-]+$ ]] || die "candidate asset name contains unsupported characters: $name"
  expected_names["$name"]=1
done

export GH_TOKEN="$PKGPOOL_GITHUB_TOKEN"
release_json="$(gh api "repos/$GITHUB_REPOSITORY/releases/tags/$PKGPOOL_RELEASE_TAG")"
release_id="$(jq -er '.id | select(type == "number")' <<<"$release_json")"
release_tag="$(jq -er '.tag_name | select(type == "string")' <<<"$release_json")"
[[ "$release_id" =~ ^[0-9]+$ ]] || die "GitHub Release ID is invalid"
[[ "$release_tag" == "$PKGPOOL_RELEASE_TAG" ]] || die "GitHub returned a different Release tag"

remote_assets="$(gh api --paginate "repos/$GITHUB_REPOSITORY/releases/$release_id/assets" --jq '.[] | [.id, .name] | @tsv')"
[[ -n "$remote_assets" ]] || die "GitHub Release has no assets: $PKGPOOL_RELEASE_TAG"

declare -A seen_ids=()
declare -A seen_names=()
stale_ids=()
stale_names=()

while IFS=$'\t' read -r asset_id name; do
  [[ -n "$asset_id" && -n "$name" ]] || die "GitHub returned a malformed Release asset record"
  [[ "$asset_id" =~ ^[0-9]+$ ]] || die "GitHub returned an invalid Release asset ID"
  [[ "$name" =~ ^[A-Za-z0-9._+@~-]+$ ]] || die "remote Release asset name contains unsupported characters"
  [[ -z "${seen_ids[$asset_id]+present}" ]] || die "GitHub returned a duplicate Release asset ID: $asset_id"
  [[ -z "${seen_names[$name]+present}" ]] || die "GitHub Release contains a duplicate asset name: $name"
  seen_ids["$asset_id"]=1
  seen_names["$name"]=1

  if [[ -z "${expected_names[$name]+present}" ]]; then
    is_pacman_asset "$name" || die "refusing to delete unrecognized Release asset: $name"
    stale_ids+=("$asset_id")
    stale_names+=("$name")
  fi
done <<<"$remote_assets"

# Re-read the complete remote inventory on every invocation. Deletion is
# intentionally idempotent across workflow retries: if an API request fails
# after earlier deletions succeeded, the next run sees only the remaining
# stale assets and continues without needing a mutable recovery journal.
for index in "${!stale_ids[@]}"; do
  asset_id="${stale_ids[$index]}"
  name="${stale_names[$index]}"
  printf 'Removing stale pacman Release asset: %s (asset ID %s)\n' "$name" "$asset_id"
  gh api --method DELETE "repos/$GITHUB_REPOSITORY/releases/assets/$asset_id" >/dev/null
done

printf 'Release reconciliation complete: removed %d stale pacman assets; retained %d candidate assets.\n' \
  "${#stale_ids[@]}" "${#expected_assets[@]}"
