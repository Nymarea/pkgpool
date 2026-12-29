#!/usr/bin/env bash
# Assert repository-wide CI trust boundaries and resource-aware trigger isolation.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
readonly ROOT_DIR
python3 - "$ROOT_DIR/.github/workflows/build-stable.yml" \
  "$ROOT_DIR/.github/workflows/publish-stable.yml" \
  "$ROOT_DIR/.github/workflows/initialize-ahriman.yml" \
  "$ROOT_DIR/scripts/publish-repository.sh" \
  "$ROOT_DIR/.github/workflows/validate.yml" \
  "$ROOT_DIR/.github/workflows/validate-bootc.yml" \
  "$ROOT_DIR/scripts/state/publish.sh" <<'PY'
from pathlib import Path
import re
import sys

(
    build_path,
    publisher_path,
    init_path,
    publish_script_path,
    validation_path,
    bootc_validation_path,
    state_publish_path,
) = map(Path, sys.argv[1:])
build = build_path.read_text(encoding="utf-8")
publisher_workflow = publisher_path.read_text(encoding="utf-8")
initialize = init_path.read_text(encoding="utf-8")
publish_script = publish_script_path.read_text(encoding="utf-8")
validation = validation_path.read_text(encoding="utf-8")
bootc_validation = bootc_validation_path.read_text(encoding="utf-8")
state_publish = state_publish_path.read_text(encoding="utf-8")


def job_block(source: str, name: str) -> str:
    match = re.search(
        rf"^  {re.escape(name)}:\n(.*?)(?=^  [a-zA-Z0-9_-]+:\n|\Z)",
        source,
        re.MULTILINE | re.DOTALL,
    )
    if not match:
        raise SystemExit(f"missing workflow job: {name}")
    return match.group(0)


def section(source: str, start: str, end: str) -> str:
    match = re.search(
        rf"^  {re.escape(start)}:\n(.*?)(?=^  {re.escape(end)}:)",
        source,
        re.MULTILINE | re.DOTALL,
    )
    if not match:
        raise SystemExit(f"missing workflow section: {start}")
    return match.group(0)


builder = job_block(build, "build-candidate")
stager = job_block(publisher_workflow, "stage-candidate")
publisher = job_block(publisher_workflow, "publish")
initializer = job_block(initialize, "initialize")


def require(condition: bool, message: str) -> None:
    if not condition:
        raise SystemExit(message)


require("if: github.ref == 'refs/heads/main'" in builder,
        "package build job must be restricted to main")
require("repository.name" in builder and "repository.architecture" in builder and
        "repository.release_tag" in builder,
        "build workflow must load repository identity from central configuration")
require("repository.name" in stager and "repository.architecture" in stager and
        "repository.release_tag" in stager and
        "repository.name" in publisher and "repository.architecture" in publisher and
        "repository.release_tag" in publisher,
        "publisher jobs must load repository identity from central configuration")
require("repository.name" in initializer and "repository.architecture" in initializer and
        "repository.release_tag" in initializer,
        "initialization workflow must load repository identity from central configuration")
require(re.search(r"^      packages: read$", builder, re.MULTILINE) is not None,
        "package build job must have read-only GHCR permission")
require(re.search(r"^      packages: write$", builder, re.MULTILINE) is None,
        "package build job must never receive GHCR write permission")
require("actions/upload-artifact@v4" in builder and
        "scripts/state/package-candidate-artifact.sh" in builder and
        "candidate.json" in builder,
        "package build must upload only a data artifact and run metadata")
require("workflow_run:" in publisher_workflow and
        "branches:\n      - main" in publisher_workflow and
        "Build Stable x86_64 repository" in publisher_workflow,
        "privileged publisher must be triggered only by main build runs")
require("group: pkgpool-ahriman-state" in build and
        "group: pkgpool-ahriman-state" in publisher_workflow and
        "group: pkgpool-ahriman-state" in initialize,
        "build, publish, and initialization must share one State concurrency lock")
