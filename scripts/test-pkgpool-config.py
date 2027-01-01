#!/usr/bin/env python3
"""Regression tests for the central pkgpool TOML configuration reader."""

from __future__ import annotations

import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
READER = ROOT / "scripts" / "pkgpool-config.py"
CONFIG = ROOT / "config" / "pkgpool.toml"


class PkgpoolConfigTests(unittest.TestCase):
    def read(self, key: str, config: Path = CONFIG) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            [sys.executable, str(READER), "--config", str(config), key],
            check=False,
            capture_output=True,
            text=True,
        )

    def test_repository_identity_and_security_policy(self) -> None:
        self.assertEqual(self.read("repository.name").stdout.strip(), "nymarea-stable")
        self.assertEqual(self.read("repository.architecture").stdout.strip(), "x86_64")
        self.assertEqual(self.read("repository.release_tag").stdout.strip(), "nymarea-stable-x86_64")
        self.assertEqual(self.read("ahriman.uid").stdout.strip(), "643")
        self.assertEqual(self.read("ahriman.gid").stdout.strip(), "643")
        self.assertEqual(self.read("ahriman.version").stdout.strip(), "2.24.0")
        self.assertEqual(
            self.read("ahriman.image").stdout.strip(),
            "ghcr.io/arcan1s/ahriman@sha256:2a0f935c3e4638097e63d19a156b2b19456f4fe1f21f6303648272f3fc38b7ba",
        )
        self.assertEqual(
            self.read("ahriman.image_digest").stdout.strip(),
            "sha256:2a0f935c3e4638097e63d19a156b2b19456f4fe1f21f6303648272f3fc38b7ba",
        )
        self.assertEqual(self.read("github.repository").stdout.strip(), "Nymarea/pkgpool")
        self.assertEqual(self.read("oci.state_image").stdout.strip(), "ghcr.io/nymarea/pkgpool-state")
        self.assertEqual(self.read("oci.cache_image").stdout.strip(), "ghcr.io/nymarea/pkgpool-build-cache")
        self.assertEqual(self.read("client.keyring_package").stdout.strip(), "nymarea-keyring")
        self.assertEqual(
            self.read("client.signature_policy").stdout.strip(),
            "PackageRequired DatabaseRequired TrustedOnly",
        )

    def test_public_key_fingerprint_is_pinned(self) -> None:
        result = self.read("signing.public_key_fingerprint")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertRegex(result.stdout.strip(), r"^[A-F0-9]{40}$")

    def test_ahriman_image_and_digest_must_match(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            invalid_config = Path(directory) / "invalid.toml"
            source = CONFIG.read_text(encoding="utf-8")
            source = source.replace(
                'image_digest = "sha256:2a0f935c3e4638097e63d19a156b2b19456f4fe1f21f6303648272f3fc38b7ba"',
                'image_digest = "sha256:' + "0" * 64 + '"',
                1,
            )
            invalid_config.write_text(source, encoding="utf-8")
            result = self.read("ahriman.image", invalid_config)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("image digest and ahriman.image_digest must match", result.stderr)

    def test_unlisted_ahriman_runtime_is_rejected(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            invalid_config = Path(directory) / "unsupported-runtime.toml"
            source = CONFIG.read_text(encoding="utf-8")
            original_digest = "2a0f935c3e4638097e63d19a156b2b19456f4fe1f21f6303648272f3fc38b7ba"
            unsupported_digest = "0" * 64
            source = source.replace(
                f"image = \"ghcr.io/arcan1s/ahriman@sha256:{original_digest}\"",
                f"image = \"ghcr.io/arcan1s/ahriman@sha256:{unsupported_digest}\"",
                1,
            )
            source = source.replace(
                f'image_digest = "sha256:{original_digest}"',
                f'image_digest = "sha256:{unsupported_digest}"',
                1,
            )
            invalid_config.write_text(source, encoding="utf-8")
            result = self.read("ahriman.version", invalid_config)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("unsupported Ahriman runtime tuple", result.stderr)

    def test_client_repository_path_tracks_repository_name(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            invalid_config = Path(directory) / "wrong-repository-path.toml"
            source = CONFIG.read_text(encoding="utf-8").replace(
                'repository_config_path = "/etc/pacman.d/nymarea-stable.conf"',
                'repository_config_path = "/etc/pacman.d/other-repository.conf"',
                1,
            )
            invalid_config.write_text(source, encoding="utf-8")
            result = self.read("client.repository_config_path", invalid_config)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("must be /etc/pacman.d/<repository.name>.conf", result.stderr)

    def test_client_rejects_weakened_signature_policy(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            invalid_config = Path(directory) / "weak-policy.toml"
            source = CONFIG.read_text(encoding="utf-8").replace(
                'signature_policy = "PackageRequired DatabaseRequired TrustedOnly"',
                'signature_policy = "Optional"',
                1,
            )
            invalid_config.write_text(source, encoding="utf-8")
            result = self.read("client.signature_policy", invalid_config)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("must require package and database signatures", result.stderr)

    def test_missing_key_fails_closed(self) -> None:
        result = self.read("repository.missing")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(result.stdout, "")

    def test_multiline_value_is_rejected(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            invalid_config = Path(directory) / "invalid.toml"
            invalid_config.write_text(
                CONFIG.read_text(encoding="utf-8") + '\n[sample]\nvalue = "first\\nsecond"\n',
                encoding="utf-8",
            )
            result = self.read("sample.value", invalid_config)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(result.stdout, "")


if __name__ == "__main__":
    unittest.main()
