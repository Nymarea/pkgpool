#!/usr/bin/env python3
"""Read validated scalar settings from the repository's central TOML config."""

from __future__ import annotations

import argparse
import sys
import tomllib
from pathlib import Path
from typing import Any

DEFAULT_CONFIG = Path(__file__).resolve().parents[1] / "config" / "pkgpool.toml"


def read_value(config_path: Path, key: str) -> str:
    try:
        with config_path.open("rb") as stream:
            config: dict[str, Any] = tomllib.load(stream)

        value: Any = config
        for component in key.split("."):
            if not component or not isinstance(value, dict):
                raise KeyError(key)
            value = value[component]

        if not isinstance(value, str) or not value or any(char in value for char in "\r\n\0"):
            raise ValueError(f"{key} must be a non-empty single-line string")
        return value
    except (OSError, tomllib.TOMLDecodeError, KeyError) as error:
        raise ValueError(f"cannot read config value {key!r} from {config_path}: {error}") from error


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("key", help="Dotted TOML key, for example repository.name")
    parser.add_argument("--config", type=Path, default=DEFAULT_CONFIG)
    args = parser.parse_args()

    try:
        print(read_value(args.config, args.key))
    except ValueError as error:
        print(f"error: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
