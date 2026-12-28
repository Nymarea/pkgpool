#!/usr/bin/env bash
# Verify that every local repository asset has reached the expected GitHub Release.
set -Eeuo pipefail

die() { printf 'error: %s\\n' "$*" >&2; exit 1; }
: "${PKGPOOL_STATE_DIR:?PKGPOOL_STATE_DIR is required}"
: "${PKGPOOL_REPOSITORY:?PKGPOOL_REPOSITORY is required}"
: "${PKGPOOL_ARCHITECTURE:?PKGPOOL_ARCHITECTURE is required}"
: "${PKGPOOL_RELEASE_TAG:?PKGPOOL_RELEASE_TAG is required}"
: "${PKGPOOL_GITHUB_TOKEN:?PKGPOOL_GITHUB_TOKEN is required}"
: "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY must be owner/repository}"

[[ "$GITHUB_REPOSITORY" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] ||
  die "GITHUB_REPOSITORY must be in owner/repository form"

command -v gh >/dev/null 2>&1 || die "GitHub CLI (gh) is required"
command -v jq >/dev/null 2>&1 || die "jq is required"
command -v sudo >/dev/null 2>&1 || die "sudo is required"

repository_dir="$PKGPOOL_STATE_DIR/repository/$PKGPOOL_REPOSITORY/$PKGPOOL_ARCHITECTURE"
database="$repository_dir/$PKGPOOL_REPOSITORY.db"
signature="$database.sig"
[[ -s "$database" ]] || die "local repository database is missing: $database"
[[ -s "$signature" ]] || die "local repository database signature is missing: $signature"

# Require detached signatures for every package archive before State promotion.
while IFS= read -r -d '' asset; do
  name="$(basename -- "$asset")"
  case "$name" in
    *.pkg.tar.*)
      [[ "$name" == *.sig ]] && continue
      sudo test -s "$asset.sig" || die "package signature is missing: $asset.sig"
      ;;
  esac
done < <(sudo find "$repository_dir" -maxdepth 1 \\( -type f -o -type l \\) -print0)

export GH_TOKEN="$PKGPOOL_GITHUB_TOKEN"
release_json="$(gh api "repos/$GITHUB_REPOSITORY/releases/tags/$PKGPOOL_RELEASE_TAG")"
release_id="$(jq -r '.id // empty' <<<"$release_json")"
[[ "$release_id" =~ ^[0-9]+$ ]] || die "GitHub Release was not found: $PKGPOOL_RELEASE_TAG"

remote_assets="$(gh api --paginate "repos/$GITHUB_REPOSITORY/releases/$release_id/assets" --jq '.[].name')"
[[ -n "$remote_assets" ]] || die "GitHub Release has no assets: $PKGPOOL_RELEASE_TAG"

mapfile -t expected_assets < <(sudo find "$repository_dir" -maxdepth 1 \\( -type f -o -type l \\) -printf '%f\\n' | sort -u)
(("${#expected_assets[@]}" > 0)) || die "local repository directory contains no publishable assets"

missing=()
for asset in "${expected_assets[@]}"; do
  if ! grep -Fxq -- "$asset" <<<"$remote_assets"; then
    missing+=("$asset")
  fi
done

if (("${#missing[@]}" > 0)); then
  printf 'error: Release %s is missing expected assets:\\n' "$PKGPOOL_RELEASE_TAG" >&2
  printf '  %s\\n' "${missing[@]}" >&2
  exit 1
fi

printf 'Verified %d Release assets in %s, including the signed repository database.\\n' \\
  "${#expected_assets[@]}" "$PKGPOOL_RELEASE_TAG"
