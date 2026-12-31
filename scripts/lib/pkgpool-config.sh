#!/usr/bin/env bash
# Shared accessors for the repository's central TOML configuration.
PKGPOOL_CONFIG_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)"
readonly PKGPOOL_CONFIG_ROOT

pkgpool_toml_config_path() {
  printf '%s\\n' "${PKGPOOL_TOML_CONFIG:-$PKGPOOL_CONFIG_ROOT/config/pkgpool.toml}"
}

pkgpool_config_value() {
  python "$PKGPOOL_CONFIG_ROOT/scripts/pkgpool-config.py" --config "$(pkgpool_toml_config_path)" "$1"
}

# Repository identity is configuration, not an environment override. Every
# consumer and validator must agree on the one selected TOML target.
pkgpool_repository() {
  pkgpool_config_value repository.name
}

pkgpool_architecture() {
  pkgpool_config_value repository.architecture
}

pkgpool_release_tag() {
  pkgpool_config_value repository.release_tag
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
