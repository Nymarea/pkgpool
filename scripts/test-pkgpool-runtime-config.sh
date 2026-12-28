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

[[ "$(PKGPOOL_REPOSITORY=custom-stable pkgpool_repository)" == "custom-stable" ]]
[[ "$(PKGPOOL_ARCHITECTURE=aarch64 pkgpool_architecture)" == "aarch64" ]]
[[ "$(PKGPOOL_RELEASE_TAG=custom-release pkgpool_release_tag)" == "custom-release" ]]

printf 'Shared runtime configuration regression checks passed.\n'
