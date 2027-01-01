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
  "$ROOT_DIR/scripts/check.sh" \
  "$ROOT_DIR/.github/workflows/validate-bootc.yml" \
  "$ROOT_DIR/scripts/state/publish.sh" \
  "$ROOT_DIR/scripts/verify-release.sh" \
  "$ROOT_DIR/scripts/setup-ahriman.sh" \
  "$ROOT_DIR/scripts/restore-or-initialize-state.sh" \
  "$ROOT_DIR/scripts/setup-dev.sh" \
  "$ROOT_DIR/scripts/build-repository.sh" \
  "$ROOT_DIR/config/ahriman/pkgpool-publish.ini.example" <<'PY'
from pathlib import Path
import re
import sys

(
    build_path,
    publisher_path,
    init_path,
    publish_script_path,
    validation_path,
    check_script_path,
    bootc_validation_path,
    state_publish_path,
    release_verify_path,
    setup_ahriman_path,
    restore_or_initialize_path,
    setup_dev_path,
    build_script_path,
    publish_profile_path,
) = map(Path, sys.argv[1:])
build = build_path.read_text(encoding="utf-8")
publisher_workflow = publisher_path.read_text(encoding="utf-8")
initialize = init_path.read_text(encoding="utf-8")
publish_script = publish_script_path.read_text(encoding="utf-8")
validation = validation_path.read_text(encoding="utf-8")
check_script = check_script_path.read_text(encoding="utf-8")
bootc_validation = bootc_validation_path.read_text(encoding="utf-8")
state_publish = state_publish_path.read_text(encoding="utf-8")
state_dockerfile = (build_script_path.resolve().parents[1] / "oci/pkgpool-state/Dockerfile").read_text(encoding="utf-8")
cache_publish_script = (build_script_path.resolve().parents[1] / "scripts/state/publish-cache.sh").read_text(encoding="utf-8")
release_verify = release_verify_path.read_text(encoding="utf-8")
setup_ahriman = setup_ahriman_path.read_text(encoding="utf-8")
restore_or_initialize = restore_or_initialize_path.read_text(encoding="utf-8")
setup_dev = setup_dev_path.read_text(encoding="utf-8")
build_script = build_script_path.read_text(encoding="utf-8")
publish_profile = publish_profile_path.read_text(encoding="utf-8")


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
caller_publisher = job_block(build, "publish")
stager = job_block(publisher_workflow, "stage-candidate")
publisher = job_block(publisher_workflow, "publish")
initializer = job_block(initialize, "initialize")
preflight = job_block(publisher_workflow, "signing-preflight")


def require(condition: bool, message: str) -> None:
    if not condition:
        raise SystemExit(message)


require("if: github.ref == 'refs/heads/main'" in builder,
        "package build job must be restricted to main")
require("repository.name" in builder and "repository.architecture" in builder and
        "repository.release_tag" in builder and "oci.state_image" in builder and "oci.cache_image" in builder,
        "build workflow must load repository and OCI image identity from central configuration")
require("repository.name" in stager and "repository.architecture" in stager and
        "repository.release_tag" in stager and "oci.state_image" in stager and "oci.cache_image" in stager and
        "repository.name" in publisher and "repository.architecture" in publisher and
        "repository.release_tag" in publisher and "oci.state_image" in publisher and "oci.cache_image" in publisher,
        "publisher jobs must load repository identity from central configuration")
require("repository.name" in initializer and "repository.architecture" in initializer and
        "repository.release_tag" in initializer and "oci.state_image" in initializer,
        "initialization workflow must load repository identity from central configuration")
require("ghcr.io/nymarea/pkgpool-state" not in build and
        "ghcr.io/nymarea/pkgpool-build-cache" not in build and
        "ghcr.io/nymarea/pkgpool-state" not in publisher_workflow and
        "ghcr.io/nymarea/pkgpool-build-cache" not in publisher_workflow and
        "ghcr.io/nymarea/pkgpool-state" not in initialize,
        "workflow YAML must not duplicate GHCR image repository names from config/pkgpool.toml")
require(re.search(r"^      packages: read$", builder, re.MULTILINE) is not None,
        "package build job must have read-only GHCR permission")
require(re.search(r"^      packages: write$", builder, re.MULTILINE) is None,
        "package build job must never receive GHCR write permission")
