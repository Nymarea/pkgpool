#!/usr/bin/env bash
# Validate and package candidate State and optional Cache OCI images.
set -Eeuo pipefail

readonly ROOT_DIR="$(cd -- "$(dirname -- "$0")/../.." && pwd -P)"
readonly STATE_DIR="${PKGPOOL_STATE_DIR:?PKGPOOL_STATE_DIR is required}"
readonly CACHE_DIR="${PKGPOOL_CACHE_DIR:?PKGPOOL_CACHE_DIR is required}"
readonly SOURCE_COMMIT="${GITHUB_SHA:?GITHUB_SHA is required}"
readonly RUN_ID="${GITHUB_RUN_ID:?GITHUB_RUN_ID is required}"
readonly RUN_ATTEMPT="${GITHUB_RUN_ATTEMPT:?GITHUB_RUN_ATTEMPT is required}"
readonly REPOSITORY="${PKGPOOL_REPOSITORY:-nymarea-stable}"
readonly ARCHITECTURE="${PKGPOOL_ARCHITECTURE:-x86_64}"
readonly AHRIMAN_IMAGE="${PKGPOOL_AHRIMAN_IMAGE:-ghcr.io/arcan1s/ahriman@sha256:2a0f935c3e4638097e63d19a156b2b19456f4fe1f21f6303648272f3fc38b7ba}"
readonly STATE_IMAGE="${PKGPOOL_STATE_IMAGE:-ghcr.io/nymarea/pkgpool-state}"
readonly CACHE_IMAGE="${PKGPOOL_CACHE_IMAGE:-ghcr.io/nymarea/pkgpool-build-cache}"
readonly CANDIDATE_TAG="candidate-${RUN_ID}-${RUN_ATTEMPT}"
readonly LAYER_LIMIT_BYTES="${PKGPOOL_LAYER_LIMIT_BYTES:-8589934592}"

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

"$ROOT_DIR/scripts/state/verify.sh" state "$STATE_DIR"

if sudo grep -RIlE 'BEGIN PGP PRIVATE KEY BLOCK|gh[pousr]_[A-Za-z0-9_]{20,}|github_pat_[A-Za-z0-9_]+' \
    "$STATE_DIR" "$CACHE_DIR" >/dev/null 2>&1; then
    die "Credential-like material was found in State or Cache"
fi

previous_state="${PKGPOOL_PREVIOUS_STATE_MANIFEST:-}"
parent_state="none"
if [[ -n "$previous_state" && -s "$previous_state" ]]; then
    parent_state="$(jq -r '.source_commit // "unknown"' "$previous_state")"
fi

state_manifest="${RUNNER_TEMP:-/tmp}/pkgpool-state-manifest.json"
jq -n \
    --arg kind state \
    --arg ahriman_image "$AHRIMAN_IMAGE" \
    --arg repository "$REPOSITORY" \
    --arg architecture "$ARCHITECTURE" \
    --arg source_commit "$SOURCE_COMMIT" \
    --arg run_id "$RUN_ID" \
    --arg run_attempt "$RUN_ATTEMPT" \
    --arg parent_state "$parent_state" \
    --arg created_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    '{schema_version:1,kind:$kind,ahriman_image:$ahriman_image,repository:$repository,architectures:[$architecture],source_commit:$source_commit,workflow_run_id:$run_id,workflow_run_attempt:$run_attempt,parent_state:$parent_state,created_at:$created_at,stage:"candidate"}' \
    > "$state_manifest"

state_candidate="$STATE_IMAGE:$CANDIDATE_TAG"
"$ROOT_DIR/scripts/state/publish.sh" state "$STATE_DIR" "$state_manifest" "$state_candidate"

cache_created=false
cache_manifest="${RUNNER_TEMP:-/tmp}/pkgpool-cache-manifest.json"
cache_ok=true
for directory in chroot cache pacman; do
    path="$CACHE_DIR/$directory"
    [[ -d "$path" ]] || { cache_ok=false; break; }
    bytes="$(sudo du -sb "$path" | awk '{print $1}')"
    if (( bytes >= LAYER_LIMIT_BYTES )); then
        printf 'Build Cache layer exceeds safety limit; skipping Cache candidate: %s (%s bytes)\n' "$path" "$bytes"
        cache_ok=false
        break
    fi
done

if [[ "$cache_ok" == true ]]; then
    jq -n \
        --arg kind cache \
        --arg ahriman_image "$AHRIMAN_IMAGE" \
        --arg repository "$REPOSITORY" \
        --arg architecture "$ARCHITECTURE" \
        --arg source_commit "$SOURCE_COMMIT" \
        --arg run_id "$RUN_ID" \
        --arg created_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
        '{schema_version:1,kind:$kind,ahriman_image:$ahriman_image,repository:$repository,architectures:[$architecture],source_commit:$source_commit,workflow_run_id:$run_id,created_at:$created_at,stage:"candidate"}' \
        > "$cache_manifest"
    if "$ROOT_DIR/scripts/state/publish.sh" cache "$CACHE_DIR" "$cache_manifest" "$CACHE_IMAGE:$CANDIDATE_TAG"; then
        cache_created=true
    else
        echo "Build Cache candidate could not be created; continuing without a new Cache image."
    fi
fi

if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
    printf 'state_candidate=%s\n' "$state_candidate" >> "$GITHUB_OUTPUT"
    printf 'cache_candidate=%s\n' "$CACHE_IMAGE:$CANDIDATE_TAG" >> "$GITHUB_OUTPUT"
    printf 'cache_created=%s\n' "$cache_created" >> "$GITHUB_OUTPUT"
fi
