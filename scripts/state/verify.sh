#!/usr/bin/env bash
# Validate Repository State metadata and its Ahriman filesystem invariants.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/../.." && pwd -P)"
readonly ROOT_DIR

# shellcheck source=scripts/lib/pkgpool-config.sh
source "$ROOT_DIR/scripts/lib/pkgpool-config.sh"

die() { printf 'error: %s\n' "$*" >&2; exit 1; }
: "${PKGPOOL_STATE_MANIFEST:?PKGPOOL_STATE_MANIFEST is required}"
PKGPOOL_AHRIMAN_VERSION="$(pkgpool_ahriman_version)"
PKGPOOL_AHRIMAN_IMAGE_DIGEST="$(pkgpool_ahriman_image_digest)"
readonly PKGPOOL_AHRIMAN_VERSION PKGPOOL_AHRIMAN_IMAGE_DIGEST
PKGPOOL_REPOSITORY="$(pkgpool_repository)"
PKGPOOL_ARCHITECTURE="$(pkgpool_architecture)"
readonly PKGPOOL_REPOSITORY PKGPOOL_ARCHITECTURE
PKGPOOL_TOML_CONFIG_PATH="$(pkgpool_toml_config_path)"
readonly PKGPOOL_TOML_CONFIG_PATH
[[ -s "$PKGPOOL_STATE_MANIFEST" ]] || die "state manifest is missing"
command -v jq >/dev/null 2>&1 || die "jq is required"
command -v sudo >/dev/null 2>&1 || die "sudo is required"
command -v python3 >/dev/null 2>&1 || die "Python 3 is required"

schema="$(jq -r '.schema_version // empty' "$PKGPOOL_STATE_MANIFEST")"
case "$schema" in
  1)
    # Schema 1 is the existing monolithic State format. It is accepted only
    # to allow the one-time extraction of legacy cache directories.
    jq -e --arg repo "$PKGPOOL_REPOSITORY" --arg arch "$PKGPOOL_ARCHITECTURE" '
      .repository_root == "/var/lib/ahriman" and
      (.repositories | type == "array" and length == 1) and
      .repositories[0].name == $repo and .repositories[0].architecture == $arch
    ' "$PKGPOOL_STATE_MANIFEST" >/dev/null || die "malformed legacy state manifest"
    ;;
  2)
    jq -e --arg digest "$PKGPOOL_AHRIMAN_IMAGE_DIGEST" \
      --arg repo "$PKGPOOL_REPOSITORY" --arg arch "$PKGPOOL_ARCHITECTURE" '
      .kind == "state" and
      .repository_root == "/var/lib/ahriman" and
      .ahriman_image_digest == $digest and
      (.repositories | type == "array" and length == 1) and
      .repositories[0].name == $repo and
      .repositories[0].architecture == $arch and
      (.stage | IN("candidate", "published", "initialized")) and
      (.workflow_run_id | type == "string" and test("^[0-9]+$")) and
      (.workflow_run_attempt | type == "string" and test("^[0-9]+$"))
    ' "$PKGPOOL_STATE_MANIFEST" >/dev/null || die "malformed or incompatible split Repository State manifest"
    ;;
  *) die "unsupported Repository State schema version: $schema" ;;
esac

version="$(jq -r '.ahriman_version // empty' "$PKGPOOL_STATE_MANIFEST")"
[[ "$version" == "$PKGPOOL_AHRIMAN_VERSION" ]] || die "state Ahriman version '$version' does not match runtime '$PKGPOOL_AHRIMAN_VERSION'"
source_commit="$(jq -r '.source_commit // empty' "$PKGPOOL_STATE_MANIFEST")"
[[ "$source_commit" =~ ^[0-9a-f]{40}$ ]] || die "state manifest has an invalid source commit"

jq -e --arg repo "$PKGPOOL_REPOSITORY" --arg arch "$PKGPOOL_ARCHITECTURE" '
  any(.repositories[]; .name == $repo and .architecture == $arch)
' "$PKGPOOL_STATE_MANIFEST" >/dev/null || die "state manifest does not include the requested repository/architecture"

if [[ -n "${PKGPOOL_EXPECTED_SOURCE_COMMIT:-}" ]]; then
  [[ "$source_commit" == "$PKGPOOL_EXPECTED_SOURCE_COMMIT" ]] || die "state source commit does not match the expected build input"
fi

if [[ -n "${PKGPOOL_EXPECTED_WORKFLOW_RUN_ID:-}" ]]; then
  manifest_run_id="$(jq -r '.workflow_run_id // empty' "$PKGPOOL_STATE_MANIFEST")"
  [[ "$manifest_run_id" == "$PKGPOOL_EXPECTED_WORKFLOW_RUN_ID" ]] || die "state manifest belongs to workflow run '$manifest_run_id', not '$PKGPOOL_EXPECTED_WORKFLOW_RUN_ID'"
fi
if [[ -n "${PKGPOOL_EXPECTED_WORKFLOW_RUN_ATTEMPT:-}" ]]; then
  manifest_attempt="$(jq -r '.workflow_run_attempt // empty' "$PKGPOOL_STATE_MANIFEST")"
  [[ "$manifest_attempt" == "$PKGPOOL_EXPECTED_WORKFLOW_RUN_ATTEMPT" ]] || die "state manifest belongs to workflow attempt '$manifest_attempt', not '$PKGPOOL_EXPECTED_WORKFLOW_RUN_ATTEMPT'"
fi

if [[ -n "${PKGPOOL_EXPECTED_STAGE:-}" ]]; then
  stage="$(jq -r '.stage // empty' "$PKGPOOL_STATE_MANIFEST")"
  [[ "$stage" == "$PKGPOOL_EXPECTED_STAGE" ]] || die "expected state stage '$PKGPOOL_EXPECTED_STAGE', got '$stage'"
fi

if [[ -n "${PKGPOOL_STATE_DIR:-}" ]]; then
  [[ -s "$PKGPOOL_STATE_DIR/ahriman.db" ]] || die "restored Ahriman database is missing"
  if [[ "$schema" == 2 ]]; then
    [[ -d "$PKGPOOL_STATE_DIR/archive/packages" ]] || die "Repository State archive/packages is missing"
    [[ -d "$PKGPOOL_STATE_DIR/archive/repos" ]] || die "Repository State archive/repos is missing"
    [[ -d "$PKGPOOL_STATE_DIR/repository/$PKGPOOL_REPOSITORY/$PKGPOOL_ARCHITECTURE" ]] || die "Repository State metadata directory is missing"
    [[ -d "$PKGPOOL_STATE_DIR/.config/ahriman" ]] || die "generated Ahriman service configuration is missing"
    [[ -d "$PKGPOOL_STATE_DIR/.config/ahriman/pacman.conf.d" ]] || die "Ahriman devtools pacman configuration directory is missing"
    sudo python3 "$ROOT_DIR/scripts/state/validate-state-tree.py" --permissions --config "$PKGPOOL_TOML_CONFIG_PATH" "$PKGPOOL_STATE_DIR"
  fi
fi

printf 'Verified Repository State: schema=%s version=%s stage=%s source=%s\n' \
  "$schema" "$version" "$(jq -r '.stage // "legacy"' "$PKGPOOL_STATE_MANIFEST")" "$source_commit"
