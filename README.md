# pkgpool

**pkgpool** is Nymarea's source, build, and publication system for pacman-compatible package repositories. Package sources live in one Git tree. Ahriman manages package builds and repository metadata; GitHub Actions provides disposable build workers; GHCR stores authoritative Repository State and optional Build Cache; GitHub Releases distributes the pacman repository.

## Initial scope

| Dimension | Enabled now | Reserved |
| --- | --- | --- |
| Channel | `stable` | `testing` |
| Architecture | `x86_64` | `aarch64` |

The Ahriman repository is `nymarea-stable`. Its GitHub Release tag is `nymarea-stable-x86_64`. The GitHub repository remains `Nymarea/pkgpool`.

There are intentionally **no product PKGBUILDs** in the initial source tree.

## Layout

```text
.github/workflows/       Validation, initialization, build and publication
config/ahriman/          Build-only and publish-time Ahriman profiles
oci/pkgpool-state/       Authoritative Repository State image
oci/pkgpool-build-cache/ Optional devtools/source/pacman Cache image
packages/                One directory per PKGBUILD package base
scripts/                 Build, signing, restore, snapshot, cache and validation
docs/                    Architecture, operations, state, cache and package guides
```

Package sources are not duplicated by channel or architecture. Split packages stay together in their package-base directory.

## Data lifecycle

pkgpool separates three lifecycles:

- **Repository State** — authoritative Ahriman database, package archive, repository metadata and generated service configuration. Stored in `ghcr.io/nymarea/pkgpool-state`.
- **Build Cache** — devtools chroot, local PKGBUILD/VCS cache and pacman database cache. Stored separately in `ghcr.io/nymarea/pkgpool-build-cache`; it is optional and disposable.
- **Transient data** — Ahriman's in-progress package queue and runner temporary files. Never included in either persistent image.

The Ahriman root remains `/var/lib/ahriman`. State and Cache are separated only at the OCI-image boundary; Ahriman's internal paths are unchanged. The chroot is shared by all package builds in one Ahriman repository and is reused throughout a workflow run. It is not cleaned after each package.

The first build after this change can migrate the existing schema-1 monolithic State: if no compatible split Cache exists, the legacy chroot/cache/pacman directories are preserved for that build and emitted as a separate Cache candidate.

## Build and publication

1. Pull requests run source validation in a disposable Arch Linux container without secrets or publication permissions.
2. A trusted push to `main` starts on a GitHub-hosted ephemeral `ubuntu-24.04` runner.
3. The build job restores canonical Repository State and attempts to restore the optional Cache. A missing, invalid, or incompatible Cache is discarded; Repository State remains usable.
4. Ahriman builds selected package bases with one shared devtools chroot. GHCR credentials are logged out before PKGBUILD execution.
5. The build job publishes a unique State candidate and, when it fits the safety limits, an optional Cache candidate. It receives no GPG private key and no GitHub Release write permission.
6. A separate publish job restores the State candidate, signs and uploads the repository, and verifies the Release assets.
7. Only after successful publication is an immutable State snapshot created and promoted to `:main`. Cache promotion is best-effort and happens afterward.

No personal VM, self-hosted runner, or GitHub Actions Cache is required. GHCR is the durable state store; workflow artifacts and Actions Cache are not used as persistent storage.

## pacman client configuration

After the first successful publication and trusted public-key distribution, add this to `/etc/pacman.conf`:

```ini
[nymarea-stable]
SigLevel = PackageRequired DatabaseRequired TrustedOnly
Server = https://github.com/Nymarea/pkgpool/releases/download/$repo-$arch
```

See [repository usage](docs/repository-usage.md) before enabling it.

## First-time setup

1. Configure the repository variable `PKGPOOL_GPG_KEY` with the full fingerprint of the dedicated signing key.
2. Configure the repository secret `PKGPOOL_GPG_PRIVATE_KEY` with the unencrypted ASCII-armored private key before the first publication. Ahriman 2.24.0 does not support passphrase-protected signing keys.
3. Merge the first reviewed package change to `main`. If no State image or Stable Release exists yet, the build workflow safely initializes the empty Ahriman State, builds the package, signs the repository, and publishes the first Release in the same run.
4. Verify that `pkgpool-state` and `pkgpool-build-cache` are private and grant this repository's Actions workflow read/write access. The State package is created during initialization; the optional Cache package is created after a successful build.
5. Verify the Release assets and database signature from a clean Arch Linux installation before relying on the repository.

You may also run **Actions → Initialize Ahriman state** manually to pre-create the empty State before the first package change. Automatic initialization is fail-closed: it refuses to recreate State if the public Stable Release already exists.

Do not rerun initialization to repair a failed build. Restore a known-good State snapshot or investigate the existing State first.

## Contributing

1. Read [package maintenance](docs/package-maintenance.md).
2. Add or update a package under `packages/`.
3. Run `bash scripts/validate-packages.sh` in an Arch Linux environment.
4. Open a pull request. Validation runs without secrets or publication access.
5. Merge trusted changes to `main`; the build and publish workflow handles Stable x86_64.

Package deletion is deliberately not automatic. See [CONTRIBUTING.md](CONTRIBUTING.md).

## Forking and operating your own repository

pkgpool can be forked, but a fork must use its own GitHub identity, GHCR State/Cache images, pacman repository ID, signing key, and keyring package. **Do not reuse Nymarea's signing key or persistent State.** Follow the [forking and self-hosting guide](docs/forking.md) before enabling Actions or publishing packages.

## Documentation

- [Forking and operating your own repository](docs/forking.md)
- [Architecture](docs/architecture.md)
- [Ahriman Repository State](docs/ahriman-state.md)
- [Build Cache](docs/build-cache.md)
- [GitHub Actions operations and setup](docs/github-actions.md)
- [Signing keys and pacman keyring](docs/key-management.md)
- [Package maintenance](docs/package-maintenance.md)
- [Repository usage](docs/repository-usage.md)

## License

The original project files are licensed under **GNU General Public License version 3 only (GPL-3.0-only)**; see [LICENSE](LICENSE). This does not relicense upstream software packaged here. Each package retains its own upstream license as declared in its PKGBUILD.
