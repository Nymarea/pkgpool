# pkgpool

**pkgpool** is the source, build, signing, and publication pipeline for Nymarea's pacman-compatible package repository. It combines [Ahriman](https://github.com/arcan1s/ahriman), GitHub Actions, and GitHub Container Registry (GHCR) to build Arch packages and publish signed repository assets through GitHub Releases.

[![Validation](https://github.com/Nymarea/pkgpool/actions/workflows/validate.yml/badge.svg?branch=main)](https://github.com/Nymarea/pkgpool/actions/workflows/validate.yml)

> **Current target:** `nymarea-stable` · `x86_64` · Ahriman 2.24.0

## Overview

- PKGBUILDs and package-base sources live in one Git tree.
- Builds run on disposable GitHub-hosted runners; no personal VM or self-hosted runner is required.
- Ahriman Repository State is stored as a private GHCR image; its separate Build Cache is optional and disposable.
- Package execution is separated from signing and Release publication.
- Package archives and the pacman repository database are signed with a dedicated OpenPGP key.
- The `nymarea-keyring` package distributes public trust and revocation metadata.

The initial package set includes `bootc` and `nymarea-keyring`. The current bootc package deliberately disables SELinux support; SELinux remains a future integration item, not an enabled feature.

## Install the repository

The repository requires a one-time, out-of-band trust decision. Never skip fingerprint verification or weaken pacman's signature policy.

After verifying the Nymarea signing-key fingerprint through an independently trusted channel, use the installer:

```sh
git clone --depth 1 https://github.com/Nymarea/pkgpool.git
cd pkgpool
less scripts/install-repository.sh
sudo bash scripts/install-repository.sh
```

The installer verifies the downloaded public key against the expected full fingerprint, imports and locally trusts it, configures the strict `nymarea-stable` repository, and installs `nymarea-keyring`. It does not disable package or database signature verification.

Expected primary fingerprint:

```text
4A27CE5E2C48FEDD643E7C3F5700D60C23B28F76
```

Verify that value independently before running the installer. See [repository installation and use](docs/repository-usage.md) and [key management](docs/key-management.md) for the manual procedure, trust model, rotation, and troubleshooting.

Install packages normally:

```sh
sudo pacman -S <package-name>
```

## Build and publication model

1. Pull requests run validation without signing secrets or publication permissions.
2. A trusted push to `main` restores the authoritative Ahriman State and optional Build Cache.
3. PKGBUILDs execute in the isolated Build job after GHCR credentials are removed.
4. The Build job uploads a short-lived candidate artifact; it has read-only GHCR access and no signing key.
5. A trusted reusable publisher runs after the Build job in the same main-only workflow run, on separate ephemeral jobs/runners, and validates and stages the candidate.
6. The protected Publish job signs and verifies repository assets, uploads the Release, requires an exact match between Release and local asset inventories, verifies server-side SHA-256 digests, and only then promotes State. The shared concurrency lock remains held until this entire transaction finishes.

Repository State is authoritative. Build Cache is optional and disposable. GitHub Actions Cache is not used as persistent storage.

**Publication prerequisite:** the `pkgpool-state` and `pkgpool-publish` GitHub Environments must be configured, and `PKGPOOL_RELEASE_SIGNING_KEY` must be present in the latter. Until the signing key is available and migrated, do not trigger package-changing builds expecting a new Release. Documentation-only changes do not trigger package builds.

## Repository layout

```text
.github/agents/           Focused AI agent profiles
.github/workflows/        Validation, initialization, build and publication
config/                   Ahriman profiles and pacman client configuration
docs/                     Architecture, operations, security and contributor guides
oci/                      Repository State and optional Build Cache definitions
packages/                 One directory per PKGBUILD package base
scripts/                  Build, signing, State, installation and validation helpers
AGENTS.md                 Repository-wide instructions for AI coding agents
```

Package sources are not duplicated by channel or architecture. Split outputs stay together in their package-base directory. See [package maintenance](docs/package-maintenance.md).

## Documentation

- [Architecture and data lifecycle](docs/architecture.md)
- [Development workflow and local validation](docs/development.md)
- [Forking and deploying your own repository](docs/forking.md)
- [GitHub Actions setup and recovery](docs/github-actions.md)
- [Signing keys and keyring maintenance](docs/key-management.md)
- [Adding and maintaining packages](docs/package-maintenance.md)
- [Installing and using the pacman repository](docs/repository-usage.md)
- [Ahriman Repository State](docs/ahriman-state.md)
- [Optional Build Cache](docs/build-cache.md)
- [Contributing to pkgpool](CONTRIBUTING.md)
- [AI agent instructions](AGENTS.md)

## Credits

pkgpool uses **[Ahriman](https://github.com/arcan1s/ahriman)**, the Arch Linux repository manager maintained by [arcan1s](https://github.com/arcan1s). Ahriman provides repository management, package-build orchestration, signing integration, and publication-trigger functionality used by this project. The container image is pinned by digest in the workflows for reproducibility.

Ahriman is an independent upstream project. pkgpool is not an official Ahriman distribution and is not affiliated with or endorsed by its maintainer. See the [Ahriman source repository](https://github.com/arcan1s/ahriman) for its license, authorship, and upstream notices.

## License

Original pkgpool project files are licensed under **GNU General Public License v3 only (GPL-3.0-only)**; see [LICENSE](LICENSE). This does not relicense upstream software packaged here. Each package retains its own upstream license as declared in its PKGBUILD.
