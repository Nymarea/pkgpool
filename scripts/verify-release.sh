#!/usr/bin/env bash
# Verify that every file in Ahriman's repository directory exists in the Release.
set -Eeuo pipefail

readonly STATE_DIR="${PKGPOOL_STATE_DIR:?PKGPOOL_STATE_DIR is required}"
readonly REPOSITORY="${PKGPOOL_REPOSITORY:-nymarea-stable}"
readonly ARCHITECTURE="${PKGPOOL_ARCHITECTURE:-x86_64}"
readonly REPO_FULL_NAME="${PKGPOOL_GITHUB_REPOSITORY:-Nymarea/pkgpool}"
readonly RELEASE_TAG="${PKGPOOL_RELEASE_TAG:-$REPOSITORY-$ARCHITECTURE}"
readonly REPOSITORY_DIR="$STATE_DIR/repository/$REPOSITORY/$ARCHITECTURE"

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

: "${GH_TOKEN:?GH_TOKEN is required}"
command -v gh >/dev/null 2>&1 || die "GitHub CLI is required"
[[ -d "$REPOSITORY_DIR" ]] || die "Repository directory is missing: $REPOSITORY_DIR"

actual_assets="$(mktemp)"
trap 'rm -f "$actual_assets"' EXIT
gh release view "$RELEASE_TAG" --repo "$REPO_FULL_NAME" --json assets --jq '.assets[].name' > "$actual_assets"

mapfile -t expected_assets < <(
    find "$REPOSITORY_DIR" -mindepth 1 -maxdepth 1 \( -type f -o -type l \) -printf '%f\n' | sort -u
)
(( ${#expected_assets[@]} > 0 )) || die "No repository assets were found"

for asset in "${expected_assets[@]}"; do
    grep -Fxq -- "$asset" "$actual_assets" ||
        die "Release $RELEASE_TAG is missing expected asset: $asset"
done

[[ -f "$REPOSITORY_DIR/$REPOSITORY.db" || -L "$REPOSITORY_DIR/$REPOSITORY.db" ]] ||
    die "Repository database is missing"
[[ -f "$REPOSITORY_DIR/$REPOSITORY.db.sig" || -L "$REPOSITORY_DIR/$REPOSITORY.db.sig" ]] ||
    die "Signed repository database is missing"

printf 'Verified %d Release assets in %s\n' "${#expected_assets[@]}" "$RELEASE_TAG"
