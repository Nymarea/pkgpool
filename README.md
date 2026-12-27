# pkgpool

**pkgpool** is Nymarea's source, build, and publication repository for pacman-compatible package repositories. Package sources live in one Git tree. [Ahriman](https://github.com/arcan1s/ahriman) builds and manages repository metadata; GitHub Actions provides disposable build workers; GHCR stores the persistent Ahriman state; GitHub Releases distributes the pacman repository.

## Initial scope

| Dimension | Enabled now | Reserved |
| --- | --- | --- |
| Channel | `stable` | `testing` |
| Architecture | `x86_64` | `aarch64` |

The Ahriman repository is `nymarea-stable`. Its GitHub Release tag is `nymarea-stable-x86_64`. The persistent Ahriman state is shared by all future channels and architectures; it is not split into per-channel OCI images.

There are intentionally **no product PKGBUILDs** in the initial source tree.

## Layout

```text
.github/workflows/   Validation, one-time initialization, build and publication
config/ahriman/      Separate build-only and publish-time configuration profiles
oci/pkgpool-state/   Data-only OCI image definition for persistent Ahriman state
packages/            One directory per PKGBUILD package base
scripts/             Build, signing, state restore/snapshot, and validation
docs/                Architecture, GitHub Actions operations, and package guides
```

Package sources are not duplicated by channel or architecture. Split packages stay together in their package-base directory.

## How the pipeline works

1. A pull request receives source validation in an unprivileged, disposable Arch Linux container. It receives no secrets and cannot publish.
2. A trusted push to `main` starts on GitHub's ephemeral `ubuntu-24.04` runner.
3. The build job restores the latest Ahriman state from the private GHCR image `ghcr.io/nymarea/pkgpool-state:main`, then builds changed package bases with the pinned official Ahriman image.
4. The build job pushes a run-specific candidate state image. It has no signing key and no GitHub Release write permission.
5. A separate publish job restores that candidate, imports the signing key into temporary runner storage, signs and publishes the repository through Ahriman, then pushes an immutable state snapshot and advances the `main` state tag.
6. GitHub Releases remain the public pacman distribution endpoint.

No personal VM, self-hosted runner, or Actions Cache is required. GHCR is the durable state store; workflow artifacts and caches are not used as persistent storage.

## pacman client configuration

After the first successful publication and trusted public-key distribution, add this to `/etc/pacman.conf`:

```ini
[nymarea-stable]
SigLevel = Optional DatabaseRequired
Server = https://github.com/Nymarea/pkgpool/releases/download/$repo-$arch
```

See [repository usage](docs/repository-usage.md) before enabling it.

## First-time setup

1. Run **Actions → Initialize Ahriman state** once. It creates the initial unsigned Ahriman state and private GHCR package `ghcr.io/nymarea/pkgpool-state`; no signing key is needed for this step.
2. Configure the repository variable `PKGPOOL_GPG_KEY` with the full signing-key fingerprint.
3. Configure the repository secret `PKGPOOL_GPG_PRIVATE_KEY` with the unencrypted ASCII-armored private key before the first publication. Ahriman 2.24.0 does not support passphrase-protected signing keys.
4. Ensure the state package is private and grants this repository's GitHub Actions workflow read/write access.
5. Add package sources and merge them to `main`; the build workflow will build them. A manual `package_bases=all` run is available for the first full build.

The first package build is an integration test. Verify the Release assets and database signature from a clean Arch Linux installation before relying on the repository.

## Contributing

1. Read [package maintenance](docs/package-maintenance.md).
2. Add or update a package under `packages/`.
3. Run `bash scripts/validate-packages.sh` in an Arch Linux environment.
4. Open a pull request. Validation runs without secrets or publication access.
5. Merge trusted changes to `main`; the build and publish workflow handles Stable x86_64.

Package deletion is deliberately not automatic. See [CONTRIBUTING.md](CONTRIBUTING.md).

## Documentation

- [Architecture](docs/architecture.md)
- [GitHub Actions operations and setup](docs/github-actions.md)
- [Package maintenance](docs/package-maintenance.md)
- [Repository usage](docs/repository-usage.md)

## License

The original project files are licensed under **GNU General Public License version 3 only (GPL-3.0-only)**; see [LICENSE](LICENSE). This does not relicense upstream software packaged here. Each package retains its own upstream license as declared in its PKGBUILD.
