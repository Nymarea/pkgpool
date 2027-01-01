# pkgpool

**pkgpool** is the source, build, signing, and publication pipeline for Nymarea's pacman-compatible package repository. It combines [Ahriman](https://github.com/arcan1s/ahriman), GitHub Actions, and GitHub Container Registry (GHCR) to build Arch packages and publish signed repository assets through GitHub Releases.

[![Validation](https://github.com/Nymarea/pkgpool/actions/workflows/validate.yml/badge.svg?branch=main)](https://github.com/Nymarea/pkgpool/actions/workflows/validate.yml)

> **Current target:** `nymarea-stable` · `x86_64` · pinned Ahriman runtime (see `[ahriman]` in `config/pkgpool.toml`)

## What it provides

- One source tree for package bases and their PKGBUILDs; split outputs remain together.
- Automatic package-base selection for additions, updates, and reviewed retirements.
- Reproducible, digest-pinned Ahriman execution on disposable GitHub-hosted runners.
- Authoritative Ahriman Repository State in a private GHCR image, with an optional disposable Build Cache.
- A strict separation between untrusted package builds, trusted candidate staging, and signed publication.
- OpenPGP signatures for package archives and repository metadata, with Release inventory and digest verification before State promotion.
- A public `nymarea-keyring` package for client trust and revocation metadata.
- Focused validation and recovery scripts for State, Cache, signatures, package metadata, and workflow security.

The initial package set includes `bootc` and `nymarea-keyring`. The current bootc package deliberately disables default features and enables `install-to-disk`; SELinux remains roadmap-only and is not enabled.

## Install the repository

The first installation makes an explicit trust decision. Independently verify the full primary-key fingerprint below before running the installer. The standalone installer downloads only the public key, checks the exact pinned fingerprint, configures pacman with mandatory package and database signatures, and installs `nymarea-keyring`. It never disables signature verification.

Download the installer only:

```sh
curl --fail --location --proto '=https' --tlsv1.2 \
  --output nymarea-install.sh \
  https://raw.githubusercontent.com/Nymarea/pkgpool/main/scripts/install-repository.sh
```

After reviewing the downloaded script and independently verifying the fingerprint, run:

```sh
sudo bash nymarea-install.sh
```

Expected primary fingerprint:

```text
4A27CE5E2C48FEDD643E7C3F5700D60C23B28F76
```

The installer requires `curl`, `gnupg`, and Python 3; if any are missing, it installs them with a normal `pacman -Syu` transaction before continuing. It then verifies the downloaded key, configures `nymarea-stable`, and installs the keyring package. See [repository installation and use](docs/repository-usage.md) and [key management](docs/key-management.md) for the trust model, rotation, and troubleshooting.

Install packages normally:

```sh
sudo pacman -S <package-name>
```

## Development quick start

On an Arch Linux development host, one command installs the validation toolchain and runs the repository's local validation suite:

```sh
git clone https://github.com/Nymarea/pkgpool.git
cd pkgpool
bash scripts/setup-dev.sh
```

The setup must be run as your normal user. It installs dependencies through `sudo`, then runs `scripts/check.sh` without elevating the whole suite; only tests that need ownership changes or an unprivileged package-build account use scoped `sudo`. The State-context regression uses a mocked Docker CLI and always runs. Start Docker with `sudo systemctl start docker` if you also want the real Build-Cache OCI round-trip test; otherwise only that Docker-dependent test is skipped. The suite does not compile bootc, build the full package set, sign with the production key, or publish a Release.

For an already prepared environment, run just:

```sh
bash scripts/check.sh
```

See [development workflow](docs/development.md) for manual setup, individual checks, branch/PR rules, and runner-cost boundaries.

## Build and publication model

1. Pull requests run validation without signing secrets or publication permissions.
2. A trusted push to `main` restores the authoritative Ahriman State and optional Build Cache.
3. PKGBUILDs execute in the isolated Build job after GHCR credentials are removed.
4. The Build job uploads a short-lived candidate artifact; it has read-only GHCR access and no signing key.
5. The trusted reusable publisher runs after the Build job in separate ephemeral jobs/runners and validates and stages the candidate.
6. The protected Publish job signs and verifies repository assets, uploads the Release, checks exact Release/local asset inventories and server-side SHA-256 digests, and only then promotes State. The shared concurrency lock remains held until the transaction finishes.

Repository State is authoritative. Build Cache is optional and disposable. GitHub Actions Cache is not used as persistent storage.

**Publication prerequisite:** the `pkgpool-state` and `pkgpool-publish` GitHub Environments must be configured, and repository Actions secret `PKGPOOL_REPOSITORY_SIGNING_KEY` must be set. The main-only Build workflow passes it explicitly to the trusted publisher; it is never exposed to PKGBUILD execution. Until the signing key is configured, do not trigger package-changing builds expecting a new Release. Documentation-only changes do not trigger package builds.

## Repository layout

```text
.github/agents/           Focused AI agent profiles
.github/workflows/        Validation, initialization, build and publication
config/                   Shared repository settings, Ahriman profiles and pacman config
docs/                     Architecture, operations, security and contributor guides
oci/                      Repository State and optional Build Cache definitions
packages/                 One directory per PKGBUILD package base
scripts/                  Build, signing, State, installation and validation helpers
AGENTS.md                 Repository-wide instructions for AI coding agents
```

Shared repository identity and client trust settings live in `config/pkgpool.toml`. Ahriman-specific settings remain in `config/ahriman/`; workflow permissions, GitHub Environments, and secrets remain in workflow/account configuration. The public installer is deliberately self-contained so users can fetch one file without cloning the development repository; its pinned public values are regression-tested against the central TOML configuration.

Package sources are not duplicated by channel or architecture. Additions and updates are built from changed package bases; deleting a PKGBUILD in a reviewed PR triggers a retirement in the isolated Ahriman candidate. See [package maintenance](docs/package-maintenance.md).

## Documentation

- [Architecture and data lifecycle](docs/architecture.md)
- [Development workflow and local validation](docs/development.md)
- [Release readiness and operator checklist](docs/release-readiness.md)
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

pkgpool uses **[Ahriman](https://github.com/arcan1s/ahriman)**, the Arch Linux repository manager maintained by [arcan1s](https://github.com/arcan1s). Ahriman provides repository management, package-build orchestration, repository database signing, and GitHub Release synchronization used by this project. The container image is pinned by digest in the workflows for reproducibility.

Ahriman is an independent upstream project. pkgpool is not an official Ahriman distribution and is not affiliated with or endorsed by its maintainer. See the [Ahriman source repository](https://github.com/arcan1s/ahriman) for its license, authorship, and upstream notices.

## License

Original pkgpool project files are licensed under **GNU General Public License v3 only (GPL-3.0-only)**; see [LICENSE](LICENSE). This does not relicense upstream software packaged here. Each package retains its own upstream license as declared in its PKGBUILD.
