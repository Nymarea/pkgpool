#!/usr/bin/env python3
"""Regression tests for candidate package inventory consistency."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from pkgpool_config import load_config, repository_identity

ROOT = Path(__file__).resolve().parents[2]
VALIDATOR = ROOT / "scripts/state/validate-candidate-state.py"
REPOSITORY, ARCHITECTURE = repository_identity(load_config())


def run(state: Path, metadata: Path):
    return subprocess.run(
        [sys.executable, str(VALIDATOR), str(state), str(metadata)],
        capture_output=True, text=True, check=False,
    )


with tempfile.TemporaryDirectory(prefix="pkgpool-candidate-state.") as directory:
    root = Path(directory)
    state = root / "state"
    repo = state / "repository" / REPOSITORY / ARCHITECTURE
    updated_archive = state / "archive/packages/d/demo"
    retired_archive = state / "archive/packages/r/retired"
    (state / "archive/repos").mkdir(parents=True)
    (state / ".config/ahriman/pacman.conf.d").mkdir(parents=True)
    repo.mkdir(parents=True)
    updated_archive.mkdir(parents=True)
    retired_archive.mkdir(parents=True)
    (state / "ahriman.db").write_bytes(b"database")
    updated_file = updated_archive / "demo-1.0-1-any.pkg.tar.zst"
    retired_file = retired_archive / "retired-1.0-1-any.pkg.tar.zst"
    updated_file.write_bytes(b"updated package")
    retired_file.write_bytes(b"retired package")
    (repo / updated_file.name).symlink_to("../../../archive/packages/d/demo/" + updated_file.name)
    metadata = root / "candidate.json"
    metadata.write_text(json.dumps({
        "schema_version": 1,
        "kind": "candidate",
        "package_bases": "all",
        "resolved_package_bases": "demo",
        "removed_package_bases": "retired",
        "source_commit": "0123456789abcdef0123456789abcdef01234567",
        "head_sha": "0123456789abcdef0123456789abcdef01234567",
        "run_id": "1",
        "run_attempt": "1",
    }), encoding="utf-8")

    valid = run(state, metadata)
    if valid.returncode != 0:
        raise SystemExit("consistent candidate State was rejected: " + valid.stderr)

    (repo / updated_file.name).unlink()
    missing_update = run(state, metadata)
    if missing_update.returncode == 0:
        raise SystemExit("candidate State without an updated package repository link was accepted")
    (repo / updated_file.name).symlink_to("../../../archive/packages/b/bootc/" + updated_file.name)

    (repo / retired_file.name).symlink_to("../../../archive/packages/r/retired/" + retired_file.name)
    stale_retirement = run(state, metadata)
    if stale_retirement.returncode == 0:
        raise SystemExit("candidate State retaining a retired package repository link was accepted")

print("Candidate State tests passed: updates must be archived and linked; retirements must be absent from the repository.")
