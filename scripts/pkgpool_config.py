"""Shared, validated access to pkgpool's central TOML configuration."""

from __future__ import annotations

import os
import re
import tomllib
from urllib.parse import urlsplit
from pathlib import Path
from typing import Any

DEFAULT_CONFIG = Path(__file__).resolve().parents[1] / "config" / "pkgpool.toml"
REPOSITORY_TOKEN = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._+-]*$")
ARCHITECTURE_TOKEN = re.compile(r"^[A-Za-z0-9_+-]+$")
AHRIMAN_VERSION_TOKEN = re.compile(r"^[0-9]+\.[0-9]+\.[0-9]+$")
AHRIMAN_IMAGE_TOKEN = re.compile(r"^[a-z0-9][a-z0-9./:_-]*@sha256:([a-f0-9]{64})$")
AHRIMAN_DIGEST_TOKEN = re.compile(r"^sha256:[a-f0-9]{64}$")
GITHUB_REPOSITORY_TOKEN = re.compile(r"^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$")
OCI_IMAGE_COMPONENT = re.compile(r"^[a-z0-9][a-z0-9._-]*$")
PACKAGE_NAME_TOKEN = re.compile(r"^[a-z0-9][a-z0-9@._+-]*$")


class ConfigError(ValueError):
    """Raised when central pkgpool configuration is missing or inconsistent."""


def load_config(config_path: str | Path | None = None) -> dict[str, Any]:
    path = Path(config_path or os.environ.get("PKGPOOL_TOML_CONFIG") or DEFAULT_CONFIG)
    try:
        with path.open("rb") as stream:
            config = tomllib.load(stream)
    except (OSError, tomllib.TOMLDecodeError) as error:
        raise ConfigError(f"cannot read TOML configuration {path}: {error}") from error
    if not isinstance(config, dict):
        raise ConfigError(f"TOML configuration is not a table: {path}")
    return config


def _table(config: dict[str, Any], key: str) -> dict[str, Any]:
    value = config.get(key)
    if not isinstance(value, dict):
        raise ConfigError(f"[{key}] must be a TOML table")
    return value


def _required_string(table: dict[str, Any], key: str, section: str) -> str:
    value = table.get(key)
    if not isinstance(value, str) or not value or any(c in value for c in "\r\n\0"):
        raise ConfigError(f"{section}.{key} must be a non-empty single-line string")
    return value


def repository_identity(config: dict[str, Any]) -> tuple[str, str]:
    repository = _table(config, "repository")
    name = _required_string(repository, "name", "repository")
    architecture = _required_string(repository, "architecture", "repository")
    release_tag = _required_string(repository, "release_tag", "repository")
    if not REPOSITORY_TOKEN.fullmatch(name):
        raise ConfigError("repository.name contains unsupported characters")
    if not ARCHITECTURE_TOKEN.fullmatch(architecture):
        raise ConfigError("repository.architecture contains unsupported characters")

    targets = repository.get("supported_targets")
    if not isinstance(targets, list) or not targets:
        raise ConfigError("repository.supported_targets must contain at least one supported target")
    allowed: set[tuple[str, str, str]] = set()
    for index, target in enumerate(targets):
        if not isinstance(target, dict):
            raise ConfigError(f"repository.supported_targets[{index}] must be a table")
        target_name = _required_string(target, "name", f"repository.supported_targets[{index}]")
        target_arch = _required_string(target, "architecture", f"repository.supported_targets[{index}]")
        target_release_tag = _required_string(target, "release_tag", f"repository.supported_targets[{index}]")
        if (not REPOSITORY_TOKEN.fullmatch(target_name)
                or not ARCHITECTURE_TOKEN.fullmatch(target_arch)
                or not REPOSITORY_TOKEN.fullmatch(target_release_tag)):
            raise ConfigError(f"repository.supported_targets[{index}] contains an invalid identity")
        target = (target_name, target_arch, target_release_tag)
        if target in allowed:
            raise ConfigError(f"duplicate supported repository target: {target_name}/{target_arch}/{target_release_tag}")
        allowed.add(target)
    if (name, architecture, release_tag) not in allowed:
        raise ConfigError(
            f"unsupported repository target {name}/{architecture}/{release_tag}; "
            "the selected identity must exactly match repository.supported_targets"
        )
    return name, architecture



