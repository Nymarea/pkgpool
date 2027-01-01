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

- The current published target is declared in `config/pkgpool.toml` under `[repository]` and its exact `supported_targets` table. Keep the Nymarea-only `nymarea-stable/x86_64` target explicit there; do not imply Testing or aarch64 is published.
- Ahriman's version, immutable OCI image reference, and matching SHA-256 digest are centralized in `config/pkgpool.toml` under `[ahriman]`. Runtime scripts read them through `scripts/lib/pkgpool-config.sh`; the validation workflow loads the image reference directly from TOML for its Ahriman smoke tests. Never duplicate these values in workflow YAML or accept environment overrides, and never use a floating image tag.
- GHCR State and Cache repository names are centralized in `config/pkgpool.toml` under `[oci]`. Workflows load `oci.state_image` and `oci.cache_image`; scripts use the shared TOML accessors as defaults. Do not duplicate GHCR repository names in workflow YAML.
- Ahriman's official 2.24.0 container service identity is configured by `[ahriman].uid` and `[ahriman].gid` in `config/pkgpool.toml` (currently `643:643`). Keep all State ownership, restore, cache setup, and OCI image ownership derived from those settings. The selected UID/GID must match an exact `ahriman.supported_runtimes` tuple and the pinned image's actual service account; do not change only the numeric values. Routine service setup/config validation and repository bookkeeping must not use Docker `--privileged`. Only `package-add --now` may receive the Ahriman-documented `SYS_ADMIN` capability and `/sys/fs/cgroup` bind mount needed by devtools; never broaden this to other Ahriman commands or use full `--privileged`.
- Package sources live under `packages/<pkgbase>/`; directory name must match PKGBUILD `pkgbase`. Split outputs share one directory. Every selected package base is passed to Ahriman from the current local source tree; use Ahriman `package-add --no-changes` because the Git diff selector is authoritative. Preserve Ahriman's valid prebuilt-artifact reuse path: selected packages do not need to be rebuilt from source when a valid prebuilt artifact is already available.
- Repository State is authoritative; Build Cache is optional and disposable.
- Preserve the untrusted Build / trusted staging / signed Publish boundary. PKGBUILDs must never receive signing keys, Release-write permission, or GHCR write credentials.
- Preserve candidate artifact validation, run/attempt binding, State concurrency serialization, Release inventory and digest verification, and State promotion ordering.
- Build, trusted Publish, and initialization must share `pkgpool-ahriman-state` with `queue: max` and `cancel-in-progress: false`; do not revert to the default single-pending-run behavior.
- Package retirement is signaled by deleting `packages/<pkgbase>/PKGBUILD` in a reviewed PR. The build selector must distinguish this from ordinary source-file deletion, apply Ahriman `package-remove` only to the isolated candidate State, and publish through the unchanged trusted signing/verification boundary.
- The current bootc PKGBUILD disables default features and enables `install-to-disk`. SELinux is roadmap-only: do not add `libselinux`, `libsepol`, or enable SELinux features without an explicit architecture decision and system integration.
- Public keyring files may contain public keys only. Private signing material must never enter Git, OCI images, Cache, artifacts, Releases, logs, or PRs.

## GitHub Actions and secrets

- Build: `.github/workflows/build-stable.yml`; keep it credential-isolated with read-only GHCR access. The `package-add --now` container receives only the Ahriman-documented devtools capability/cgroup access, not full `--privileged` mode.
- Trusted publisher: `.github/workflows/publish-stable.yml`; reusable via `workflow_call` only from the successful main-only Build workflow, checks out the exact caller commit, and does not execute PKGBUILD build functions.
- Environments: `pkgpool-state` and `pkgpool-publish`, both restricted to `main`.
- Private signing secret: repository Actions secret `PKGPOOL_REPOSITORY_SIGNING_KEY`; the main-only Build workflow explicitly passes it to the trusted reusable publisher.
- Public signing fingerprint: `config/pkgpool.toml` at `[signing].public_key_fingerprint`; do not duplicate it in GitHub Actions variables.
- The trusted publisher receives `PKGPOOL_REPOSITORY_SIGNING_KEY` through the declared `workflow_call` secret and maps it to the internal `PKGPOOL_RELEASE_SIGNING_KEY` variable; never map it into the credential-isolated Build job.
- Never reintroduce the legacy repository-level `PKGPOOL_GPG_PRIVATE_KEY`.
- Never ask the user to paste a secret or private key into chat. Do not inspect or print secret values.
- Documentation-only changes must not trigger package builds. Never dispatch a full build or bootc compilation unless explicitly requested.

## Shared configuration

- `config/pkgpool.toml` is the source of truth for repository name, architecture, Release tag, the exact supported repository/architecture/Release-tag tuples, Ahriman UID/GID, GitHub repository slug, public signing-key fingerprint/URL, and pacman client trust settings. The selected identity must match one complete `repository.supported_targets` tuple; never recreate these constraints as literals in validators.
- Python validators and tools must import the shared parser/validator in `scripts/pkgpool_config.py`; `scripts/pkgpool-config.py` is the scalar CLI for shell callers. Host-side Bash entrypoints must use `scripts/lib/pkgpool-config.sh` for the same values. Repository name, architecture, Release tag, and GitHub repository slug are deliberately not environment-overridable; workflow environment values must not become a second source of truth. Workflows load shared values once and pass them through environment variables to their steps.
- The public first-install helper, `scripts/install-repository.sh`, is intentionally standalone: it must work after downloading that one file, without a Git checkout or repository-relative configuration. Its public fingerprint, key URL, repository name, and signature policy are pinned constants and must be regression-tested against `config/pkgpool.toml`.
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
- Keep local files referenced by `source` inside the package-base directory and reference them with paths relative to the PKGBUILD; nested paths such as `patches/fix.patch` are allowed.

### Documentation
- Use concise Markdown and copyable commands.
- Mark prerequisites and privileged actions.
- Keep examples consistent with real scripts and workflow configuration.
- Never include real secret values; use exact public variable names and clearly labeled placeholders.

## Validation and resource discipline

On a prepared Arch development host, run the shared local validation entry point:

```sh
bash scripts/check.sh
```

For a fresh Arch development host, `bash scripts/setup-dev.sh` installs the required validation toolchain and then invokes that same entry point. The Docker-dependent Cache OCI round-trip is skipped with an explicit message when the daemon is unavailable. Neither helper compiles bootc, runs the full package-build workflow, signs with the production key, nor publishes a Release.

The `validate.yml` workflow uses `scripts/check.sh` as its ordinary validation entry point and separately validates Ahriman profiles/OCI behavior with the pinned container image. Report exactly which checks ran. Never claim a package was built, installed, or published if only static validation ran.

## Communication

Report assumptions, tests, limitations, and required maintainer actions. Do not hide skipped tests, pending secrets, unavailable permissions, or failures.
