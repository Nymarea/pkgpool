# Development workflow

This guide is the operational entry point for human and AI contributors. Repository-wide rules are in [AGENTS.md](../AGENTS.md); contribution requirements are in [CONTRIBUTING.md](../CONTRIBUTING.md).

## 1. Bootstrap an Arch development host

For a fresh Arch Linux or pacman-based development host, clone the source once and run the setup helper:

```sh
git clone https://github.com/Nymarea/pkgpool.git
cd pkgpool
bash scripts/setup-dev.sh
```

The helper must be run as your normal user. It installs the same core validation dependencies used by CI through `sudo`: `base-devel`, `git`, `curl`, `namcap`, `shellcheck`, `actionlint`, `util-linux`, `gnupg`, `libarchive`, `jq`, `python`, `docker`, and `sudo`. It then invokes `scripts/check.sh` as your user; it does not elevate the entire test suite.

To run checks again without installing packages:

```sh
bash scripts/check.sh
```

The setup performs a normal `pacman -Syu` dependency installation via `sudo`. It does not configure Git identity, create signing keys, modify GitHub settings, access production secrets, compile bootc, build the full package set, or publish anything. Do not run the helper itself with `sudo`.

### Docker-dependent checks

The State-context regression uses a mocked Docker CLI and always runs. The real Build-Cache OCI round-trip test runs only when the Docker daemon is available. Start it explicitly when desired:

```sh
sudo systemctl start docker
bash scripts/check.sh
```

The helper does not enable Docker at boot or change group membership. If Docker is unavailable, the suite reports that the Cache OCI round-trip was skipped; all other checks still run. The suite prompts for `sudo` once and elevates only tests that must create the configured Ahriman UID/GID ownership, switch identities, or build a package as an unprivileged account. Ordinary static checks and metadata tests run as the invoking user. Ahriman profile validation in hosted CI uses the pinned Ahriman container image.

## 2. Prepare a clean branch

```sh
git switch main
git pull --ff-only origin main
git switch -c docs/describe-your-change
```

Use a task-specific prefix: `docs/`, `feat/`, `fix/`, `ci/`, `package/`, or `refactor/`. Never work directly on `main`.

## 3. Understand the affected subsystem

Read the relevant architecture and operational guide before editing:

- package sources: [package maintenance](package-maintenance.md);
- State and Cache: [Ahriman State](ahriman-state.md), [Build Cache](build-cache.md);
- CI and trust boundaries: [GitHub Actions](github-actions.md), [CI trust boundaries](security/ci-trust-boundaries.md);
- signing and client trust: [key management](key-management.md), [repository usage](repository-usage.md).

Search existing scripts and tests before introducing a helper. Prefer extending a generic helper over adding package-specific logic to shared infrastructure.

## 4. Shared repository configuration

`config/pkgpool.toml` is the source of truth for the selected repository name, architecture and Release tag; the exact supported target tuples; the Ahriman service UID/GID and supported image identities; the GitHub repository slug; the public key fingerprint and download URL; the Release URL derived from the configured GitHub repository slug and Release tag; and client-side pacman paths and signature policy. Python validators import the shared parser and policy checks in `scripts/pkgpool_config.py`; `scripts/pkgpool-config.py` is the scalar CLI for shell and workflow callers. Host-side Bash entrypoints use `scripts/lib/pkgpool-config.sh` and read the same TOML. Repository identity and GitHub slug are deliberately not environment-overridable. `PKGPOOL_TOML_CONFIG` selects an alternate TOML file only for controlled tests or explicit alternate configurations. Container-side signing helpers receive the already-validated repository identity from their caller. The standalone end-user installer is intentionally independent of the checkout and pins the public bootstrap values; `scripts/test-repository-installer.sh` verifies they remain synchronized with the TOML source of truth. Ahriman profile configuration remains under `config/ahriman/`, while its service identity is centralized in TOML. GitHub permissions, environments, and secrets remain in workflow definitions and GitHub settings.

## 5. CI trigger and runner-cost boundaries

The Stable build workflow watches `packages/**`, `config/ahriman/**`, `config/pkgpool.toml`, `oci/**`, and the critical `scripts/state/pull.sh` restore boundary. Changes to ordinary scripts (including package selection/build helpers), workflow definitions, tests, and documentation run lightweight validation only. The State restore path is a deliberate exception: it runs a restore/selection integration pass, but package builds still require unprocessed package-source changes or an explicit manual selection. The separate bootc validation workflow compiles bootc automatically only when `packages/bootc/` changes; its manual dispatch is available when a full bootc test is explicitly needed for other work. Keep these filters narrow, and update `scripts/test-workflow-security.sh` whenever their intended scope changes.

Do not trigger the full Stable build, Publish workflow, or bootc compilation for documentation-only or test-harness-only changes. Production signing is not part of local validation.

## 6. Run focused validation

The full local suite is:

```sh
bash scripts/check.sh
```

It performs shell syntax and ShellCheck checks, actionlint, configuration and installer regression tests, State/Cache safety and recovery tests, package metadata validation, signing-isolation and Release verification tests, and a small keyring package build/inspection. The mocked State-context test always runs; the real Cache OCI round-trip runs only when the daemon is available.

The build orchestrator normally reads package sources from `packages/`. `PKGPOOL_PACKAGES_DIR` is a controlled source-directory override used by synthetic package fixtures in lifecycle tests; the selected directory is canonicalized and mounted read-only into the Ahriman container.\n\nFor an individual shell script, use:

```sh
bash -n scripts/path/to-script.sh
shellcheck --severity=warning scripts/path/to-script.sh
```

For workflow edits, run actionlint. For PKGBUILD edits, run `makepkg --printsrcinfo` and `namcap` through package validation.

The local suite does not compile bootc or build every package. No production key is required and no Release is published.

## 7. Review and open a pull request

```sh
git diff --check
git status --short
git diff --stat
git diff
git push -u origin HEAD
gh pr create --base main
```

Before opening the PR, confirm the branch contains only intended changes, docs are synchronized, tests are listed honestly, no secrets/generated artifacts are present, and CI path filters include new tests or workflows.

Wait for validation. Inspect failures and the final PR diff. Fix failures in the same branch and wait for CI again. Merge only after all required checks pass and blocking findings are resolved. Prefer squash merge.

## 8. Protect main

The repository's `Protect main` ruleset is Active. It requires pull requests, the `Static validation` and `Validate Ahriman 2.24.0 profiles` checks, conversation resolution, and linear history; it blocks branch deletion and non-fast-forward updates. Zero required approvals are configured for this single-maintainer workflow. The current ruleset has strict/up-to-date status checks disabled. Squash and merge-commit methods are allowed; rebase is not allowed. The connected GitHub integration can read but cannot edit rulesets. If the policy changes, update this guide and `security/ci-trust-boundaries.md` together. See [CI trust boundaries](security/ci-trust-boundaries.md) for the audited configuration.
