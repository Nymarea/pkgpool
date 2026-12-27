# pkgpool

**pkgpool** is Nymarea's source, build, and publication system for pacman-compatible repositories. Package sources live in one Git tree. Ahriman manages package builds, repository metadata, signing, and GitHub Releases publication.

## Current target

| Dimension | Enabled | Reserved |
| --- | --- | --- |
| Channel | stable | testing |
| Architecture | x86_64 | aarch64 |

The active Ahriman repository is nymarea-stable. With Ahriman's full release naming enabled, the public pacman assets are published to the GitHub Release nymarea-stable-x86_64.

There are intentionally no product PKGBUILDs in the bootstrap repository.

## Architecture

pkgpool separates three lifecycles:

- **Sources:** PKGBUILDs and their tracked files in this repository.
- **Repository State:** Ahriman's database, package archive, generated configuration, and repository tree. This is authoritative and persistent.
- **Build Cache:** devtools chroot, PKGBUILD/VCS cache, and pacman database cache. This is disposable and may be rebuilt.

GitHub Actions uses ephemeral GitHub-hosted runners. OCI images in GHCR preserve the Repository State and, when practical, the Build Cache between runs. The build job has no signing key. A separate publish job signs and uploads the already-built repository, then promotes immutable OCI snapshots.

See [the architecture](docs/architecture.md), [Ahriman State](docs/ahriman-state.md), [Build Cache](docs/build-cache.md), and [GitHub Actions](docs/github-actions.md).

## Repository layout

~~~text
.github/workflows/   Validation, build/publish, and one-time initialization
packages/            One directory per PKGBUILD package base
config/ahriman/      Separate build and publish configuration examples
oci/                 OCI image definitions for State and Cache
scripts/             Validation, build, signing, verification, and state lifecycle
docs/                Architecture and operator documentation
~~~

Package sources are not duplicated by channel or architecture. Split outputs stay in one package-base directory. The package directory name must match the PKGBUILD pkgbase.

## First-time setup

Do not initialize Ahriman State until the GitHub Actions workflows and GHCR package permissions have been reviewed.

Once the implementation is merged:

1. Configure the repository Actions variable PKGPOOL_GPG_KEY with the dedicated signing-key fingerprint.
2. Configure the repository Actions secret PKGPOOL_GPG_PRIVATE_KEY with the ASCII-armored private key. The key must be unencrypted for the Ahriman 2.24.0 signing integration.
3. Ensure the GHCR packages created by Actions are accessible to this repository. Keep State and Cache packages private unless public distribution is intentionally chosen.
4. Run the one-time Initialize Ahriman State workflow.
5. Add and validate a real package source only after the initialization workflow succeeds.

The signing key is used only by the publish job. Never place it in Git, an OCI image, a build cache, or a workflow artifact.

## Using the pacman repository

After the first successful publication and trusted public-key distribution, add this to /etc/pacman.conf:

~~~ini
[nymarea-stable]
SigLevel = Optional DatabaseRequired
Server = https://github.com/Nymarea/pkgpool/releases/download/$repo-$arch
~~~

Do not enable the repository before the Release exists and the public key has been trusted. See [repository usage](docs/repository-usage.md).

## Contributing

1. Read [package maintenance](docs/package-maintenance.md).
2. Add or update a package under packages/.
3. Run bash scripts/validate-packages.sh in an Arch Linux environment.
4. Open a pull request; validation runs without secrets or publication permissions.
5. After merge, the trusted workflow builds and publishes changed package bases.

Package deletion is deliberately not automatic. See CONTRIBUTING.md.

## License

Original pkgpool project files are licensed under GNU GPL version 3 only (GPL-3.0-only); see LICENSE. This does not relicense upstream software packaged here. Each package retains its own upstream license as declared in its PKGBUILD.
