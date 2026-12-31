# Package maintenance

## Package-base layout

Every PKGBUILD package base has exactly one directory:

```text
packages/<pkgbase>/
├── PKGBUILD
├── <pkgname>.install  # optional makepkg install script
├── local source files # optional; keep inside this package-base directory
└── patches/           # optional patch organization
```

Keep every local file referenced by `source` inside its package-base directory and reference it with a path relative to the PKGBUILD. A `patches/` subdirectory is valid when the source entry uses that relative path. Never reference files outside the package base, and keep source filenames unique within the package.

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
- Keep local source files inside the package-base directory and reference them with paths relative to the PKGBUILD. Subdirectories such as `patches/` are valid when the source entry uses that relative path.
- Never put credentials or token-bearing URLs in PKGBUILDs.

## Dependencies and split packages

Declare `depends` (runtime), `makedepends` (build), `checkdepends` (tests), and `optdepends` (optional integrations) accurately.

Each split output must have correct dependencies, conflicts, provides, and install files. Ahriman can process missing package dependencies, but maintainers remain responsible for accurate metadata.

## Licensing

Use the SPDX identifier corresponding to upstream software and install required license files according to Arch packaging conventions. The root `LICENSE` applies only to original pkgpool project files, not software packaged here.

## Focused package validation

For a focused package metadata check on Arch Linux:

```sh
sudo pacman -S --needed base-devel gnupg namcap
bash scripts/validate-packages.sh
```

This focused script checks Bash syntax, parses source metadata using makepkg, verifies the package-base directory name, detects duplicate binary package names, checks a committed `.SRCINFO` for drift if present, runs namcap, and validates the Nymarea public keyring against its owner-trust metadata. It does not expose or require the repository's private signing key.

For the complete repository validation suite—including ShellCheck, actionlint, State/Cache safety and recovery, workflow security, signing isolation, and Release verification—run:

```sh
bash scripts/check.sh
```

The focused package check is not a substitute for the complete suite.

Validation does not build every package, download every source, or prove that packages install correctly. A successful build and installation test are required before production release.

## bootc package

The `bootc` package tracks an immutable upstream release and builds from both the official source archive and its matching vendored-Cargo archive. Both archives are pinned by SHA-256 checksums in `packages/bootc/PKGBUILD`; update the version and both checksums together when packaging a new upstream release.

The current package deliberately disables bootc's default Cargo features and enables only `install-to-disk`. Nymarea does not enable SELinux yet, so the package must not add a direct `libselinux` build or runtime dependency. This does not claim that SELinux is supported or active on the host: enabling it later requires a separate system-level integration effort, including libraries, policy, kernel and userspace support.

The package uses the upstream `make bin` and `make install` targets. It installs the standard runtime, systemd and dracut integration, shell completions, and man pages; it intentionally omits the optional OSTree compatibility hooks and integration-test binary. `scripts/test-bootc-package.sh` builds it as an unprivileged user in a clean Arch container and inspects its payload and shared-library linkage.

## Add, update, and retire

All package lifecycle operations are driven by changes under `packages/` and are serialized through the same State-writer workflow.

### Add a package

1. Create `packages/<pkgbase>/PKGBUILD` and keep every local source referenced by `source` inside that package-base directory, using relative paths.
2. Ensure the directory name matches `pkgbase`; validate with `makepkg --printsrcinfo`.
3. Run `bash scripts/check.sh` on an Arch development host.
4. Open a PR. CI validates metadata and package policy without publishing anything.
5. After merge to `main`, the Stable workflow selects the new package base, builds it, stages a candidate State, signs it in the trusted publisher, verifies the Release, and promotes State.

### Update a package

Edit its PKGBUILD or any local source/patch file under its package-base directory. Increment `pkgrel` for packaging-only changes. A push to `main` selects the affected package base and forces it into Ahriman's build queue with `--no-changes`; the Git diff selector is authoritative, so changes to local source files are not accidentally skipped by Ahriman's optional upstream-commit change detection. Multiple changed files in one package base produce one build selection. Split outputs remain part of the same package base.

For a deliberate manual rebuild, use **Actions → Build Stable x86_64 repository** and supply `all` or a space-separated list of package bases. A partial manual build deliberately keeps the previous source watermark so unrelated merged changes are not accidentally marked as processed.

### Retire a package

Deleting `packages/<pkgbase>/PKGBUILD` in a reviewed PR is the explicit retirement signal. The next main-branch build selects that package base for removal from Ahriman instead of trying to build a missing PKGBUILD. The removal is applied to the isolated candidate State; the trusted publisher then signs and publishes the updated database and verifies the Release before State promotion.

Delete the whole `packages/<pkgbase>/` directory when retiring it, including local sources and patches. Removing only a source file does not retire the package. Do not remove a PKGBUILD and retain a replacement under the same base in the same candidate; represent a rename as retirement of the old base and addition of a new base.

Retirement does not become public until the candidate completes the normal signing, Release verification, and State promotion sequence. If any stage fails, canonical State is not advanced. The publisher automatically removes recognized stale pacman assets from the Release, then verifies exact inventory and content digests before State promotion.

Never delete package sources directly on `main`; use a PR so the retirement is reviewed and CI can validate it.

## References

- [PKGBUILD](https://wiki.archlinux.org/title/PKGBUILD)
- [Creating packages](https://wiki.archlinux.org/title/Creating_packages)
- [.SRCINFO format](https://man.archlinux.org/man/SRCINFO.5.en)