checkout_pin = "actions/checkout@08c6903cd8c0fde910a37f88322edcfb5dd907a"
upload_pin = "actions/upload-artifact@b7c566a772e6b6bfb58ed0dc250532a479d7789f"
download_pin = "actions/download-artifact@018cc2cf5baa6db3ef3c5f8a56943fffe632ef53"
for workflow_name, workflow_text in (
    ("Build", builder),
    ("Publish", publisher_workflow),
    ("Initialize", initialize),
    ("Validate", validation),
    ("bootc validation", bootc_validation),
):
    require(checkout_pin in workflow_text,
            f"{workflow_name} workflow must pin actions/checkout to a reviewed commit")
    require(not re.search(r"uses:\s*actions/(?:checkout|upload-artifact|download-artifact)@v", workflow_text),
            f"{workflow_name} workflow must not use floating third-party Action tags")
require(upload_pin in builder and download_pin in publisher_workflow,
        "artifact Actions must use reviewed full commit SHAs")
arch_image = "archlinux/archlinux@sha256:20faa2c296e825bdef504ae099e133661d6f0d52b05202f9461e2f354045fdbf"
require(arch_image in validation and arch_image in bootc_validation,
        "Arch validation jobs must use the reviewed immutable container image digest")

require("actions/upload-artifact@b7c566a772e6b6bfb58ed0dc250532a479d7789f" in builder and
        "scripts/state/package-candidate-artifact.sh" in builder and
        "candidate.json" in builder and
        "overwrite: true" in builder and
        "pkgpool-candidate-${{ github.run_id }}" in builder,
        "package build must upload only a data artifact and run metadata")
require("workflow_call:" in publisher_workflow and "workflow_run:" not in publisher_workflow,
        "trusted publisher must be a reusable workflow, not an independently queued workflow_run")
require("uses: ./.github/workflows/publish-stable.yml" in caller_publisher and
        "needs: build-candidate" in caller_publisher and
        "github.ref == 'refs/heads/main'" in caller_publisher,
        "main Build workflow must call the trusted publisher only after its Build job")
require(re.search(r"^      actions: read$", caller_publisher, re.MULTILINE) is not None and
        re.search(r"^      contents: write$", caller_publisher, re.MULTILINE) is not None and
        re.search(r"^      packages: write$", caller_publisher, re.MULTILINE) is not None,
        "reusable publisher caller must grant only its required permissions")
require("group: pkgpool-ahriman-state" in build and
        "group: pkgpool-ahriman-state" in initialize and
        "concurrency:" not in publisher_workflow,
        "the caller Build run must hold the shared State lock through the reusable publisher")
require(re.search(r"^  queue: max$", build, re.MULTILINE) is not None and
        re.search(r"^  queue: max$", initialize, re.MULTILINE) is not None and
        "cancel-in-progress: false" in build and
        "cancel-in-progress: false" in initialize,
        "State writer workflows must queue pending runs instead of replacing them")
require("scripts/check.sh" in validation and
        'unexpected key "queue" for "concurrency" section' in check_script,
        "the shared validation entry point must own the narrowly scoped actionlint concurrency.queue suppression")

require('ARG AHRIMAN_UID' in state_dockerfile and 'ARG AHRIMAN_GID' in state_dockerfile and
        'COPY --chown=${AHRIMAN_UID}:${AHRIMAN_GID}' in state_dockerfile and
        '--build-arg "AHRIMAN_UID=$AHRIMAN_UID"' in state_publish and
        '--build-arg "AHRIMAN_GID=$AHRIMAN_GID"' in state_publish and
        "ARG PKGPOOL_SOURCE_REPOSITORY" in state_dockerfile and
        "pkgpool_github_repository" in state_publish and
        '--build-arg "PKGPOOL_SOURCE_REPOSITORY=$PKGPOOL_GITHUB_REPOSITORY"' in state_publish and
        "pkgpool_github_repository" in cache_publish_script and
        "https://github.com/$PKGPOOL_GITHUB_REPOSITORY" in cache_publish_script,
        "State OCI layer ownership must be passed from central Ahriman UID/GID settings")
require("--privileged" not in build_script and
        "run_ahriman routine service-config-validate" in build_script and
        "run_ahriman routine package-remove" in build_script and
        "run_ahriman build package-add" in build_script and
        "--cap-add=SYS_ADMIN" in build_script and
        "/sys/fs/cgroup" in build_script,
        "only Ahriman package-add may receive the documented devtools capability and cgroup mount; full privileged mode is forbidden")
require("--privileged" not in validation and "service-setup --build-as-user ahriman" in validation,
        "Ahriman setup validation must use the image's service account without privileged container mode")
