# Contributing to pkgpool

Thanks for helping maintain Nymarea's package sources.

## Package changes

- Keep one directory per PKGBUILD package base under packages/.
- The directory name must match the pkgbase emitted by makepkg --printsrcinfo.
- Keep split outputs in the same source directory.
- Do not commit package archives, repository databases, build output, Ahriman State, credentials, or private signing keys.
- Do not declare arch=('any') for packages containing architecture-dependent binaries or libraries.
- Do not create separate source trees for Stable, Testing, x86_64, aarch64, or any.

## Validation

On Arch Linux:

~~~sh
sudo pacman -S --needed base-devel namcap
bash scripts/validate-packages.sh
~~~

The pull-request workflow validates sources in an ephemeral GitHub-hosted Arch Linux container. PKGBUILDs are executable Bash, so validation receives no secrets, persistent state, GHCR write access, or privileged Docker access.

Validation does not build or install packages. A successful build and installation test are still required before production release.

## Publication

Only trusted changes merged into main can reach the build and publish workflows. The initial target is nymarea-stable / x86_64.

Builds run on ephemeral GitHub-hosted Linux runners. No self-hosted runner or personal VM is required. The build job does not receive the repository signing key. The publish job does not execute PKGBUILDs.

## Package removal

Deleting a package PKGBUILD is rejected until a reviewed repository-retirement procedure is implemented. Do not remove a source directory to imply that its already-published binary package has been retired.

Use short imperative commit subjects such as Add package source for example-tool or Update example-tool to 2.1.0.