require(re.search(r"^  queue: max$", build, re.MULTILINE) is not None and
        re.search(r"^  queue: max$", publisher_workflow, re.MULTILINE) is not None and
        re.search(r"^  queue: max$", initialize, re.MULTILINE) is not None and
        "cancel-in-progress: false" in build and
        "cancel-in-progress: false" in publisher_workflow and
        "cancel-in-progress: false" in initialize,
        "State workflows must queue pending runs instead of replacing them")
require("github.event.workflow_run.head_branch == 'main'" in stager and
        "github.event.workflow_run.conclusion == 'success'" in stager,
        "candidate staging must accept only successful main build runs")
require("name: pkgpool-state" in stager and
        re.search(r"^      packages: write$", stager, re.MULTILINE) is not None,
        "candidate staging must use the protected pkgpool-state environment")
require("scripts/state/extract-candidate-artifact.sh" in stager and
        "scripts/state/publish.sh" in stager and
        "scripts/build-repository.sh" not in stager and
        "package-add" not in stager,
        "trusted staging must safely extract artifacts without executing package builds")
require("name: pkgpool-publish" in publisher and
        "PKGPOOL_RELEASE_SIGNING_KEY" in publisher and
        "${{ secrets.PKGPOOL_GPG_PRIVATE_KEY }}" not in publisher,
        "Release publishing must use the protected environment signing secret")
require("PKGPOOL_RELEASE_SIGNING_KEY" in publish_script and
        "PKGPOOL_GPG_PRIVATE_KEY" not in publish_script,
        "publisher script must consume only the environment-scoped signing variable")
require('readonly GNUPGHOME_DIR="$PKGPOOL_STATE_DIR/.gnupg"' not in publish_script and
        'mktemp -d "${RUNNER_TEMP:-/tmp}/pkgpool-gnupg.' in publish_script and
        '! -e "$PKGPOOL_STATE_DIR/.gnupg"' in publish_script,
        "temporary GnuPG home must be created outside State and State symlinks must be rejected")
require('! -e "$PKGPOOL_STATE_DIR/.gnupg"' in state_publish,
        "State snapshot publisher must reject any GnuPG home inside authoritative State")
require("ref: main" in publisher,
        "privileged publisher must check out trusted main source")
require("if: github.ref == 'refs/heads/main'" in initializer and
        "name: pkgpool-state" in initializer,
        "State initialization must be main-only and use pkgpool-state")
require("docker system prune" not in initialize,
        "initialization must not destructively prune the runner Docker cache")

# Keep expensive workflows narrowly scoped. Documentation and ordinary
# maintenance tests belong to validation, never to package or bootc builds.
build_push = section(build, "push", "workflow_dispatch")
require('"packages/**"' in build_push and
        '"config/ahriman/**"' in build_push and
        '"oci/**"' in build_push and
        '"scripts/build-repository.sh"' in build_push and
        '"scripts/select-package-bases.sh"' in build_push,
        "Stable build trigger must retain all build-affecting paths")
require('"docs/**"' not in build_push and
        '"README.md"' not in build_push and
        '"scripts/**"' not in build_push,
        "documentation and broad script changes must not trigger the Stable build")
require('"docs/**"' in validation,
        "documentation changes must still receive ordinary CI validation")

bootc_pull_request = section(bootc_validation, "pull_request", "push")
bootc_push = section(bootc_validation, "push", "workflow_dispatch")
require(bootc_pull_request.count('"packages/bootc/**"') == 1 and
        bootc_push.count('"packages/bootc/**"') == 1,
        "automatic bootc compilation must be limited to bootc package changes")
require('"docs/**"' not in bootc_validation and
        '"scripts/**"' not in bootc_validation and
        "workflow_dispatch:" in bootc_validation,
        "bootc compilation must stay opt-in for non-package maintenance work")

print("Workflow regression test passed: trust boundaries and resource-aware trigger isolation are enforced.")
PY
