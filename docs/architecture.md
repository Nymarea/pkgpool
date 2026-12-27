# pkgpool architecture

## Purpose

pkgpool is the source-of-truth Git repository and automation entry point for Nymarea's pacman-compatible binary repositories. It follows Arch packaging conventions and delegates building, repository databases, signing, and publication to Ahriman.

## Initial scope

| Dimension | Current target |
| --- | --- |
| Git source | `Nymarea/pkgpool`, branch `main` |
| Ahriman repository | `nymarea-stable` |
| Architecture | `x86_64` |
| Release tag | `nymarea-stable-x86_64` |
| Build image | `ghcr.io/arcan1s/ahriman:2.24.0` |
| Runner | Dedicated self-hosted Linux x86_64 runner |
| Build isolation | Ahriman/devtools clean build |
| Signing | Repository database signature |
| Package sources | Empty at bootstrap |

The build and initialization workflows are not operational until the runner, persistent state, active config, GitHub token, and GPG key have been provisioned.

## One shared source tree

```text
packages/
└── <pkgbase>/
    ├── PKGBUILD
    ├── files/       # optional
    └── patches/     # optional
```

One directory represents one PKGBUILD package base. Its name must match the `pkgbase` from `makepkg --printsrcinfo`. Split outputs stay together. Sources are not copied into channel- or architecture-specific trees.

`.SRCINFO` is optional here. Pacman clients consume repository databases, not source metadata. If committed, CI checks it against the PKGBUILD.

## Repository and Release identity

Ahriman selects the repository and architecture independently using its global `-r` and `-a` options.

| Channel | Ahriman repository | Architecture | Release tag |
| --- | --- | --- | --- |
| Stable | `nymarea-stable` | `x86_64` | `nymarea-stable-x86_64` |
| Testing (future) | `nymarea-testing` | `x86_64` | `nymarea-testing-x86_64` |
| Stable (future) | `nymarea-stable` | `aarch64` | `nymarea-stable-aarch64` |
| Testing (future) | `nymarea-testing` | `aarch64` | `nymarea-testing-aarch64` |

The GitHub repository remains `Nymarea/pkgpool`. Ahriman's `use_full_release_name = yes` setting makes release identity include both repository name and architecture. Each release is reserved exclusively for Ahriman-managed pacman assets.

## Architecture and `any`

- `x86_64` is the only enabled target at bootstrap.
- `aarch64` is reserved for a future compatible Arch-derived environment; it is not an officially supported architecture of Arch Linux itself.
- A PKGBUILD must list only architectures its sources and packaging actually support.
- `arch=('any')` means the artifact is architecture-independent. It is not a third pacman architecture or a separate repository.
- An `any` package is built once. A future aarch64 repository must explicitly receive/import the same artifact; do not assume an x86_64 Ahriman build automatically populates another architecture repository.

Themes, icon sets, fonts, static data, and portable scripts are common `any` packages. Compiled architecture-specific binaries and libraries are not.

## Channels

Channels are separate binary repositories, not separate Git branches. `main` is the single source branch; Stable is the only enabled channel. Testing is reserved as another Ahriman repository.

The intended promotion invariant is to move the already-tested package archive from Testing to Stable, not rebuild it. Ahriman supports copying packages and metadata between local repositories, but the exact promotion process and signature behavior must be integration-tested before enabling this automation.

## Pull-request validation

```text
Pull request
    |
    v
Ephemeral GitHub-hosted Arch Linux container
    |
    +-- Bash syntax for repository scripts
    +-- makepkg --printsrcinfo
    +-- package-base and split-name checks
    +-- optional .SRCINFO consistency
    +-- namcap
    |
    v
Validation only (no secrets, persistent state, or publish access)
```

PKGBUILDs are executable Bash. Validation therefore runs in a disposable, unprivileged environment.

## Trusted initialization and publication

```text
One-time workflow_dispatch
    |
    v
Dedicated self-hosted runner (label: pkgpool)
    |
    +-- Ahriman service-setup
    +-- repository database signing setup
    +-- config validation
    |
    v
Persistent Ahriman state

Trusted push to main
    |
    v
Dedicated self-hosted runner
    |
    v
Docker: ghcr.io/arcan1s/ahriman:2.24.0
    |
    +-- /var/lib/ahriman          persistent Ahriman state
    +-- /etc/ahriman.ini.d/...    read-only config override
    +-- /workspace/packages      read-only package sources
    +-- /run/ahriman/gnupg       persistent GnuPG home
    |
    v
Ahriman -r nymarea-stable -a x86_64
    |
    +-- register changed local PKGBUILDs
    +-- refresh build package databases
    +-- build with devtools
    +-- update and sign repository database
    +-- UploadTrigger publishes GitHub release assets
    |
    v
Nymarea/pkgpool: nymarea-stable-x86_64
```

Local PKGBUILDs are manually managed by Ahriman. The workflow explicitly re-registers changed local package-base directories; it does not assume remote Git pull automatically discovers or registers them.

The workflow handles additions and updates. Deleting a package PKGBUILD is rejected until a separate reviewed retirement procedure is implemented.

## State, signing, and security

The following data stays outside Git: Ahriman state and databases, active Ahriman configuration, GnuPG home, and GitHub API token.

The official Ahriman image uses UID/GID `643`. Host mounts must be accessible to that identity. The build workflow uses Docker `--privileged` for devtools mount and cgroup operations; run it only on an isolated VM.

Ahriman 2.24.0 documents that its GPG signing integration does not support passphrase-protected keys. Protect the unencrypted signing key with host isolation, restrictive permissions, and controlled backups.

A concurrency group prevents simultaneous jobs from mutating the same Ahriman state.

## Non-goals

The bootstrap does not include Testing publication/promotion, aarch64 builds or `any` artifact import, a keyring package, web UI, multiple runners, custom repository database code, or automatic package retirement.

## References

- [Ahriman configuration](https://ahriman.readthedocs.io/en/stable/configuration.html)
- [Ahriman command-line reference](https://ahriman.readthedocs.io/en/stable/command-line.html)
- [Ahriman Docker image](https://ahriman.readthedocs.io/en/stable/faq/docker.html)
- [Ahriman general FAQ](https://ahriman.readthedocs.io/en/stable/faq/general.html)
- [Arch Linux PKGBUILD](https://wiki.archlinux.org/title/PKGBUILD)
- [Arch Linux .SRCINFO](https://man.archlinux.org/man/SRCINFO.5.en)
