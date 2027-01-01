#!/usr/bin/env python3
"""Prove all State validators follow a changed central repository identity."""

from __future__ import annotations

import json
import os
import re
from pathlib import Path
import subprocess
import sys
import tarfile
import tempfile

ROOT = Path(__file__).resolve().parents[1]
CONFIG = ROOT / "config/pkgpool.toml"
sys.path.insert(0, str(ROOT / "scripts"))
from pkgpool_config import ahriman_runtime, load_config


def run(command: list[str], *, env: dict[str, str] | None = None) -> subprocess.CompletedProcess[str]:
    return subprocess.run(command, capture_output=True, text=True, check=False, env=env)


with tempfile.TemporaryDirectory(prefix="pkgpool-config-identity.") as temporary:
    temp = Path(temporary)
    config = temp / "alternate.toml"
    source = CONFIG.read_text(encoding="utf-8")
    source = source.replace('release_tag = "nymarea-stable-x86_64"', 'release_tag = "example-stable-aarch64"', 1)
    source = source.replace('release_tag = "nymarea-stable-x86_64"', 'release_tag = "example-stable-aarch64"', 1)
    source = source.replace('name = "nymarea-stable"', 'name = "example-stable"', 1)
    source = source.replace('repository_config_path = "/etc/pacman.d/nymarea-stable.conf"', 'repository_config_path = "/etc/pacman.d/example-stable.conf"', 1)
    source = source.replace('architecture = "x86_64"', 'architecture = "aarch64"', 1)
    source = source.replace('name = "nymarea-stable"', 'name = "example-stable"', 1)
    source = source.replace('architecture = "x86_64"', 'architecture = "aarch64"', 1)
    test_uid = os.getuid() or 1001
    test_gid = os.getgid() or 1001
    source = re.sub(r"(?m)^uid = [0-9]+$", f"uid = {test_uid}", source)
    source = re.sub(r"(?m)^gid = [0-9]+$", f"gid = {test_gid}", source)
    config.write_text(source, encoding="utf-8")
    ahriman_version, _, ahriman_image_digest = ahriman_runtime(load_config(config))

    # The shared CLI must expose the selected identity from the alternate TOML.
    for key, expected in (
        ("repository.name", "example-stable"),
        ("repository.architecture", "aarch64"),
        ("repository.release_tag", "example-stable-aarch64"),
        ("ahriman.uid", str(test_uid)),
        ("ahriman.gid", str(test_gid)),
    ):
        result = run([sys.executable, str(ROOT / "scripts/pkgpool-config.py"), "--config", str(config), key])
        assert result.returncode == 0, result.stderr
        assert result.stdout.strip() == expected

    state = temp / "state"

    def set_state_owner() -> None:
        if os.getuid() == 0:
            for item in (state, *state.rglob("*")):
                os.chown(item, test_uid, test_gid, follow_symlinks=False)

    repo = state / "repository/example-stable/aarch64"
    (state / "archive/packages").mkdir(parents=True)
    (state / "archive/repos").mkdir()
    (state / ".config/ahriman/pacman.conf.d").mkdir(parents=True)
    repo.mkdir(parents=True)
    (state / "ahriman.db").write_bytes(b"synthetic database")
    set_state_owner()

    # The tree validator must derive its required repository path and aliases
    # from the alternate TOML rather than the Nymarea production identity.
    tree_args = [sys.executable, str(ROOT / "scripts/state/validate-state-tree.py"),
                 "--config", str(config)]
    if os.getuid() == 0 or (os.getuid() > 0 and os.getgid() > 0):
        tree_args.append("--permissions")
    result = run([*tree_args, str(state)])
    assert result.returncode == 0, result.stderr

    # Candidate metadata validation must inspect the same configured repository.
    package_base = "demo"
    archive_dir = state / "archive/packages/d/demo"
    archive_dir.mkdir(parents=True)
    package = archive_dir / "demo-1.0-1-aarch64.pkg.tar.zst"
    package.write_bytes(b"synthetic package")
    (repo / package.name).symlink_to("../../../archive/packages/d/demo/" + package.name)
    set_state_owner()
    metadata = temp / "candidate.json"
    metadata.write_text(json.dumps({
        "schema_version": 1,
        "kind": "candidate",
        "resolved_package_bases": package_base,
        "removed_package_bases": "",
    }), encoding="utf-8")
    result = run([sys.executable, str(ROOT / "scripts/state/validate-candidate-state.py"),
                  "--config", str(config), str(state), str(metadata)])
    assert result.returncode == 0, result.stderr

    # Safe extraction must require the same configured repository layout.
    artifact_state = temp / "artifact-state"
    (artifact_state / "archive/packages").mkdir(parents=True)
    (artifact_state / "archive/repos").mkdir()
    (artifact_state / "repository/example-stable/aarch64").mkdir(parents=True)
    (artifact_state / ".config/ahriman/pacman.conf.d").mkdir(parents=True)
    for name in ("chroot", "cache", "pacman"):
        (artifact_state / name).mkdir()
    (artifact_state / "ahriman.db").write_bytes(b"synthetic database")
    archive = temp / "candidate.tar"
    with tarfile.open(archive, "w") as bundle:
        for path in artifact_state.iterdir():
            bundle.add(path, arcname=path.name, recursive=True)
    destination = temp / "extracted"
    destination.mkdir()
    result = run([sys.executable, str(ROOT / "scripts/state/extract-candidate-artifact.py"),
                  "--config", str(config), str(archive), str(destination)])
    assert result.returncode == 0, result.stderr
    assert (destination / "repository/example-stable/aarch64").is_dir()

    # Manifest verification must use the same TOML identity, not a duplicated
    # Nymarea literal in the shell verifier.
    manifest = temp / "state-manifest.json"
    manifest.write_text(json.dumps({
        "schema_version": 2,
        "kind": "state",
        "ahriman_version": ahriman_version,
        "ahriman_image_digest": ahriman_image_digest,
        "repository_root": "/var/lib/ahriman",
        "source_commit": "0123456789abcdef0123456789abcdef01234567",
        "workflow_run_id": "123",
        "workflow_run_attempt": "1",
        "stage": "candidate",
        "repositories": [{"name": "example-stable", "architecture": "aarch64"}],
    }), encoding="utf-8")
    verifier_env = os.environ.copy()
    verifier_env.update({
        "PKGPOOL_TOML_CONFIG": str(config),
        "PKGPOOL_STATE_MANIFEST": str(manifest),
        **({"PKGPOOL_STATE_DIR": str(state)}
           if os.getuid() == 0 or (os.getuid() > 0 and os.getgid() > 0) else {}),
        "PKGPOOL_AHRIMAN_VERSION": "999.0.0",
        "PKGPOOL_AHRIMAN_IMAGE_DIGEST": "sha256:" + "0" * 64,
    })
    result = run(["bash", str(ROOT / "scripts/state/verify.sh")], env=verifier_env)
    assert result.returncode == 0, result.stderr
    manifest.write_text(manifest.read_text(encoding="utf-8").replace(
        '"name": "example-stable"', '"name": "nymarea-stable"'), encoding="utf-8")
    result = run(["bash", str(ROOT / "scripts/state/verify.sh")], env=verifier_env)
    assert result.returncode != 0

    # A selected identity not present as an exact supported pair must fail closed.
    unsupported = temp / "unsupported.toml"
    unsupported.write_text(source.replace('architecture = "aarch64"', 'architecture = "x86_64"', 1),
                           encoding="utf-8")
    result = run([sys.executable, str(ROOT / "scripts/state/validate-state-tree.py"),
                  "--config", str(unsupported), str(state)])
    assert result.returncode != 0
    assert "unsupported repository target" in result.stderr

    unsupported_owner = temp / "unsupported-owner.toml"
    unsupported_owner.write_text(
        source.replace(f"uid = {test_uid}", f"uid = {test_uid + 1}", 1),
        encoding="utf-8",
    )
    result = run([sys.executable, str(ROOT / "scripts/pkgpool-config.py"),
                  "--config", str(unsupported_owner), "ahriman.uid"])
    assert result.returncode != 0
    assert "unsupported Ahriman runtime tuple" in result.stderr

print("Central identity regression passed: repository and Ahriman identity changes are consistently validated from TOML.")