def signing_settings(config: dict[str, Any]) -> tuple[str, str]:
    signing = _table(config, "signing")
    fingerprint = _required_string(signing, "public_key_fingerprint", "signing")
    key_url = _required_string(signing, "public_key_url", "signing")
    parsed_url = urlsplit(key_url)
    if not re.fullmatch(r"[A-F0-9]{40}", fingerprint):
        raise ConfigError("signing.public_key_fingerprint must be a full uppercase 40-character fingerprint")
    if (parsed_url.scheme != "https" or parsed_url.hostname != "raw.githubusercontent.com"
            or parsed_url.username or parsed_url.password):
        raise ConfigError("signing.public_key_url must be an HTTPS raw.githubusercontent.com URL")
    return fingerprint, key_url


def client_settings(config: dict[str, Any]) -> tuple[str, str, str, str]:
    client = _table(config, "client")
    repository_config_path = _required_string(client, "repository_config_path", "client")
    pacman_config_path = _required_string(client, "pacman_config_path", "client")
    signature_policy = _required_string(client, "signature_policy", "client")
    keyring_package = _required_string(client, "keyring_package", "client")
    for key, path in (
        ("repository_config_path", repository_config_path),
        ("pacman_config_path", pacman_config_path),
    ):
        parts = Path(path).parts
        if not Path(path).is_absolute() or ".." in parts or not path.startswith("/etc/"):
            raise ConfigError(f"client.{key} must be an absolute path beneath /etc without traversal")
    repository = _table(config, "repository")
    repository_name = _required_string(repository, "name", "repository")
    expected_repository_config = f"/etc/pacman.d/{repository_name}.conf"
    if repository_config_path != expected_repository_config:
        raise ConfigError("client.repository_config_path must be /etc/pacman.d/<repository.name>.conf")
    if Path(pacman_config_path).name != "pacman.conf":
        raise ConfigError("client.pacman_config_path must name pacman.conf")
    if pacman_config_path == repository_config_path:
        raise ConfigError("client.pacman_config_path and repository_config_path must be different")
    if signature_policy != "PackageRequired DatabaseRequired TrustedOnly":
        raise ConfigError("client.signature_policy must require package and database signatures from trusted keys")
    if not PACKAGE_NAME_TOKEN.fullmatch(keyring_package):
        raise ConfigError("client.keyring_package contains unsupported characters")
    return repository_config_path, pacman_config_path, signature_policy, keyring_package


def oci_images(config: dict[str, Any]) -> tuple[str, str]:
    oci = _table(config, "oci")
    images: list[str] = []
    for key in ("state_image", "cache_image"):
        image = _required_string(oci, key, "oci")
        parts = image.split("/")
        if (len(parts) < 3 or parts[0] != "ghcr.io"
                or any(not OCI_IMAGE_COMPONENT.fullmatch(part) for part in parts[1:])):
            raise ConfigError(f"oci.{key} must be a GHCR repository reference without a tag or digest")
        images.append(image)
    if images[0] == images[1]:
        raise ConfigError("oci.state_image and oci.cache_image must be distinct")
    return images[0], images[1]


def github_repository(config: dict[str, Any]) -> str:
    github = _table(config, "github")
    repository = _required_string(github, "repository", "github")
    if not GITHUB_REPOSITORY_TOKEN.fullmatch(repository):
        raise ConfigError("github.repository must use the owner/repository form")
    return repository


