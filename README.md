# pkgpool

**pkgpool** is Nymarea's automated source, build, signing, and publication system for pacman-compatible repositories. It uses [Ahriman](https://github.com/archlinux/ahriman), GitHub Actions, and GitHub Container Registry (GHCR) to build packages and publish signed repository assets through GitHub Releases.

> **Current target:** `nymarea-stable` · `x86_64` · Ahriman 2.24.0

## What it provides

- One Git source tree for PKGBUILDs and package-base files.
- Disposable GitHub-hosted runners; no personal VM or self-hosted runner.
- Authoritative Ahriman Repository State in a private GHCR image.
- A separate, optional GHCR Build Cache that can be discarded and rebuilt.
- A credential-separated build and publish pipeline.
- OpenPGP signatures for package archives and the pacman repository database.
- A pacman keyring package, `nymarea-keyring`, for distributing public trust material.
- GitHub Releases as the pacman repository endpoint.

The initial package set includes `bootc` and `nymarea-keyring`, the repository bootstrap package. The bootc build currently disables SELinux support; see [package maintenance](docs/package-maintenance.md) for the packaging rationale.

## Repository layout

```text
.github/workflows/       Validation, initialization, build and publication
config/ahriman/          Build-only and publish-time Ahriman profiles
oci/                     Repository State image definition and Cache notes
packages/                One directory per PKGBUILD package base
scripts/                 Build, signing, State, Cache and validation helpers
docs/                    Architecture, operations, client and fork guides
```

Package sources are not duplicated by channel or architecture. Split outputs stay together in their package-base directory. See [package maintenance](docs/package-maintenance.md).

## Build and publication model

1. Pull requests run validation without signing secrets or publication permissions.
2. A trusted push to `main` restores Repository State and attempts to restore the optional Cache.
3. PKGBUILDs execute in the isolated build job, after GHCR credentials have been logged out.
4. The build job publishes a candidate State; it never receives the signing key or Release write permission.
5. A separate publish job signs the repository database and package archives, verifies signatures, and uploads the assets.
6. Release assets are checked against the local files before the State snapshot is promoted.

Repository State is authoritative. Build Cache is optional and disposable. GitHub Actions Cache is not used as persistent storage.

## Use the published repository

The repository is not ready to trust until you have independently verified the Nymarea signing-key fingerprint. Do not skip the bootstrap check.

1. Download the public keyring from the reviewed source:

   ```sh
   curl -fLO https://raw.githubusercontent.com/Nymarea/pkgpool/main/packages/nymarea-keyring/nymarea.gpg
   ```

2. Import it, inspect the full fingerprint, compare it with the independently published fingerprint, and only then locally trust it:

   ```sh
   sudo pacman-key --add nymarea.gpg
   sudo pacman-key --finger 4A27CE5E2C48FEDD643E7C3F5700D60C23B28F76
   sudo pacman-key --lsign-key 4A27CE5E2C48FEDD643E7C3F5700D60C23B28F76
   ```

3. Add the repository to `/etc/pacman.conf`:

   ```ini
   [nymarea-stable]
   SigLevel = PackageRequired DatabaseRequired TrustedOnly
   Server = https://github.com/Nymarea/pkgpool/releases/download/$repo-$arch
   ```

4. Synchronize, update the system, and install the keyring package:

   ```sh
   sudo pacman -Syu nymarea-keyring
   ```

5. Install packages normally:

   ```sh
   sudo pacman -S <package-name>
   ```

The keyring package keeps public keys and trust/revocation metadata up to date. The first trust decision must happen out of band: a package cannot bootstrap trust in the key that signs itself.

See [repository usage](docs/repository-usage.md) and [key management](docs/key-management.md) for the full procedure and troubleshooting.

## Run your own copy / fork

You can fork pkgpool and operate an independent pacman repository. A fork needs its own signing key, GHCR State and Cache packages, GitHub Release endpoint, and pacman repository identity. Never reuse Nymarea's private key or publish under Nymarea's repository names.

Start with **[Forking and deploying pkgpool](docs/forking.md)**. It lists the repository-specific values and GitHub settings that must be changed before enabling the workflows.

## Documentation

- [Architecture and data lifecycle](docs/architecture.md)
- [Forking and deploying your own repository](docs/forking.md)
- [GitHub Actions setup and recovery](docs/github-actions.md)
- [Signing keys and keyring maintenance](docs/key-management.md)
- [Adding and maintaining packages](docs/package-maintenance.md)
- [Installing and using the pacman repository](docs/repository-usage.md)
- [Ahriman Repository State](docs/ahriman-state.md)
- [Optional Build Cache](docs/build-cache.md)
- [Contributing to pkgpool](CONTRIBUTING.md)

## License

Original pkgpool project files are licensed under **GNU General Public License v3 only (GPL-3.0-only)**; see [LICENSE](LICENSE). This does not relicense upstream software packaged here. Each package retains its own upstream license as declared in its PKGBUILD.
