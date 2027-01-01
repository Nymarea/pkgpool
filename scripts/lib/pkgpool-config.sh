#!/usr/bin/env bash
# Shared accessors for the repository's central TOML configuration.
PKGPOOL_CONFIG_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)"
readonly PKGPOOL_CONFIG_ROOT

pkgpool_toml_config_path() {
  realpath -e -- "${PKGPOOL_TOML_CONFIG:-$PKGPOOL_CONFIG_ROOT/config/pkgpool.toml}"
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
  pkgpool_config_value github.repository
}

pkgpool_github_owner() {
  local repository
  repository="$(pkgpool_github_repository)"
  printf '%s\\n' "${repository%%/*}"
}

pkgpool_github_repository_name() {
  local repository
  repository="$(pkgpool_github_repository)"
  printf '%s\\n' "${repository#*/}"
}

pkgpool_ahriman_uid() {
  pkgpool_config_value ahriman.uid
}

pkgpool_ahriman_gid() {
  pkgpool_config_value ahriman.gid
}

pkgpool_ahriman_version() {
  pkgpool_config_value ahriman.version
}

pkgpool_ahriman_image() {
  pkgpool_config_value ahriman.image
}

pkgpool_ahriman_image_digest() {
  pkgpool_config_value ahriman.image_digest
}

pkgpool_state_image() {
  pkgpool_config_value oci.state_image
}

pkgpool_cache_image() {
  pkgpool_config_value oci.cache_image
}
