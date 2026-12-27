# pkgpool architecture

## Purpose and trust boundaries

pkgpool is the source-of-truth Git repository and automation entry point for Nymarea's pacman-compatible binary repositories. Ahriman manages package builds, repository databases, signing, and GitHub Releases publication.

The design separates four responsibilities:

| Responsibility | System | Durable? |
| --- | --- | --- |
| Package source and workflow definitions | GitHub repository `Nymarea/pkgpool`, branch `main` | Yes |
| Build compute | GitHub-hosted `ubuntu-24.04` runner | No; ephemeral |
| Ahriman working state | Private GHCR OCI image `ghcr.io/nymarea/pkgpool-state` | Yes |
| Client distribution | GitHub Releases | Yes |

No self-hosted runner, personal VM, Actions Cache, or long-lived runner disk is part of the target architecture.

## Initial scope

| Dimension | Current target |
| --- | --- |
| Git source | `Nymarea/pkgpool`, branch `main` |
| Ahriman repository | `nymarea-stable` |
| Architecture | `x86_64` |
| Release tag | `nymarea-stable-x86_64` |
| Ahriman runtime | `ghcr.io/arcan1s/ahriman@sha256:2a0f935c3e4638097e63d19a156b2b19456f4fe1f21f6303648272f3fc38b7ba` (2.24.0) |
| State image | `ghcr.io/nymarea/pkgpool-state` |
| Runner | Ephemeral GitHub-hosted `ubuntu-24.04` |
| Signing | Repository database signature |
| Package sources | Empty at bootstrap |

The Ahriman image is pinned by digest rather than a moving tag. Upgrade it deliberately after reviewing release notes and testing state compatibility.

## Source tree and repository identity

```text
packages/
└── <pkgbase>/
    ├── PKGBUILD
    ├── files/       # optional
    └── patches/     # optional
```

One directory represents one PKGBUILD package base. Its name must match `pkgbase` from `makepkg --printsrcinfo`. Split outputs stay together. Sources are not copied into channel- or architecture-specific trees.

Channels are separate Ahriman repositories, not separate Git branches. Stable is the only enabled channel. Testing is reserved.

| Channel | Ahriman repository | Architecture | Release tag |
| --- | --- | --- | --- |
| Stable | `nymarea-stable` | `x86_64` | `nymarea-stable-x86_64` |
| Testing (future) | `nymarea-testing` | `x86_64` | `nymarea-testing-x86_64` |
| Stable (future) | `nymarea-stable` | `aarch64` | `nymarea-stable-aarch64` |
| Testing (future) | `nymarea-testing` | `aarch64` | `nymarea-testing-aarch64` |

The GitHub repository remains `Nymarea/pkgpool`. Ahriman's `use_full_release_name = yes` setting gives each repository/architecture pair its own Release tag. These Releases are reserved for Ahriman-managed pacman assets.

## Architecture-independent packages

- `x86_64` is the only enabled target at bootstrap.
- `aarch64` is reserved for a future compatible Arch-derived environment; it is not an officially supported architecture of Arch Linux itself.
- A PKGBUILD must list only architectures its sources and packaging actually support.
- `arch=('any')` means the artifact is architecture-independent. It is not a third pacman architecture or a separate repository.
- An `any` package is built once. A future aarch64 repository must explicitly receive/import the same artifact; an x86_64 Ahriman build does not automatically populate another architecture repository.

## Shared Ahriman state

The OCI state image represents the **entire** `/var/lib/ahriman` tree, not one repository or architecture. Ahriman stores both shared data (database, archive, cache, and chroot) and repository/architecture-scoped data below this root. Splitting state images by channel or architecture would duplicate shared data and create consistency problems.

The state image is a data-only OCI image:
- based on `scratch`;
- contains only `/var/lib/ahriman` and a small metadata manifest;
- has no entrypoint, runtime, volume declaration, token, or private GPG home;
- preserves Ahriman's numeric ownership as UID/GID `643:643`.

The manifest records schema version, Ahriman version, repository/architecture inventory, source commit, workflow run, and state stage. Immutable run-specific tags provide rollback points. The mutable `:main` tag is advanced only after the final signed repository state has been published successfully.

## Build and publish trust separation

