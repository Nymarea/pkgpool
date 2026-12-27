# pkgpool

**pkgpool** is Nymarea's source, build, and publication repository for pacman-compatible package repositories. Package sources live in one Git tree; [Ahriman](https://github.com/arcan1s/ahriman) manages builds, repository databases, signing, and GitHub Releases publication.

## Initial scope

| Dimension | Enabled now | Reserved |
| --- | --- | --- |
| Channel | `stable` | `testing` |
| Architecture | `x86_64` | `aarch64` |

The initial Ahriman repository is `nymarea-stable`. Its GitHub Release tag is `nymarea-stable-x86_64` when Ahriman's full release naming is enabled.

There are intentionally **no product PKGBUILDs** in the initial commit.

## Layout

```text
.github/workflows/   Source validation, one-time initialization, trusted publication
packages/            One directory per PKGBUILD package base
config/ahriman/      Non-secret Ahriman configuration example
scripts/             Validation, Ahriman initialization, trusted build entry point
docs/                Architecture, maintenance, and operator guides
```

Split packages stay together in their one package-base directory. Package sources are not duplicated by channel or architecture.

## Using the initial repository

After the first successful publication and trusted public-key distribution, add this to `/etc/pacman.conf`:

```ini
[nymarea-stable]
SigLevel = Optional DatabaseRequired
Server = https://github.com/Nymarea/pkgpool/releases/download/$repo-$arch
```

This uses pacman's standard `$repo` and `$arch` substitutions. See [repository usage](docs/repository-usage.md) before enabling it.

## Contributing

1. Read [package maintenance](docs/package-maintenance.md).
2. Add or update a package under `packages/`.
3. Run `bash scripts/validate-packages.sh` in an Arch Linux environment.
4. Open a pull request; validation runs without secrets or publication access.
5. After merge, the trusted self-hosted runner builds and publishes changed package bases.

Package deletion is deliberately not automatic. See [CONTRIBUTING.md](CONTRIBUTING.md).

## Build infrastructure

Follow [build host setup](docs/build-host.md) to provision the isolated runner, persistent state, signing key, and GitHub Actions settings. Run **Actions → Initialize Ahriman build repository** exactly once before the first package build.

## Documentation

- [Architecture](docs/architecture.md)
- [Package maintenance](docs/package-maintenance.md)
- [Repository usage](docs/repository-usage.md)
- [Build host setup](docs/build-host.md)

## License

The original project files are licensed under **GNU General Public License version 3 only (GPL-3.0-only)**; see [LICENSE](LICENSE). This does not relicense upstream software packaged here. Each package retains its own upstream license as declared in its PKGBUILD.
