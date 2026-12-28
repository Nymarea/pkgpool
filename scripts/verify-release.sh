#!/usr/bin/env bash
# Verify that every local repository asset reached the expected GitHub Release
# and that the downloaded bytes match the files in the candidate State.
set -Eeuo pipefail

die() { printf 'error: %s\n' "$*" >&2; exit 1; }
: "${PKGPOOL_STATE_DIR:?PKGPOOL_STATE_DIR is required}"
: "${PKGPOOL_REPOSITORY:?PKGPOOL_REPOSITORY is required}"
: "${PKGPOOL_ARCHITECTURE:?PKGPOOL_ARCHITECTURE is required}"
: "${PKGPOOL_RELEASE_TAG:?PKGPOOL_RELEASE_TAG is required}"
: "${PKGPOOL_GITHUB_TOKEN:?PKGPOOL_GITHUB_TOKEN is required}"

readonly GITHUB_REPOSITORY="${PKGPOOL_GITHUB_REPOSITORY:-${GITHUB_REPOSITORY:-Nymarea/pkgpool}}"
command -v gh >/dev/null 2>&1 || die "GitHub CLI (gh) is required"
command -v jq >/dev/null 2>&1 || die "jq is required"
command -v sudo >/dev/null 2>&1 || die "sudo is required"
command -v sha256sum >/dev/null 2>&1 || die "sha256sum is required"

repository_dir="$PKGPOOL_STATE_DIR/repository/$PKGPOOL_REPOSITORY/$PKGPOOL_ARCHITECTURE"
database="$repository_dir/$PKGPOOL_REPOSITORY.db"
[[ -s "$database" ]] || die "local repository database is missing: $database"
[[ -s "$database.sig" ]] || die "local repository database signature is missing: $database.sig"

# Refuse to publish/promote an unsigned package archive.
while IFS= read -r -d '' asset; do
  name="$(basename -- "$asset")"
  case "$name" in
    *.pkg.tar.*)
      [[ "$name" == *.sig ]] && continue
      sudo test -s "$asset.sig" || die "package signature is missing: $asset.sig"
      ;;
  esac
done < <(sudo find "$repository_dir" -maxdepth 1 \( -type f -o -type l \) -print0)

export GH_TOKEN="$PKGPOOL_GITHUB_TOKEN"
release_json="$(gh api "repos/$GITHUB_REPOSITORY/releases/tags/$PKGPOOL_RELEASE_TAG")"
release_id="$(jq -r '.id // empty' <<<"$release_json")"
[[ "$release_id" =~ ^[0-9]+$ ]] || die "GitHub Release was not found: $PKGPOOL_RELEASE_TAG"

remote_assets="$(gh api --paginate "repos/$GITHUB_REPOSITORY/releases/$release_id/assets" --jq '.[].name')"
[[ -n "$remote_assets" ]] || die "GitHub Release has no assets: $PKGPOOL_RELEASE_TAG"

mapfile -t expected_assets < <(sudo find "$repository_dir" -maxdepth 1 \( -type f -o -type l \) -printf '%f\n' | sort -u)
(("${#expected_assets[@]}" > 0)) || die "local repository directory contains no publishable assets"

missing=()
for asset in "${expected_assets[@]}"; do
  if ! grep -Fxq -- "$asset" <<<"$remote_assets"; then
    missing+=("$asset")
  fi
done
if (("${#missing[@]}" > 0)); then
  printf 'error: Release %s is missing expected assets:\n' "$PKGPOOL_RELEASE_TAG" >&2
  printf '  %s\n' "${missing[@]}" >&2
  exit 1
fi

# Name-only verification is insufficient: an old or partially replaced asset
# could have the right filename but the wrong bytes. Download the Release and
# compare SHA-256 for every expected local asset before State promotion.
download_dir="$(mktemp -d "${RUNNER_TEMP:-/tmp}/pkgpool-release-check.XXXXXX")"
cleanup() { rm -rf -- "$download_dir"; }
trap cleanup EXIT

gh release download "$PKGPOOL_RELEASE_TAG" \
  --repo "$GITHUB_REPOSITORY" \
  --dir "$download_dir"

for asset in "${expected_assets[@]}"; do
  local_file="$repository_dir/$asset"
  remote_file="$download_dir/$asset"
  [[ -f "$remote_file" ]] || die "Release download is missing asset: $asset"
  local_hash="$(sudo sha256sum -- "$local_file" | awk '{print $1}')"
  remote_hash="$(sha256sum -- "$remote_file" | awk '{print $1}')"
  [[ "$local_hash" == "$remote_hash" ]] || die "Release asset content differs from local State: $asset"
done

printf 'Verified %d Release assets in %s by name and SHA-256 content.\n' \
  "${#expected_assets[@]}" "$PKGPOOL_RELEASE_TAG"
