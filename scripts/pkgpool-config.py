#!/usr/bin/env python3
"""Read validated scalar settings from the repository's central TOML config."""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

from pkgpool_config import (
    ConfigError,
    ahriman_runtime,
    github_repository,
    load_config,
    oci_images,
    read_value,
    repository_identity,
    signing_settings,
    client_settings,
)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("key", help="Dotted TOML key, for example repository.name")
    parser.add_argument("--config", type=Path, default=None)
    args = parser.parse_args()

    try:
        config = load_config(args.config)
        # Validate the repository target whenever the central reader is used;
        # this prevents individual consumers from accepting an unsupported pair.
        repository_identity(config)
        ahriman_runtime(config)
        github_repository(config)
        oci_images(config)
        signing_settings(config)
        client_settings(config)
        print(read_value(config, args.key))
    except ConfigError as error:
        print(f"error: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