require("--privileged" not in setup_ahriman and setup_ahriman.count("docker run --rm --init") == 2 and
        "pkgpool_ahriman_uid" in setup_ahriman and "pkgpool_ahriman_gid" in setup_ahriman and
        "service-setup --build-as-user ahriman" in setup_ahriman,
        "first-time Ahriman initialization must use its service account without privileged container mode")
require("run_privileged()" in check_script and "sudo -v" in check_script and
        "run_privileged bash scripts/state/test-state-context.sh" in check_script and
        "run_privileged bash scripts/state/test-candidate-artifact.sh" in check_script and
        "run_privileged bash scripts/state/test-package-signing.sh" in check_script and
        "run_privileged bash scripts/test-keyring-package.sh" in check_script,
        "the local suite must elevate only tests that require privileged ownership or unprivileged package builds")
require('exec sudo -- bash "$0"' not in setup_dev and "sudo pacman -Syu" in setup_dev and
        "scripts/check.sh" in setup_dev,
        "development setup must install packages with sudo but run the validation suite as the invoking user")
require("if: github.ref == 'refs/heads/main'" in stager and
        "pkgpool-candidate-${{ github.run_id }}" in stager and
        "candidate-${{ github.run_id }}" in stager and
        "producer_run_attempt" in stager and
        "needs.stage-candidate.outputs.producer_run_attempt" in publisher and
        "snapshot-${{ github.run_id }}" in publisher and
        "github.event.workflow_run" not in publisher_workflow,
        "candidate staging and publishing must use run-stable identities and retain the producer attempt")
require("actions/download-artifact@018cc2cf5baa6db3ef3c5f8a56943fffe632ef53" in stager and
        "github-token:" not in stager and "run-id:" not in stager and
        "--run-attempt" not in stager,
        "reusable publisher must download the candidate from its own workflow run")
require("name: pkgpool-state" in stager and
        re.search(r"^      packages: write$", stager, re.MULTILINE) is not None,
        "candidate staging must use the protected pkgpool-state environment")
require("scripts/state/extract-candidate-artifact.sh" in stager and
        "scripts/state/publish.sh" in stager and
        "scripts/build-repository.sh" not in stager and
        "package-add" not in stager,
        "trusted staging must safely extract artifacts without executing package builds")
require("name: pkgpool-publish" in preflight and
        "PKGPOOL_REPOSITORY_SIGNING_KEY" in preflight and
        "BEGIN PGP PRIVATE KEY BLOCK" in preflight and
        "signing.public_key_fingerprint" in preflight and
        "gpg --homedir" in preflight and
        "secret_fingerprint" in preflight and
        "--pinentry-mode error" in preflight and
        "--detach-sign" in preflight,
        "signing preflight must validate the explicitly passed Actions secret and central fingerprint before staging")
require("needs: signing-preflight" in stager and
        "name: pkgpool-publish" in publisher and
        "PKGPOOL_REPOSITORY_SIGNING_KEY" in publisher and
        "${{ secrets.PKGPOOL_GPG_PRIVATE_KEY }}" not in publisher,
        "candidate staging must wait for preflight and Release publishing must use the explicitly passed Actions signing secret")
require("github.repository" in validation and
        "PKGPOOL_GITHUB_OWNER" in validation and
        "PKGPOOL_GITHUB_REPOSITORY_NAME" in validation and
        '--env "PKGPOOL_GITHUB_OWNER=$PKGPOOL_GITHUB_OWNER"' in validation and
        '--env "PKGPOOL_GITHUB_REPOSITORY_NAME=$PKGPOOL_GITHUB_REPOSITORY_NAME"' in validation and
        '--env "PKGPOOL_GITHUB_USERNAME=$PKGPOOL_GITHUB_USERNAME"' in validation and
        "PKGPOOL_GITHUB_USERNAME" in publish_script and
        "pkgpool_github_owner" in publish_script and
        "pkgpool_github_repository_name" in publish_script and
        "owner = $PKGPOOL_GITHUB_OWNER" in publish_profile and
        "repository = $PKGPOOL_GITHUB_REPOSITORY_NAME" in publish_profile and
        "username = $PKGPOOL_GITHUB_USERNAME" in publish_profile and
        "owner = Nymarea" not in publish_profile and
        "repository = pkgpool" not in publish_profile,
        "Ahriman GitHub upload target must be derived from the central github.repository setting")
require("vars.PKGPOOL_GPG_KEY" not in publisher_workflow and
        "pkgpool_config_value signing.public_key_fingerprint" in publish_script,
        "the signing fingerprint must come from central config, not a duplicated Actions variable")
