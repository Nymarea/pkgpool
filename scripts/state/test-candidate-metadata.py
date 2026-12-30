#!/usr/bin/env python3
"""Regression tests for candidate.json schema, selection and workflow binding."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
VALIDATOR = ROOT / "scripts/state/validate-candidate-metadata.py"
RUN_ID = "12345"
ATTEMPT = "2"
HEAD = "0123456789abcdef0123456789abcdef01234567"
SOURCE = "abcdef0123456789abcdef0123456789abcdef01"


def run(data):
    with tempfile.TemporaryDirectory(prefix="pkgpool-candidate-meta.") as directory:
        path = Path(directory) / "candidate.json"
        path.write_text(json.dumps(data), encoding="utf-8")
        return subprocess.run(
            [sys.executable, str(VALIDATOR), str(path),
             "--run-id", RUN_ID, "--head-sha", HEAD],
            capture_output=True, text=True, check=False,
        )


base = {
    "schema_version": 1,
    "kind": "candidate",
    "package_bases": "all",
    "resolved_package_bases": "bootc nymarea-keyring",
    "removed_package_bases": "retired-package",
    "source_commit": SOURCE,
    "head_sha": HEAD,
    "run_id": RUN_ID,
    "run_attempt": ATTEMPT,
}
valid = run(base)
if valid.returncode != 0:
    raise SystemExit("valid full-rebuild-plus-retirement metadata was rejected: " + valid.stderr)
if ("package_bases=all" not in valid.stdout or
        "resolved_package_bases=bootc nymarea-keyring" not in valid.stdout or
        "removed_package_bases=retired-package" not in valid.stdout or
        f"workflow_run_attempt={ATTEMPT}" not in valid.stdout):
    raise SystemExit("validated metadata outputs are incomplete")

invalid_cases = {
    "duplicate package base": {**base, "package_bases": "bootc bootc"},
    "duplicate resolved package base": {**base, "resolved_package_bases": "bootc bootc"},
    "mismatched resolved package list": {**base, "package_bases": "bootc", "resolved_package_bases": "other-package"},
    "resolved and removed overlap": {**base, "resolved_package_bases": "retired-package"},
    "overlapping update and retirement": {**base, "package_bases": "bootc", "removed_package_bases": "bootc"},
    "all mixed with explicit package": {**base, "package_bases": "all bootc"},
    "invalid package token": {**base, "package_bases": "bootc\n::warning::injected"},
    "invalid source SHA": {**base, "source_commit": "0" * 39},
    "wrong workflow run": {**base, "run_id": "99999"},
    "invalid producer attempt": {**base, "run_attempt": "attempt-two"},
    "non-string producer attempt": {**base, "run_attempt": 2},
    "zero producer attempt": {**base, "run_attempt": "0"},
    "empty selection": {**base, "package_bases": "", "removed_package_bases": ""},
    "unexpected metadata field": {**base, "extra": "not-allowed"},
}
for name, data in invalid_cases.items():
    result = run(data)
    if result.returncode == 0:
        raise SystemExit(f"candidate metadata validator accepted {name}")

print("Candidate metadata tests passed: schema, workflow binding, package syntax, duplicates, overlap, and full rebuild retirement semantics verified.")
