#!/usr/bin/env bash
# Verify shared shell accessors and environment override behavior.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
readonly ROOT_DIR

# shellcheck source=scripts/lib/pkgpool-config.sh
source "$ROOT_DIR/scripts/lib/pkgpool-config.sh"

[[ "$(pkgpool_repository)" == "nymarea-stable" ]]
[[ "$(pkgpool_architecture)" == "x86_64" ]]
[[ "$(pkgpool_release_tag)" == "nymarea-stable-x86_64" ]]
[[ "$(pkgpool_ahriman_version)" == "2.24.0" ]]
[[ "$(pkgpool_ahriman_image)" == "ghcr.io/arcan1s/ahriman@sha256:2a0f935c3e4638097e63d19a156b2b19456f4fe1f21f6303648272f3fc38b7ba" ]]
[[ "$(pkgpool_ahriman_image_digest)" == "sha256:2a0f935c3e4638097e63d19a156b2b19456f4fe1f21f6303648272f3fc38b7ba" ]]
[[ "$(pkgpool_state_image)" == "ghcr.io/nymarea/pkgpool-state" ]]
[[ "$(pkgpool_cache_image)" == "ghcr.io/nymarea/pkgpool-build-cache" ]]
[[ "$(PKGPOOL_AHRIMAN_IMAGE=example.invalid/image:test pkgpool_ahriman_image)" == "ghcr.io/arcan1s/ahriman@sha256:2a0f935c3e4638097e63d19a156b2b19456f4fe1f21f6303648272f3fc38b7ba" ]]
[[ "$(PKGPOOL_AHRIMAN_VERSION=999.0.0 pkgpool_ahriman_version)" == "2.24.0" ]]
[[ "$(PKGPOOL_AHRIMAN_IMAGE_DIGEST=sha256:0000000000000000000000000000000000000000000000000000000000000000 pkgpool_ahriman_image_digest)" == "sha256:2a0f935c3e4638097e63d19a156b2b19456f4fe1f21f6303648272f3fc38b7ba" ]]
[[ "$(pkgpool_github_owner)" == "Nymarea" ]]
[[ "$(pkgpool_github_repository_name)" == "pkgpool" ]]
[[ "$(env -u PKGPOOL_GITHUB_REPOSITORY -u GITHUB_REPOSITORY bash -c 'source "$1"; pkgpool_github_repository' _ "$ROOT_DIR/scripts/lib/pkgpool-config.sh")" == "Nymarea/pkgpool" ]]

# Repository identity must never drift from TOML through environment overrides.
[[ "$(PKGPOOL_REPOSITORY=custom-stable pkgpool_repository)" == "nymarea-stable" ]]
[[ "$(PKGPOOL_ARCHITECTURE=aarch64 pkgpool_architecture)" == "x86_64" ]]
[[ "$(PKGPOOL_RELEASE_TAG=custom-release pkgpool_release_tag)" == "nymarea-stable-x86_64" ]]
[[ "$(PKGPOOL_GITHUB_REPOSITORY=custom/repo pkgpool_github_repository)" == "Nymarea/pkgpool" ]]
[[ "$(GITHUB_REPOSITORY=workflow/repo pkgpool_github_repository)" == "Nymarea/pkgpool" ]]
[[ "$(PKGPOOL_GITHUB_REPOSITORY=override/repo GITHUB_REPOSITORY=workflow/repo pkgpool_github_repository)" == "Nymarea/pkgpool" ]]

# Host-side entrypoints must consume shared defaults rather than duplicating them.
# The public first-install script is deliberately standalone for curl-only
# distribution; its pinned values are checked against pkgpool.toml separately
# by test-repository-installer.sh.
for script in \
  scripts/build-repository.sh \
  scripts/publish-repository.sh \
  scripts/restore-or-initialize-state.sh \
  scripts/setup-ahriman.sh \
  scripts/state/pull.sh \
  scripts/state/publish.sh \
  scripts/state/verify.sh \
  scripts/state/publish-cache.sh \
  scripts/state/pull-cache.sh \
  scripts/state/promote-cache.sh \
  scripts/verify-release.sh; do
  grep -Fq 'source "$ROOT_DIR/scripts/lib/pkgpool-config.sh"' "$ROOT_DIR/$script" || {
    printf 'error: %s does not source the shared configuration library\n' "$script" >&2
    exit 1
  }
done

printf 'Shared runtime configuration regression checks passed.\n'
