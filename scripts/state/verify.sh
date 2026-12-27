#!/usr/bin/env bash
# Validate state metadata before allowing Ahriman to consume the state.
set -Eeuo pipefail

die() { printf 'error: %s\n' "$*" >&2; exit 1; }
: "${PKGPOOL_STATE_MANIFEST:?PKGPOOL_STATE_MANIFEST is required}"
: "${PKGPOOL_AHRIMAN_VERSION:?PKGPOOL_AHRIMAN_VERSION is required}"
: "${PKGPOOL_REPOSITORY:?PKGPOOL_REPOSITORY is required}"
: "${PKGPOOL_ARCHITECTURE:?PKGPOOL_ARCHITECTURE is required}"
[[ -s "$PKGPOOL_STATE_MANIFEST" ]] || die "state manifest is missing"
command -v jq >/dev/null 2>&1 || die "jq is required"

jq -e '
  .schema_version == 1 and
  .repository_root == "/var/lib/ahriman" and
  (.repositories | type == "array")
' "$PKGPOOL_STATE_MANIFEST" >/dev/null || die "unsupported or malformed state manifest"

version="$(jq -r '.ahriman_version // empty' "$PKGPOOL_STATE_MANIFEST")"
[[ "$version" == "$PKGPOOL_AHRIMAN_VERSION" ]] || die "state Ahriman version '$version' does not match runtime '$PKGPOOL_AHRIMAN_VERSION'"

source_commit="$(jq -r '.source_commit // empty' "$PKGPOOL_STATE_MANIFEST")"
[[ "$source_commit" =~ ^[0-9a-f]{40}$ ]] || die "state manifest has an invalid source commit"

jq -e --arg repo "$PKGPOOL_REPOSITORY" --arg arch "$PKGPOOL_ARCHITECTURE" '
  any(.repositories[]; .name == $repo and .architecture == $arch)
' "$PKGPOOL_STATE_MANIFEST" >/dev/null || die "state manifest does not include the requested repository/architecture"

if [[ -n "${PKGPOOL_EXPECTED_STAGE:-}" ]]; then
  stage="$(jq -r '.stage // empty' "$PKGPOOL_STATE_MANIFEST")"
  [[ "$stage" == "$PKGPOOL_EXPECTED_STAGE" ]] || die "expected state stage '$PKGPOOL_EXPECTED_STAGE', got '$stage'"
fi

printf 'Verified Ahriman state: version=%s stage=%s source=%s\n' \
  "$version" "$(jq -r '.stage' "$PKGPOOL_STATE_MANIFEST")" "$source_commit"
