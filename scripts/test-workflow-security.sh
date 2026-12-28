#!/usr/bin/env bash
# Assert repository-wide CI trust boundaries without depending on package names.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
readonly ROOT_DIR
python3 - "$ROOT_DIR/.github/workflows/build-stable.yml" "$ROOT_DIR/.github/workflows/initialize-ahriman.yml" <<'PY'
from pathlib import Path
import re
import sys

build_path, init_path = map(Path, sys.argv[1:])
build = build_path.read_text(encoding="utf-8")
initialize = init_path.read_text(encoding="utf-8")

def job_block(source: str, name: str) -> str:
    match = re.search(
        rf"^  {re.escape(name)}:\n(.*?)(?=^  [a-zA-Z0-9_-]+:\n|\Z)",
        source,
        re.MULTILINE | re.DOTALL,
    )
    if not match:
        raise SystemExit(f"missing workflow job: {name}")
    return match.group(0)

builder = job_block(build, "build-candidate")
stager = job_block(build, "stage-candidate")
publisher = job_block(build, "publish")
initializer = job_block(initialize, "initialize")

def require(condition: bool, message: str) -> None:
    if not condition:
        raise SystemExit(message)

require("if: github.ref == 'refs/heads/main'" in builder,
        "package build job must be restricted to main")
require(re.search(r"^      packages: read$", builder, re.MULTILINE) is not None,
        "package build job must have read-only GHCR permission")
require(re.search(r"^      packages: write$", builder, re.MULTILINE) is None,
        "package build job must never receive GHCR write permission")
require("actions/upload-artifact@v4" in builder,
        "package build output must cross the trust boundary as an artifact")
require("scripts/state/package-candidate-artifact.sh" in builder,
        "package build must use the shared candidate artifact packer")
require("if: github.ref == 'refs/heads/main'" in stager,
        "candidate staging must be restricted to main")
require("name: pkgpool-state" in stager and
        re.search(r"^      packages: write$", stager, re.MULTILINE) is not None,
        "candidate staging must use the protected pkgpool-state environment")
require("scripts/state/extract-candidate-artifact.sh" in stager and
        "scripts/state/publish.sh" in stager,
        "candidate staging must safely extract and publish the artifact")
require("scripts/build-repository.sh" not in stager and
        "package-add" not in stager,
        "candidate staging must never execute package build functions")
require("if: github.ref == 'refs/heads/main'" in publisher and
        "name: pkgpool-publish" in publisher,
        "Release publishing must be main-only and use pkgpool-publish")
require("PKGPOOL_RELEASE_SIGNING_KEY" in publisher and
        "${{ secrets.PKGPOOL_GPG_PRIVATE_KEY }}" not in publisher,
        "Release signing must use the protected environment secret")
require("if: github.ref == 'refs/heads/main'" in initializer and
        "name: pkgpool-state" in initializer,
        "State initialization must be main-only and use pkgpool-state")
require("docker system prune" not in initialize,
        "initialization must not destructively prune the runner Docker cache")
print("Workflow security regression test passed: build, staging, publishing, and initialization trust boundaries are enforced.")
PY
