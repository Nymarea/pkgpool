# Package maintenance

## Package-base layout

Every PKGBUILD package base has exactly one directory:

```text
packages/<pkgbase>/
├── PKGBUILD
├── <pkgname>.install  # optional makepkg install script
├── local source files # optional; keep beside PKGBUILD
└── patches/           # optional patch organization
```

makepkg expects local files referenced by `source` to reside in the same directory as the PKGBUILD. Keep source filenames unique within the package base; do not reference local source files from nested directories.

The directory name must match `pkgbase` emitted by:

```sh
makepkg --printsrcinfo
```

A split PKGBUILD can produce multiple binary packages. Keep all outputs in the same directory.

Committed `.SRCINFO` files are optional. If used, regenerate them from the PKGBUILD and keep them synchronized; CI checks for drift.

## Architecture declarations

| PKGBUILD declaration | Meaning | Handling |
| --- | --- | --- |
| `arch=('any')` | Architecture-independent artifact | Build once; explicitly reuse in each applicable repository |
| `arch=('x86_64')` | x86_64-only artifact | Build for x86_64 |
| `arch=('x86_64' 'aarch64')` | Supports both | Build separately for each enabled target |

Use `any`, never `all`, for architecture-independent PKGBUILDs. Themes, icon sets, fonts, static data, and portable scripts commonly qualify. Do not use `any` for compiled binaries, architecture-specific libraries, or target-dependent output.

Use makepkg's `CARCH` for architecture-aware build logic. Only `x86_64` is enabled now; `aarch64` is reserved until the package and build environment actually support it.

## Versioning

Follow standard Arch package versioning:
- `epoch` is exceptional; use it only when upstream ordering cannot otherwise be represented.
- `pkgver` tracks the upstream version or a documented source revision.
- Increment `pkgrel` for packaging changes without an upstream version change.
- Reset `pkgrel` to `1` when `pkgver` changes unless a documented constraint requires otherwise.
- pkgpool invokes Ahriman with `--no-increment`. The PKGBUILD remains authoritative; automation must not silently rewrite version metadata.

Maintainers must increment `pkgrel` when a packaging-only change affects the produced package.

## Sources and integrity

- Prefer upstream release archives or immutable source revisions.
- Use fixed checksums such as `sha256sums` or stronger algorithms supported by makepkg.
- Use `SKIP` only when a fixed checksum is not meaningful, with a clear reason.
- Preserve upstream source-signature verification where available; use `validpgpkeys` for expected fingerprints.
- Keep local source files beside the PKGBUILD; patch organization may use a subdirectory, but local files listed in `source` must be at the package-base root.
- Never put credentials or token-bearing URLs in PKGBUILDs.

## Dependencies and split packages

Declare `depends` (runtime), `makedepends` (build), `checkdepends` (tests), and `optdepends` (optional integrations) accurately.

Each split output must have correct dependencies, conflicts, provides, and install files. Ahriman can process missing package dependencies, but maintainers remain responsible for accurate metadata.

## Licensing

Use the SPDX identifier corresponding to upstream software and install required license files according to Arch packaging conventions. The root `LICENSE` applies only to original pkgpool project files, not software packaged here.

## Local validation

On Arch Linux:

```sh
sudo pacman -S --needed base-devel gnupg namcap
bash scripts/validate-packages.sh
```

The validation script checks Bash syntax, parses source metadata using makepkg, verifies the package-base directory name, detects duplicate binary package names, checks a committed `.SRCINFO` for drift if present, runs namcap, and validates the Nymarea public keyring against its owner-trust metadata. It does not expose or require the repository's private signing key.

Validation does not build every package, download every source, or prove that packages install correctly. A successful build and installation test are required before production release.

## bootc package

The `bootc` package tracks an immutable upstream release and builds from both the official source archive and its matching vendored-Cargo archive. Both archives are pinned by SHA-256 checksums in `packages/bootc/PKGBUILD`; update the version and both checksums together when packaging a new upstream release.

The current package deliberately disables bootc's default Cargo features and enables only `install-to-disk`. Nymarea does not enable SELinux yet, so the package must not add a direct `libselinux` build or runtime dependency. This does not claim that SELinux is supported or active on the host: enabling it later requires a separate system-level integration effort, including libraries, policy, kernel and userspace support.

The package uses the upstream `make bin` and `make install` targets. It installs the standard runtime, systemd and dracut integration, shell completions, and man pages; it intentionally omits the optional OSTree compatibility hooks and integration-test binary. `scripts/test-bootc-package.sh` builds it as an unprivileged user in a clean Arch container and inspects its payload and shared-library linkage.

## Add, update, and retire

Create or update a package-base directory and submit a pull request. After merge, the trusted Stable x86_64 workflow registers the changed local PKGBUILD with Ahriman.

Do not delete a package PKGBUILD as an ordinary source-only change. The automatic workflow rejects it. A future retirement procedure must remove the package from Ahriman, regenerate and sign the database, publish the updated Release, and remove the source directory in a reviewed change.

## References

- [PKGBUILD](https://wiki.archlinux.org/title/PKGBUILD)
- [Creating packages](https://wiki.archlinux.org/title/Creating_packages)
- [.SRCINFO format](https://man.archlinux.org/man/SRCINFO.5.en)
