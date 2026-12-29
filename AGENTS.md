# Instructions for AI coding agents

These rules apply to every AI agent and automated contributor. Read this file before changing the repository. Nested instructions may add detail but must not weaken these security requirements.

## Project

`Nymarea/pkgpool` maintains Nymarea's Arch Linux pacman repository. It uses Ahriman, GitHub Actions, and GHCR to build package bases, preserve Repository State, sign package archives and repository metadata, and publish GitHub Release assets. Changes can affect package integrity, client trust, CI permissions, or repository consistency.

## Mandatory Git workflow

- Never commit or push directly to `main`.
- Start from the latest `main`; create a dedicated branch for every task.
- Use prefixes such as `docs/`, `feat/`, `fix/`, `ci/`, `package/`, or `refactor/`.
- Keep changes cohesive and commits reviewable.
- Run relevant tests and inspect the complete diff for secrets, generated files, unrelated edits, and stale docs.
- Open a PR targeting `main`; explain intent, design, security/operational impact, and tests.
- Wait for CI. Investigate failures; never bypass or misrepresent them.
- Re-read the final diff and confirm the checked PR head before merging. Prefer squash merge.
- Merge only after required checks pass and blocking findings are resolved. If permissions or settings prevent safe merge, leave the PR open and report what remains.
- Never force-push `main`, rewrite shared history, or delete another contributor's branch.

## Documentation must track implementation

Update affected documentation in the same branch and PR whenever code, configuration, package metadata, workflows, supported targets, environment variables, secrets, trust policy, or operator procedures change. Consider README, architecture, GitHub Actions, key management, CI trust boundaries, package maintenance, repository usage, CONTRIBUTING, and this file. Remove obsolete instructions rather than appending contradictory alternatives. Do not describe planned behavior as implemented.

## Architecture and invariants

- Current target: `nymarea-stable`, `x86_64`; do not imply Testing or aarch64 is published.
- Ahriman is pinned at 2.24.0 and its official container image is pinned by digest in workflows. Do not use a floating tag.
- Package sources live under `packages/<pkgbase>/`; directory name must match PKGBUILD `pkgbase`. Split outputs share one directory.
- Repository State is authoritative; Build Cache is optional and disposable.
- Preserve the untrusted Build / trusted staging / signed Publish boundary. PKGBUILDs must never receive signing keys, Release-write permission, or GHCR write credentials.
- Preserve candidate artifact validation, run/attempt binding, State concurrency serialization, Release inventory and digest verification, and State promotion ordering.
- Build, trusted Publish, and initialization must share `pkgpool-ahriman-state` with `queue: max` and `cancel-in-progress: false`; do not revert to the default single-pending-run behavior.
- Package deletion is not an ordinary source change. Do not remove a package without a reviewed retirement process.
- The current bootc PKGBUILD disables default features and enables `install-to-disk`. SELinux is roadmap-only: do not add `libselinux`, `libsepol`, or enable SELinux features without an explicit architecture decision and system integration.
- Public keyring files may contain public keys only. Private signing material must never enter Git, OCI images, Cache, artifacts, Releases, logs, or PRs.

## GitHub Actions and secrets

- Build: `.github/workflows/build-stable.yml`; keep it unprivileged with read-only GHCR access.
- Trusted publisher: `.github/workflows/publish-stable.yml`; reusable via `workflow_call` only from the successful main-only Build workflow, checks out the exact caller commit, and does not execute PKGBUILD build functions.
- Environments: `pkgpool-state` and `pkgpool-publish`, both restricted to `main`.
- Private signing secret: `PKGPOOL_RELEASE_SIGNING_KEY`, scoped to `pkgpool-publish`.
- Public fingerprint variable: `PKGPOOL_GPG_KEY`.
- The trusted publisher consumes the environment-scoped private key through `PKGPOOL_RELEASE_SIGNING_KEY`; do not reintroduce the legacy `PKGPOOL_GPG_PRIVATE_KEY` runtime variable or repository secret.
- Never reintroduce the legacy repository-level `PKGPOOL_GPG_PRIVATE_KEY`.
- Never ask the user to paste a secret or private key into chat. Do not inspect or print secret values.
- Documentation-only changes must not trigger package builds. Never dispatch a full build or bootc compilation unless explicitly requested.

## Shared configuration

- `config/pkgpool.toml` is the source of truth for repository name, architecture, Release tag, GitHub repository slug, public signing-key fingerprint/URL, and pacman client trust settings.
- Python scripts must read it through `scripts/pkgpool-config.py`; host-side Bash entrypoints must use `scripts/lib/pkgpool-config.sh`. Workflows load shared values once and pass them through environment variables to their steps.
- Container-side signing and verification helpers intentionally consume explicit environment values supplied by the trusted caller; do not make those helpers depend on repository checkout paths.
- GitHub workflow permissions, Environments, and secrets remain explicit workflow/account configuration, not TOML values.

## Coding standards

### Shell
- Use Bash and start scripts with `set -Eeuo pipefail` unless documented otherwise.
- Quote expansions and paths; use arrays for argument lists.
- Validate commands, inputs, paths, and environment before destructive operations.
- Use temporary directories with cleanup traps. Prefer fail-closed behavior for signing, trust, State, artifacts, and Releases.
- Keep shared helpers modular and package-agnostic.
- Run `bash -n` and ShellCheck on changed scripts.

### PKGBUILDs
- Follow Arch packaging conventions and pin source checksums.
- Declare runtime, build, and check dependencies accurately.
- Never add credentials or tokenized URLs.
- Increment `pkgrel` for packaging-only changes; reset appropriately when `pkgver` changes.
- Keep local files referenced by `source` beside the PKGBUILD.

### Documentation
- Use concise Markdown and copyable commands.
- Mark prerequisites and privileged actions.
- Keep examples consistent with real scripts and workflow configuration.
- Never include real secret values; use exact public variable names and clearly labeled placeholders.

## Validation and resource discipline

Run the smallest useful checks first. Documentation-only changes must not start a package build.

Common Arch checks:

```sh
find scripts -type f -name '*.sh' -print0 | xargs -0 -n1 bash -n
python scripts/test-pkgpool-config.py
bash scripts/test-pkgpool-runtime-config.sh
bash scripts/test-repository-installer.sh
bash scripts/test-ahriman-profiles.sh
bash scripts/test-workflow-security.sh
bash scripts/state/test-candidate-artifact.sh
bash scripts/validate-packages.sh
```

The `validate.yml` workflow is the authoritative PR CI. Report exactly which checks ran. Never claim a package was built, installed, or published if only static validation ran.

## Communication

Report assumptions, tests, limitations, and required maintainer actions. Do not hide skipped tests, pending secrets, unavailable permissions, or failures.
