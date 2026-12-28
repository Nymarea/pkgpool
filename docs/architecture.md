# pkgpool architecture

## Purpose and invariants

pkgpool is the source-of-truth Git repository and automation entry point for Nymarea's pacman-compatible binary repositories. Ahriman 2.24.0 manages package builds, repository databases, and the GitHub Release upload trigger. pkgpool performs detached signing and signature verification explicitly before invoking that upload trigger.

The architecture separates package sources, authoritative Repository State, disposable Build Cache, and ephemeral compute.

1. Repository State is authoritative; Build Cache is optional.
2. A failed build never changes the canonical State tag.
3. PKGBUILD execution never receives the repository signing key.
4. The publish job never executes PKGBUILDs.
5. State and Cache images are independently verifiable.
6. State snapshots are immutable; mutable `:main` is a promotion pointer.
7. Only one workflow may mutate `nymarea-stable/x86_64` at a time.
8. GitHub Actions Cache is not used as persistent storage.

## Initial scope

| Dimension | Current target |
| --- | --- |
| Git source | `Nymarea/pkgpool`, branch `main` |
| Ahriman repository | `nymarea-stable` |
| Architecture | `x86_64` |
| Release tag | `nymarea-stable-x86_64` |
| Ahriman runtime | `ghcr.io/arcan1s/ahriman@sha256:2a0f935c3e4638097e63d19a156b2b19456f4fe1f21f6303648272f3fc38b7ba` (2.24.0) |
| State image | `ghcr.io/nymarea/pkgpool-state` |
| Cache image | `ghcr.io/nymarea/pkgpool-build-cache` |
| Runner | Ephemeral GitHub-hosted `ubuntu-24.04` |
| Signing | Package archives and repository database signatures |
| Package sources | Empty at bootstrap |

The Ahriman image is pinned by digest. Upgrade it deliberately after reviewing release notes and testing State/Cache compatibility.

## Source tree and repository identity

```text
packages/
└── <pkgbase>/
    ├── PKGBUILD
    ├── files/       # optional tracked local sources
    └── patches/     # optional patches
```

One directory represents one PKGBUILD package base. Its name must match `pkgbase` from `makepkg --printsrcinfo`. Split outputs stay together. Sources are not copied into channel- or architecture-specific trees.

Channels are separate Ahriman repositories, not separate Git branches. `main` remains the single source branch.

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

## Ahriman filesystem model

The Ahriman root remains `/var/lib/ahriman`. We do not change its internal layout or introduce symlinks to simulate a different root. State and Cache are separated only at the OCI-image boundary; during build and restore, all paths return to their normal Ahriman locations.

```text
/var/lib/ahriman/
├── ahriman.db
├── archive/
│   ├── packages/              # authoritative built package archive
│   └── repos/                 # optional repository snapshots
├── repository/
│   └── nymarea-stable/x86_64/ # repository metadata and package symlinks
├── .config/
│   └── ahriman/               # generated Ahriman service configuration
├── chroot/
│   └── nymarea-stable/        # one devtools chroot per Ahriman repository
├── cache/                     # local PKGBUILD and VCS cache
├── pacman/
│   └── nymarea-stable/x86_64/ # pacman database cache
└── packages/
    └── nymarea-stable/x86_64/ # transient prebuilt-package queue
```

Lifecycle distinctions:

- `archive/packages` is common to repositories and architectures and stores the actual package files.
- `archive/repos` is used for repository snapshots when configured.
- `repository/<repo>/<arch>` contains repository metadata and symlinks into `archive/packages`.
- `chroot/<repo>` is one devtools chroot per Ahriman repository, shared across package bases and architectures for that repository.
- `cache` is common across repositories and architectures.
- `pacman/<repo>/<arch>` is repository/architecture-specific.
- `packages/<repo>/<arch>` is a temporary prebuilt-package queue handled by Ahriman's update process.

The archive and repository trees are a single consistency unit. Their symlinks must be preserved; do not copy only one of them.

## Lifecycle domains

### Source

Git contains PKGBUILDs, tracked package files, configuration examples, workflows, scripts, and documentation. No package archives, active runtime state, credentials, or private signing keys belong in Git.

### Repository State

OCI image: `ghcr.io/nymarea/pkgpool-state`

The authoritative State image contains:

- `ahriman.db`;
- `archive/packages` and `archive/repos`;
- `repository/`;
- generated `.config/ahriman/`.

It excludes:

- `chroot/`, `cache/`, and `pacman/` (separate Build Cache);
- `packages/<repo>/<arch>/` (transient queue; it must be empty before snapshot);
- GnuPG home, GitHub credentials, active publish configuration, and secrets.

