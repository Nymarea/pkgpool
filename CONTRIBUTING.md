# Contributing to pkgpool

Thanks for helping maintain Nymarea's package repository.

## Development workflow

All changes must be developed on a dedicated branch and submitted through a pull request to `main`. Do not commit directly to `main`, even for documentation-only changes.

For a fresh Arch development host, run the repository bootstrap and validation command:

```sh
git clone https://github.com/Nymarea/pkgpool.git
cd pkgpool
bash scripts/setup-dev.sh
```

For an already prepared environment, run `bash scripts/check.sh` directly. Docker-dependent OCI checks run when the daemon is available; start it explicitly with `sudo systemctl start docker` if needed.

1. Start from an up-to-date `main`.
2. Create a focused branch, for example `docs/update-install-guide`, `fix/state-validation`, `ci/harden-publisher`, or `package/update-bootc`.
3. Make a small, reviewable set of changes.
4. Run relevant local checks and inspect the complete diff.
5. Update documentation whenever behavior, configuration, supported packages, workflows, security boundaries, or user-facing commands change.
6. Open a pull request against `main`, explain motivation and impact, and list tests performed.
7. Wait for validation to pass; resolve review comments and re-check the final diff before merging.

Use a squash merge for focused PRs unless there is a specific reason to preserve individual commits. Never force-push shared branches, bypass failed checks, or merge with unresolved critical findings.

AI coding agents must follow [AGENTS.md](AGENTS.md). Specialized profiles are under `.github/agents/`.

## Package changes

- Keep one directory per PKGBUILD package base under `packages/`.
- The directory name must match the `pkgbase` emitted by `makepkg --printsrcinfo`.
- Keep split outputs in their one source directory.
- Do not commit package archives, repository databases, build output, Ahriman State, credentials, or private signing keys.
- Do not declare `arch=('any')` for packages containing architecture-dependent binaries or libraries.
- Retire a published package by deleting its `packages/<pkgbase>/PKGBUILD` in a reviewed PR. The main-branch workflow applies the Ahriman removal to an isolated candidate State and publishes it through the trusted signer. Removing only local source files does not retire a package.

## Release readiness

Before operating or announcing a package Release, follow the [release-readiness checklist](docs/release-readiness.md). It covers the protected signing preflight, State/Cache prerequisites, publication transaction, clean-client signature verification, and failure recovery. Do not treat passing PR validation as proof that a full package build or clean-client installation has succeeded.

## Validation

The local validation suite mirrors the ordinary CI checks:

```sh
bash scripts/check.sh
```

The PR workflow also validates Ahriman profiles and OCI contexts with the pinned Ahriman image. It does not publish packages or require the production signing key.

Validation does not build and install every package. The keyring package receives a small package build/inspection test; bootc compilation is isolated to its dedicated workflow and must not be started for unrelated changes. Avoid manually dispatching full package-build workflows for documentation or CI-only changes.

## Security and credentials

- Never ask for, print, commit, or upload private signing keys or access tokens.
- PKGBUILDs are executable Bash and must never receive signing credentials, Release write permission, or persistent publication credentials.
- Do not weaken GitHub Actions permissions, Environment restrictions, artifact validation, or signature policy without a documented security review.
- Preserve the Build / staging / Publish trust boundary; see [CI trust boundaries](docs/security/ci-trust-boundaries.md).

## Documentation

Documentation is part of the change, not a follow-up task. If a change affects a command, package behavior, supported target, configuration variable, GitHub Environment, workflow sequence, trust decision, recovery path, or repository layout, update the relevant documentation in the same PR. Do not document planned behavior as already implemented.

## Commit messages

Use short imperative subjects, for example `Add package source for example-tool`, `Update example-tool to 2.1.0`, or `Harden candidate artifact validation`.
