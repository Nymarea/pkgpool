#!/usr/bin/env bash
# Verify that every local repository asset reached the expected GitHub Release
# and that GitHub's server-reported asset digests match the candidate State.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
readonly ROOT_DIR

# shellcheck source=scripts/lib/pkgpool-config.sh
source "$ROOT_DIR/scripts/lib/pkgpool-config.sh"

die() { printf 'error: %s\n' "$*" >&2; exit 1; }
: "${PKGPOOL_STATE_DIR:?PKGPOOL_STATE_DIR is required}"
PKGPOOL_REPOSITORY="$(pkgpool_repository)"
PKGPOOL_ARCHITECTURE="$(pkgpool_architecture)"
PKGPOOL_RELEASE_TAG="$(pkgpool_release_tag)"
readonly PKGPOOL_REPOSITORY PKGPOOL_ARCHITECTURE PKGPOOL_RELEASE_TAG
: "${PKGPOOL_GITHUB_TOKEN:?PKGPOOL_GITHUB_TOKEN is required}"

GITHUB_REPOSITORY="$(pkgpool_github_repository)"
readonly GITHUB_REPOSITORY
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

remote_assets="$(gh api --paginate "repos/$GITHUB_REPOSITORY/releases/$release_id/assets" --jq '.[] | [.name, (.digest // "")] | @tsv')"
[[ -n "$remote_assets" ]] || die "GitHub Release has no assets: $PKGPOOL_RELEASE_TAG"

mapfile -t expected_assets < <(sudo find "$repository_dir" -maxdepth 1 \\( -type f -o -type l \\) -printf '%f\\n' | sort -u)
(("${#expected_assets[@]}" > 0)) || die "local repository directory contains no publishable assets"

# Release inventory must match the candidate exactly. Stale assets can keep
# retired package archives visible after the repository database has changed.
declare -A expected_names=()
for asset in "${expected_assets[@]}"; do
  [[ "$asset" =~ ^[A-Za-z0-9._+@~-]+$ ]] || die "local Release asset name contains unsupported characters: $asset"
  expected_names["$asset"]=1
done

declare -A remote_digests=()
while IFS=$'\\t' read -r asset digest; do
  [[ -n "$asset" ]] || continue
  [[ "$asset" =~ ^[A-Za-z0-9._+@~-]+$ ]] || die "remote Release asset name contains unsupported characters"
  [[ -z "${remote_digests[$asset]+present}" ]] || die "GitHub Release contains a duplicate asset name: $asset"
  remote_digests["$asset"]="$digest"
done <<<"$remote_assets"

missing=()
for asset in "${expected_assets[@]}"; do
  if [[ -z "${remote_digests[$asset]+present}" ]]; then
    missing+=("$asset")
  fi
done
if (("${#missing[@]}" > 0)); then
  printf 'error: Release %s is missing expected assets:\\n' "$PKGPOOL_RELEASE_TAG" >&2
  printf '  %s\\n' "${missing[@]}" >&2
  exit 1
fi

unexpected=()
for asset in "${!remote_digests[@]}"; do
  if [[ -z "${expected_names[$asset]+present}" ]]; then
    unexpected+=("$asset")
  fi
done
if (("${#unexpected[@]}" > 0)); then
  printf 'error: Release %s contains assets absent from the candidate State:\\n' "$PKGPOOL_RELEASE_TAG" >&2
  printf '  %s\\n' "${unexpected[@]}" >&2
  die "remove or reconcile stale Release assets before promoting Repository State"
fi

# GitHub's Release Assets API exposes a server-computed SHA-256 digest.
# Compare it with each local file before State promotion without downloading
# large package archives back onto the ephemeral runner.
for asset in "${expected_assets[@]}"; do
  remote_digest="${remote_digests[$asset]}"
  [[ "$remote_digest" =~ ^sha256:[a-f0-9]{64}$ ]] || die "Release asset has no valid SHA-256 digest: $asset"
  local_hash="$(sudo sha256sum -- "$repository_dir/$asset" | awk '{print $1}')"
  [[ "sha256:$local_hash" == "$remote_digest" ]] || die "Release asset content differs from local State: $asset"
done

printf 'Verified %d Release assets in %s by name and SHA-256 content.\n' \
  "${#expected_assets[@]}" "$PKGPOOL_RELEASE_TAG"
