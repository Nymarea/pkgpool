"""Shared, validated access to pkgpool's central TOML configuration."""

from __future__ import annotations

import os
import re
import tomllib
from pathlib import Path
from typing import Any

DEFAULT_CONFIG = Path(__file__).resolve().parents[1] / "config" / "pkgpool.toml"
REPOSITORY_TOKEN = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._+-]*$")
ARCHITECTURE_TOKEN = re.compile(r"^[A-Za-z0-9_+-]+$")
AHRIMAN_VERSION_TOKEN = re.compile(r"^[0-9]+\\.[0-9]+\\.[0-9]+$")
AHRIMAN_IMAGE_TOKEN = re.compile(r"^[a-z0-9][a-z0-9./:_-]*@sha256:([a-f0-9]{64})$")
AHRIMAN_DIGEST_TOKEN = re.compile(r"^sha256:[a-f0-9]{64}$")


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


def ahriman_owner(config: dict[str, Any]) -> tuple[int, int]:
    ahriman = _table(config, "ahriman")
    selected: list[int] = []
    for key in ("uid", "gid"):
        raw = ahriman.get(key)
        if isinstance(raw, bool) or not isinstance(raw, int) or raw <= 0:
            raise ConfigError(f"ahriman.{key} must be a positive non-root integer")
        selected.append(raw)

    identities = ahriman.get("supported_identities")
    if not isinstance(identities, list) or not identities:
        raise ConfigError("ahriman.supported_identities must declare at least one supported image identity")
    allowed: set[tuple[int, int]] = set()
    for index, identity in enumerate(identities):
        if not isinstance(identity, dict):
            raise ConfigError(f"ahriman.supported_identities[{index}] must be a table")
        uid, gid = identity.get("uid"), identity.get("gid")
        if (isinstance(uid, bool) or not isinstance(uid, int) or uid <= 0
                or isinstance(gid, bool) or not isinstance(gid, int) or gid <= 0):
            raise ConfigError(f"ahriman.supported_identities[{index}] must contain positive non-root UID/GID integers")
        pair = (uid, gid)
        if pair in allowed:
            raise ConfigError(f"duplicate supported Ahriman identity: {uid}:{gid}")
        allowed.add(pair)
    selected_pair = (selected[0], selected[1])
    if selected_pair not in allowed:
        raise ConfigError(
            f"unsupported Ahriman service identity {selected_pair[0]}:{selected_pair[1]}; "
            "it must match a declared ahriman.supported_identities entry"
        )
    return selected_pair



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
    return version, image, image_digest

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
