#!/usr/bin/env bash
# Shared accessors for the repository's central TOML configuration.
PKGPOOL_CONFIG_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)"
readonly PKGPOOL_CONFIG_ROOT

pkgpool_config_value() {
  python "$PKGPOOL_CONFIG_ROOT/scripts/pkgpool-config.py" "$1"
}

pkgpool_config_or_environment() {
  local environment_name="$1"
  local config_key="$2"
  local environment_value="${!environment_name:-}"

  if [[ -n "$environment_value" ]]; then
    printf '%s\n' "$environment_value"
  else
    pkgpool_config_value "$config_key"
  fi
}

pkgpool_repository() {
  pkgpool_config_or_environment PKGPOOL_REPOSITORY repository.name
}

pkgpool_architecture() {
  pkgpool_config_or_environment PKGPOOL_ARCHITECTURE repository.architecture
}

pkgpool_release_tag() {
  pkgpool_config_or_environment PKGPOOL_RELEASE_TAG repository.release_tag
}

pkgpool_github_repository() {
  local repository="${PKGPOOL_GITHUB_REPOSITORY:-${GITHUB_REPOSITORY:-}}"
  if [[ -n "$repository" ]]; then
    printf '%s\n' "$repository"
  else
    pkgpool_config_value github.repository
  fi
}

pkgpool_ahriman_uid() {
  pkgpool_config_value ahriman.uid
}

pkgpool_ahriman_gid() {
  pkgpool_config_value ahriman.gid
}