def ahriman_runtime(config: dict[str, Any]) -> tuple[str, str, str]:
    ahriman = _table(config, "ahriman")
    version = _required_string(ahriman, "version", "ahriman")
    image = _required_string(ahriman, "image", "ahriman")
    image_digest = _required_string(ahriman, "image_digest", "ahriman")
    if not AHRIMAN_VERSION_TOKEN.fullmatch(version):
        raise ConfigError("ahriman.version must be a pinned semantic version")
    image_match = AHRIMAN_IMAGE_TOKEN.fullmatch(image)
    if image_match is None:
        raise ConfigError("ahriman.image must be an OCI image reference pinned by sha256 digest")
    if not AHRIMAN_DIGEST_TOKEN.fullmatch(image_digest):
        raise ConfigError("ahriman.image_digest must be a full sha256 digest")
    if image_match.group(1) != image_digest.removeprefix("sha256:"):
        raise ConfigError("ahriman.image digest and ahriman.image_digest must match")

    uid, gid = ahriman.get("uid"), ahriman.get("gid")
    if (isinstance(uid, bool) or not isinstance(uid, int) or uid <= 0
            or isinstance(gid, bool) or not isinstance(gid, int) or gid <= 0):
        raise ConfigError("ahriman.uid and ahriman.gid must be positive non-root integers")

    runtimes = ahriman.get("supported_runtimes")
    if not isinstance(runtimes, list) or not runtimes:
        raise ConfigError("ahriman.supported_runtimes must declare at least one supported runtime tuple")
    allowed: set[tuple[str, str, int, int]] = set()
    for index, runtime in enumerate(runtimes):
        if not isinstance(runtime, dict):
            raise ConfigError(f"ahriman.supported_runtimes[{index}] must be a table")
        supported_version = _required_string(runtime, "version", f"ahriman.supported_runtimes[{index}]")
        supported_digest = _required_string(runtime, "image_digest", f"ahriman.supported_runtimes[{index}]")
        supported_uid, supported_gid = runtime.get("uid"), runtime.get("gid")
        if (not AHRIMAN_VERSION_TOKEN.fullmatch(supported_version)
                or not AHRIMAN_DIGEST_TOKEN.fullmatch(supported_digest)
                or isinstance(supported_uid, bool) or not isinstance(supported_uid, int) or supported_uid <= 0
                or isinstance(supported_gid, bool) or not isinstance(supported_gid, int) or supported_gid <= 0):
            raise ConfigError(f"ahriman.supported_runtimes[{index}] contains an invalid version, digest, or service identity")
        runtime_tuple = (supported_version, supported_digest, supported_uid, supported_gid)
        if runtime_tuple in allowed:
            raise ConfigError(f"duplicate supported Ahriman runtime tuple: {runtime_tuple}")
        allowed.add(runtime_tuple)

    selected = (version, image_digest, uid, gid)
    if selected not in allowed:
        raise ConfigError(
            "unsupported Ahriman runtime tuple "
            f"version={version}, digest={image_digest}, uid={uid}, gid={gid}; "
            "it must exactly match a declared ahriman.supported_runtimes entry"
        )
    return version, image, image_digest


def ahriman_owner(config: dict[str, Any]) -> tuple[int, int]:
    ahriman_runtime(config)
    ahriman = _table(config, "ahriman")
    return int(ahriman["uid"]), int(ahriman["gid"])


def read_value(config: dict[str, Any], dotted_key: str) -> str:
    value: Any = config
    for component in dotted_key.split("."):
        if not component or not isinstance(value, dict) or component not in value:
            raise ConfigError(f"configuration key {dotted_key!r} does not exist")
        value = value[component]
    if isinstance(value, str) and value and not any(c in value for c in "\r\n\0"):
        return value
    if isinstance(value, int) and not isinstance(value, bool):
        return str(value)
    raise ConfigError(f"configuration value {dotted_key!r} must be a non-empty scalar string or integer")