require("PKGPOOL_RELEASE_SIGNING_KEY" in publish_script and
        "PKGPOOL_GPG_PRIVATE_KEY" not in publish_script,
        "publisher script must consume only the internal signing variable supplied by the trusted workflow")
require("unexpected=()" in release_verify and
        "assets absent from the candidate State" in release_verify,
        "Release verification must reject assets absent from the candidate State")
require('readonly GNUPGHOME_DIR="$PKGPOOL_STATE_DIR/.gnupg"' not in publish_script and
        'mktemp -d "${RUNNER_TEMP:-/tmp}/pkgpool-gnupg.' in publish_script and
        '! -e "$PKGPOOL_STATE_DIR/.gnupg"' in publish_script,
        "temporary GnuPG home must be created outside State and State symlinks must be rejected")
require('! -e "$PKGPOOL_STATE_DIR/.gnupg"' in state_publish,
        "State snapshot publisher must reject any GnuPG home inside authoritative State")
require("ref: ${{ github.sha }}" in stager and
        "ref: ${{ github.sha }}" in publisher,
        "publisher jobs must check out the exact trusted caller commit")
require("if: github.ref == 'refs/heads/main'" in initializer and
        "name: pkgpool-state" in initializer,
        "State initialization must be main-only and use pkgpool-state")
require("git -C \"$ROOT_DIR\" rev-parse --verify 'HEAD^{commit}'" in setup_ahriman and
        "export PKGPOOL_SOURCE_COMMIT" in setup_ahriman and
        "0000000000000000000000000000000000000000" not in setup_ahriman and
        "0000000000000000000000000000000000000000" not in restore_or_initialize,
        "initial State must record the real checked-out Git commit, never a zero placeholder")
require("docker system prune" not in initialize,
        "initialization must not destructively prune the runner Docker cache")

# Keep expensive workflows narrowly scoped. Documentation and ordinary
# maintenance tests belong to validation, never to package or bootc builds.
build_push = section(build, "push", "workflow_dispatch")
require('"packages/**"' in build_push and
        '"config/ahriman/pkgpool-build.ini.example"' in build_push and
        '"config/ahriman/**"' not in build_push and
        '"oci/**"' in build_push and
        '"config/pkgpool.toml"' in build_push and
        '"scripts/state/pull.sh"' in build_push,
        "Stable build trigger must include build-profile changes but exclude publish-only Ahriman profile changes")
require('"docs/**"' not in build_push and
        '"README.md"' not in build_push and
        '"scripts/**"' not in build_push and
        '"scripts/build-repository.sh"' not in build_push and
        '"scripts/select-package-bases.sh"' not in build_push and
        '"scripts/state/**"' not in build_push,
        "documentation and broad script changes must not trigger the Stable build")
require('"docs/**"' in validation,
        "documentation changes must still receive ordinary CI validation")
require('Exercise Ahriman native repository signing without upload' in validation and
        'repo-sign' in validation and
        '$PKGPOOL_REPOSITORY.db.tar.gz.sig' in validation and
        'docker run --rm --init --user "$AHRIMAN_UID:$AHRIMAN_GID"' in validation and
        '--entrypoint gpg' in validation and
        '--verify \\' in validation and
        'repository/$PKGPOOL_REPOSITORY/$PKGPOOL_ARCHITECTURE/$PKGPOOL_REPOSITORY.db.tar.gz' in validation,
        "validation must cryptographically verify Ahriman's native repository signature without publishing")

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

# Release cleanup is constrained to known pacman assets and runs between upload and verification.
workflow="$ROOT_DIR/.github/workflows/publish-stable.yml"
upload_line="$(grep -nF 'bash scripts/publish-repository.sh' "$workflow" | cut -d: -f1)"
reconcile_line="$(grep -nF 'bash scripts/reconcile-release-assets.sh' "$workflow" | cut -d: -f1)"
verify_line="$(grep -nF 'bash scripts/verify-release.sh' "$workflow" | cut -d: -f1)"
[[ -n "$upload_line" && -n "$reconcile_line" && -n "$verify_line" ]]
(( upload_line < reconcile_line && reconcile_line < verify_line ))
grep -Fq 'gh api --method DELETE' "$ROOT_DIR/scripts/reconcile-release-assets.sh"
grep -Fq 'is_pacman_asset' "$ROOT_DIR/scripts/reconcile-release-assets.sh"