The image is based on `scratch`, has no entrypoint or runtime, and preserves Ahriman's expected UID/GID `643:643` for State data. Its Dockerfile uses separate OCI layers for the database, package archive, repository metadata, and generated configuration. Each data layer has an 8 GiB preflight guard. The image is assembled from a streamed tar build context to avoid staging another complete copy of large archives on the runner.

State manifest schema 2 records `kind=state`, Ahriman version and exact pinned image digest, repository/architecture inventory, source commit, workflow run, and stage. The verifier accepts the existing schema-1 monolithic image only for the one-time migration.

### Build Cache

OCI image: `ghcr.io/nymarea/pkgpool-build-cache`

The optional Cache image contains:

- `chroot/<repo>`: devtools build environment;
- `cache/`: local PKGBUILD and VCS cache;
- `pacman/<repo>/<arch>`: local pacman database caches.

It never contains `ahriman.db`, package archives, repository metadata, generated service configuration, GPG home, or credentials.

The Cache is optional. A missing, invalid, incompatible, or oversized Cache must not invalidate Repository State or block publication. If no compatible Cache is available, Ahriman prepares a fresh environment. The restored chroot is reused for every selected package base in one workflow run; it is not cleaned between packages.

The chroot contains a complete devtools root filesystem with mixed file ownership. Its OCI layer must preserve original numeric ownership; do not apply a blanket `--chown` to the chroot contents. The Cache image itself is private because it may contain cached source material.

### Transient data

`packages/<repo>/<arch>` is Ahriman's staging queue for prebuilt packages. It is not persisted in either image. Candidate creation fails closed if any pending entries remain.

## One-time migration from the current State image

The current canonical State image uses schema 1 and may contain the complete Ahriman tree, including chroot/cache/pacman.

On the first build after this split:

1. Restore the legacy State image and verify its schema-1 manifest.
2. Attempt to restore a compatible Cache image.
3. If no Cache image exists or it is unusable, preserve the legacy `chroot/`, `cache/`, and `pacman/` paths for the current build.
4. If a valid Cache image exists, replace the duplicate legacy cache paths with the Cache image contents.
5. Build packages with Ahriman using its normal filesystem layout.
6. Publish a schema-2 State candidate and, if it passes the size and secret checks, a Cache candidate.
7. After Release verification, promote the immutable State snapshot and then best-effort promote Cache.

This is a one-way migration. Once schema-2 State is canonical, missing Cache data is treated as a cache miss and rebuilt.

## OCI images and tags

Two private GHCR packages are used:

- `ghcr.io/nymarea/pkgpool-state`
- `ghcr.io/nymarea/pkgpool-build-cache`

State tags:

- `:main`: last successfully published State;
- `:candidate-<run-id>-<attempt>`: unsigned candidate from the build job;
- `:snapshot-<run-id>-<attempt>`: immutable post-publication State, or the initial State.

Cache tags:

- `:main`: last promoted compatible Cache;
- `:candidate-<run-id>-<attempt>`: Cache produced by the current build;
- `:snapshot-<run-id>-<attempt>`: immutable Cache promoted after successful State publication.

State and Cache have independent manifests. Cache manifests record the exact Ahriman image digest, so a cache from another runtime image is rejected. Credentials are never stored in either image or manifest.

## Build and publication flow

```text
Pull request
  └─ Validate sources in a disposable Arch container (no secrets)

Trusted push to main / workflow_dispatch
  └─ Build Candidate job on ephemeral ubuntu-24.04
      ├─ Restore and verify Repository State :main
      ├─ Select package bases from the last successful source commit
      ├─ Stop immediately when the selection is empty
      ├─ Restore optional Build Cache :main only when packages need building
      ├─ Migrate legacy cache paths if needed
      ├─ Log out of GHCR before executing PKGBUILD code
      ├─ Build all selected bases with one shared chroot
      ├─ Log in to GHCR after builds
      ├─ Push optional Cache candidate
      └─ Push required State candidate
          |
          v
      Publish job on a fresh ubuntu-24.04 runner
      ├─ Restore and verify State candidate
      ├─ Import temporary GPG key
      ├─ Sign canonical database and every package archive
      ├─ Verify every detached signature locally
      ├─ Run UploadTrigger
      ├─ Verify Release assets
      ├─ Push immutable State snapshot
      ├─ Advance State :main
      └─ Best-effort Cache snapshot and :main promotion
```