```text
Pull request
  |
  v
Ephemeral Arch validation container
  +-- shell syntax, actionlint, makepkg metadata, namcap
  +-- no secrets, no persistent state, no publication permissions

Trusted push to main
  |
  v
GitHub-hosted ubuntu-24.04: build-candidate job
  +-- pull state image :main
  +-- restore /var/lib/ahriman
  +-- run Ahriman with build-only config
  +-- no GPG key and no Release-write permission
  +-- push candidate-<run-id>-<attempt> to GHCR
  |
  v
GitHub-hosted ubuntu-24.04: publish job
  +-- restore candidate state
  +-- import GPG key into temporary runner storage
  +-- run Ahriman repo-update with signing and UploadTrigger
  +-- publish nymarea-stable-x86_64 Release assets
  +-- push immutable snapshot-<run-id>-<attempt>
  +-- advance GHCR :main only after snapshot push succeeds
```

The build job must not receive `PKGPOOL_GPG_PRIVATE_KEY` or a token with GitHub Contents write permission. Its `GITHUB_TOKEN` is limited to reading source and reading/writing the state package. The publish job receives the GPG key and Contents/Packages write permissions, but it does not run PKGBUILD build functions.

PKGBUILDs are executable Bash and may execute arbitrary commands. Pull-request validation is therefore unprivileged and secretless. Only trusted changes merged to `main` reach the privileged devtools build container. The Ahriman container needs elevated capabilities for devtools mount/cgroup operations; the runner is ephemeral, and the token is not mounted into the build container.

## State consistency and recovery

A workflow-level concurrency group serializes all state writers. The build job derives its package diff from the source commit recorded in the last successfully published state, not solely from `github.event.before`. This avoids losing package changes when GitHub replaces pending runs in a concurrency group.

The candidate tag is not the canonical state. If publication fails, `:main` remains at the last successful state. A later run can rebuild from that state. The publish job writes an immutable snapshot first and updates `:main` second. Keep recent snapshots according to a documented retention policy; do not delete the current or previous known-good snapshot.

The state publisher checks the state size against a conservative 9 GiB ceiling, below GHCR's 10 GB per-layer limit. GitHub-hosted runner disk is also finite. The first real package build must measure state size, peak disk use, and upload time. This architecture is conditional on those measurements fitting the hosted runner; it does not promise unlimited storage or compute.

## Signing and secrets

The private key is imported from the Actions secret `PKGPOOL_GPG_PRIVATE_KEY` into a temporary GnuPG home for the publish job only. It is never stored in Git, the state image, or a workflow artifact. The publish configuration references the signing fingerprint through `PKGPOOL_GPG_KEY`. Initial state setup and package building do not receive the private key.

Ahriman 2.24.0 documents that its GPG integration does not support passphrase-protected keys. The dedicated repository key must therefore be unencrypted. This is a security trade-off: limit access to the GitHub secret, protect recovery copies, and rotate the key if exposure is suspected.

The state snapshot step scans for the current GitHub token and private-key armor markers and fails closed if either appears in the state tree. Do not weaken this check to make a snapshot pass.

## Channels and future promotion

Testing and aarch64 are reserved, not enabled. The intended promotion invariant is to move an already-tested package archive from Testing to Stable rather than rebuild it. Ahriman supports copying packages and metadata between local repositories, but the exact promotion and signature behavior must be integration-tested before enabling it.

## Non-goals

The bootstrap does not include Testing publication/promotion, aarch64 builds or `any` artifact import, a keyring package, web UI, multiple runners, custom repository database code, automatic package retirement, or guaranteed operation for state exceeding hosted-runner disk/layer limits.

## References

- [Ahriman Docker image](https://ahriman.readthedocs.io/en/stable/faq/docker.html)
- [Ahriman configuration](https://ahriman.readthedocs.io/en/stable/configuration.html)
- [Ahriman command-line reference](https://ahriman.readthedocs.io/en/stable/command-line.html)
- [GitHub-hosted runners](https://docs.github.com/en/actions/using-github-hosted-runners/about-github-hosted-runners)
- [GitHub Container Registry](https://docs.github.com/en/packages/working-with-a-github-packages-registry/working-with-the-container-registry)
- [Arch Linux PKGBUILD](https://wiki.archlinux.org/title/PKGBUILD)
