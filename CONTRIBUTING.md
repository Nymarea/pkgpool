# Contributing to pkgpool

Thanks for helping maintain Nymarea's package sources.

## Package changes

- Keep one directory per PKGBUILD package base under `packages/`.
- The directory name must match the `pkgbase` emitted by `makepkg --printsrcinfo`.
- Keep split outputs in their one source directory.
- Do not commit package archives, repository databases, build output, Ahriman state, credentials, or private signing keys.
- Do not declare `arch=('any')` for packages containing architecture-dependent binaries or libraries.

## Validation

On Arch Linux:

```sh
sudo pacman -S --needed base-devel namcap
bash scripts/validate-packages.sh
```

The pull-request workflow validates sources in a disposable Arch Linux container. PKGBUILDs are executable Bash, so they receive no secrets, persistent state, or publication access.

Validation does not build or install packages. A successful build and installation test are still required before production release.

## Publication

Only trusted changes merged into `main` can reach the build and publish workflow. The initial workflow supports `nymarea-stable` on `x86_64` only.

The build job has no signing key and cannot publish GitHub Releases. The separate publish job receives the signing key and release-write permission, and does not execute PKGBUILD build functions.

## Package removal

Deleting a package PKGBUILD is rejected until a reviewed repository-retirement procedure is implemented.

Use short imperative commit subjects such as `Add package source for example-tool` or `Update example-tool to 2.1.0`.