The build profile omits signing and UploadTrigger. The publish profile configures the GitHub UploadTrigger only. The publish job deliberately does **not** call `repo-sign`: in this Ahriman configuration that command can execute configured build triggers, including UploadTrigger, before pkgpool has verified all signatures. Instead, `scripts/sign-package-archives.sh` signs the canonical `nymarea-stable.db` path and every package archive, `scripts/verify-repository-signatures.sh` verifies the database and package signatures, and only then does the job invoke `repo-triggers ahriman.core.upload.UploadTrigger` exactly once. It also avoids `repo-update`, which can initiate package builds.

## Promotion, consistency, and recovery

A workflow-level concurrency group serializes State writers. Package diffs are derived from the source commit recorded in the last successfully published State, not only from `github.event.before`; this prevents coalesced pending runs from losing package changes. Manual `package_bases=all` advances the source watermark to the current commit. A manual build of only selected package bases deliberately retains the previous watermark, so unselected changes remain pending for a later automatic build. This can rebuild already selected packages on that later run, but avoids silently losing package updates without introducing per-package watermark state.

GitHub Releases and GHCR tag promotion are not one atomic transaction. The workflow therefore:

1. creates a unique candidate;
2. signs the canonical database and all package archives, uploads the assets, and verifies asset names and GitHub-reported SHA-256 digests against the local candidate;
3. pushes an immutable post-publication State snapshot;
4. advances State `:main`;
5. promotes Cache only after State promotion.

If Release upload fails, State `:main` remains unchanged. If State snapshot or promotion fails after Release upload, the public Release may be newer than canonical State; recover by reconciling Ahriman State and Release assets before advancing the pointer. Cache promotion is best-effort and must never invalidate a successful repository publication.

Never overwrite immutable tags. Retain the current and previous known-good State snapshots. Candidate tags can be cleaned after their workflow is complete and the final snapshot is verified.

## Size and runner limits

GHCR's per-layer limit is 10 GB. Each independently copied State data layer has a conservative 8 GiB guard. State is authoritative: if any State layer exceeds its guard, publication fails closed and no directory is silently omitted. Build Cache is imported as one filesystem layer with a combined 8 GiB guard across chroot, source cache, and pacman cache. Cache is optional: if the combined layer exceeds its guard, Cache publication is skipped and the repository build may still succeed.

The GitHub-hosted runner also has finite disk capacity. The State publisher preflights free space against roughly twice the State data size plus a 1 GiB reserve; Cache publication is skipped unless the Cache size plus a 2 GiB reserve fits. Streaming tar archives avoids an extra explicit staging copy, but Docker still needs local storage to receive and construct image layers. The first real package build must measure State size, Cache size, peak disk use, build duration, and upload time. This design does not promise unlimited storage or compute.

## Security boundaries

- Validate jobs: contents read only; no secrets, GHCR write access, or privileged Docker.
- Build job: runs trusted-after-merge PKGBUILDs on an ephemeral runner; no GPG key and no Release Contents write permission. GHCR login is removed before package execution and restored only for candidate upload.
- Publish job: has the signing key and Release write permission; does not execute PKGBUILDs.
- GPG home exists only in temporary Publish-runner storage and is deleted afterward.
- Job permissions are minimal and concurrency serializes State mutation.
- Ahriman requires privileged container operation for devtools mount/chroot operations. This is confined to the disposable GitHub-hosted runner, never a self-hosted machine.

Ahriman 2.24.0's GPG integration does not support passphrase-protected keys. Use a dedicated unencrypted repository key, restrict the Actions secret to the publish job, protect recovery copies, and rotate the key if exposure is suspected.

## Non-goals

The bootstrap does not enable Testing publication/promotion, aarch64 builds, `any` artifact import into another architecture repository, automatic package retirement, a custom pacman database implementation, a web UI, or guaranteed operation for state exceeding hosted-runner disk/layer limits.

## Upstream references

- [Ahriman documentation](https://ahriman.readthedocs.io/en/stable/) — filesystem layout and trigger configuration; [Ahriman 2.24.0 command reference](https://ahriman.readthedocs.io/en/stable/command-line.html) documents `repo-sign`, `repo-triggers`, and `repo-update`. The publish job uses `repo-triggers` only after explicit signing and verification; it deliberately avoids both `repo-sign` (which can trigger upload before verification in this configuration) and the build-capable `repo-update`. The runtime is pinned to Ahriman 2.24.0 by image digest.
- [Docker `image import`](https://docs.docker.com/reference/cli/docker/image/import/) — accepts a filesystem tar stream on standard input and documents the need to preserve ownership when creating the archive.
- [Docker `container export`](https://docs.docker.com/reference/cli/docker/container/export/) — exports a container filesystem as a tar archive for selective restoration.
