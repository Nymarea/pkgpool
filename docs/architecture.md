# pkgpool architecture

## Purpose and invariants

pkgpool is the source-of-truth Git repository and automation entry point for Nymarea's pacman-compatible binary repository. Ahriman 2.24.0 manages package builds, repository databases, repository signing through `repo-sign`, and GitHub Release synchronization through `repo-sync`. pkgpool handles CI trust separation, canonical package-archive signing, signature and Release verification, State/Cache persistence, and publication orchestration.

Core invariants:

1. Repository State is authoritative; Build Cache is optional and disposable.
2. A failed Build or Publish run never advances canonical State `:main`.
3. PKGBUILD execution never receives signing material, GHCR write access, or Release-write permission. Only the Ahriman `package-add --now` container receives the documented `SYS_ADMIN` capability and `/sys/fs/cgroup` bind mount; routine Ahriman commands do not, and Docker `--privileged` is never used.
4. The trusted Publish job never executes PKGBUILDs.
5. The public Release is verified before State promotion.
6. State writers are serialized by a shared concurrency group.
7. GitHub Actions Cache is not used as persistent storage.
8. A reviewed deletion of a package-base PKGBUILD is the explicit retirement signal; Build applies Ahriman removal to candidate State, and Publish reconciles stale pacman Release assets before promotion.

## Current scope

| Dimension | Current target |
| --- | --- |
| Git source | `Nymarea/pkgpool`, branch `main` |
| Ahriman repository | `nymarea-stable` |
| Architecture | `x86_64` |
| Release tag | `nymarea-stable-x86_64` |
| Ahriman runtime | Pinned by digest; version, image reference, and digest are sourced from `[ahriman]` in `config/pkgpool.toml` |
| State image | `[oci].state_image` in `config/pkgpool.toml` (`ghcr.io/nymarea/pkgpool-state`) |
| Cache image | `[oci].cache_image` in `config/pkgpool.toml` (`ghcr.io/nymarea/pkgpool-build-cache`) |
| Runner | Ephemeral GitHub-hosted `ubuntu-24.04` |
| Package bases | `bootc`, `nymarea-keyring` |

Testing and aarch64 are reserved, not published targets. The selected repository name, architecture, and Release tag are read from `config/pkgpool.toml` and validated as one explicit `repository.supported_targets` tuple. The Ahriman service UID/GID also come from this file. The Ahriman image is pinned by digest and must be upgraded deliberately after reviewing release notes and State/Cache compatibility.

## Source layout

```text
.github/agents/           Focused AI agent profiles
.github/workflows/        Validation, initialization, Build and Publish
config/ahriman/           Build-only and publish-only Ahriman profiles
config/pacman/            Client repository configuration
docs/                     Architecture, operations, security and usage guides
oci/                      State and optional Build Cache image definitions
packages/<pkgbase>/       One directory per PKGBUILD package base
scripts/                  Build, signing, State, installation and validation helpers
AGENTS.md                 Repository-wide AI coding instructions
```

One directory represents one PKGBUILD package base. Its name must match `pkgbase` from `makepkg --printsrcinfo`. Split outputs stay together. Sources are not copied into channel- or architecture-specific trees.

## Ahriman filesystem and persistence

Ahriman uses its normal root at `/var/lib/ahriman`; pkgpool does not modify its internal directory layout or use symlinks to simulate a different root.

The persistent State image contains authoritative database and repository data:

- `ahriman.db`;
- `archive/packages` and `archive/repos`;
- `repository/`;
- generated `.config/ahriman/`.

It excludes build-only caches and credentials.

The optional Build Cache image contains:

- `chroot/<repo>`: devtools build environment;
- `cache/`: local PKGBUILD and VCS cache;
- `pacman/<repo>/<arch>`: local pacman database caches.

It never contains the database, package archives, repository metadata, GPG home, or credentials. Cache manifests bind the cache to the exact Ahriman image digest. If Cache is missing, incompatible, invalid, or oversized, the build prepares a fresh environment; State remains authoritative.

The transient `packages/<repo>/<arch>` queue must be empty before a State candidate is created. Archive and repository trees are a consistency unit; preserve symlinks between them.

A short-lived Actions transfer artifact may carry the three Cache roots beside Repository State so the trusted publisher can stage the optional Cache candidate. This transfer envelope is untrusted and is not persisted as State: the State publisher uses an explicit allowlist and copies only `ahriman.db`, `archive/packages`, `archive/repos`, `repository`, and `.config/ahriman` into the State OCI image. Cache remains a separate OCI package and a disposable optimization.

State and Cache are separate private GHCR packages. State uses unique run-scoped snapshot tags plus the mutable `:main` promotion pointer. The scripts do not enforce registry-level tag immutability; operators must not repoint an existing snapshot tag. Cache uses equivalent candidate/snapshot/main tags but is always best-effort.

## Workflow trust boundaries

### Pull request validation

`validate.yml` runs static checks, package metadata validation, Ahriman profile validation, State/Cache tests, and security regression tests. It has `contents: read` and no production signing key or publication permission. It does not publish packages.

### Build candidate

`build-stable.yml` runs on a trusted push to `main` when build-relevant paths change, or through manual dispatch on `main`.

- Runs on an ephemeral GitHub-hosted runner.
- Restores and verifies canonical State `:main` and optionally restores Cache `:main`.
- Logs out of GHCR before executing any PKGBUILD code.
- Builds selected package bases using one shared devtools chroot.
- Has `contents: read` and `packages: read`; it cannot push GHCR images or Releases.
- Packages the resulting State into a short-lived Actions artifact and writes `candidate.json` containing schema version, package bases, source commit, head SHA, run ID, and run attempt.

The artifact is untrusted input even though the Build workflow runs from `main`. It must be validated and safely extracted before a privileged job uses it.

### Trusted publisher and candidate staging

`publish-stable.yml` is a trusted reusable workflow called by `build-stable.yml` only after the main-only Build job succeeds. It runs as a downstream job in the same workflow run, on separate ephemeral runners, and checks out the exact caller commit. The top-level Build workflow retains the shared State concurrency lock until reusable publication finishes.

The `stage-candidate` job:

- checks out the exact trusted caller commit with persisted credentials disabled;
- downloads the candidate artifact from the same workflow run and binds its run ID, attempt, and head SHA;
- validates candidate metadata schema, source commit, package-base syntax, duplicate selections, and disjoint update/retirement lists;
- safely extracts the State/Cache transfer envelope, rejecting traversal, non-canonical repository symlinks, links escaping their own Cache root, symlink-parent traversal, hard links, special files, unexpected paths, and resource-limit violations;
- validates the State tree and its configured Ahriman UID/GID permission contract before publishing the State OCI image; Cache roots are excluded from that image;
- runs in the `pkgpool-state` Environment, restricted to `main`;
- has `packages: write` only for publishing the candidate State and optional Cache to GHCR;
- does not execute PKGBUILDs or build commands.

### Signed Publish

The reusable workflow first runs `signing-preflight` in `pkgpool-publish`, restricted to `main`, to validate the explicitly passed repository Actions secret and central fingerprint before candidate State staging. The separate `publish` job also runs in `pkgpool-publish` and receives the same secret through the declared reusable-workflow interface; the public fingerprint is read from `config/pkgpool.toml`, not duplicated in GitHub Actions settings.

It restores and verifies the candidate, imports the key into a temporary GnuPG home, signs the canonical repository database and every package archive, verifies detached signatures locally, and only then invokes Ahriman's `repo-sync` command to synchronize the verified Release assets. It requires the Release asset inventory to match the local repository directory exactly, rejects stale extra or missing assets, and compares GitHub's reported SHA-256 digest for every asset with the local candidate. Only after successful Release verification does it publish a unique State snapshot and advance State `:main`. Cache promotion is best-effort and occurs afterward.

The publisher never executes PKGBUILDs. Do not replace the explicit signing/verification sequence with an Ahriman command that could trigger publication before verification.

## First-time State initialization

The initial State is created manually through **Actions → Initialize Ahriman state** on `main`. The workflow uses the `pkgpool-state` Environment and GHCR write access; it does not require the signing key. It refuses to overwrite an existing State.

Run initialization exactly once before the first package-changing Build. Normal Build requires canonical State to exist and fails closed if State is missing or malformed. Do not use initialization as a recovery mechanism.

## GitHub Environments and secrets

Both Environments must restrict deployments to `main`:

| Environment | Purpose |
| --- | --- |
| `pkgpool-state` | Initial State creation and trusted candidate staging |
| `pkgpool-publish` | Signed Release publication |

The private key is stored as repository Actions secret `PKGPOOL_REPOSITORY_SIGNING_KEY` and explicitly passed only to the trusted reusable publisher; it is not mapped into the credential-isolated Build job. The `pkgpool-publish` Environment remains a main-only deployment gate. The public fingerprint is the single-source value in `config/pkgpool.toml` (`[signing].public_key_fingerprint`). Remove obsolete `PKGPOOL_RELEASE_SIGNING_KEY` Environment and `PKGPOOL_GPG_PRIVATE_KEY` repository secrets after migration. Never put signing material in Git, artifacts, OCI images, Cache, Releases, or logs.

## Concurrency and promotion

The top-level Build workflow holds the `pkgpool-ahriman-state` concurrency group through the reusable Publish job; initialization uses the same group. Both use `queue: max` and `cancel-in-progress: false`, retaining up to 100 pending workflow runs. The lock is not released between Build and Publish because both are part of one workflow run. GitHub orders queued runs by queue-entry time, not necessarily event dispatch time; a full queue rejects further runs. Validation uses a separate group.

GitHub Releases and GHCR promotion are not one atomic transaction. The publisher therefore uses unique candidates and unique run-scoped snapshots, verifies the public Release before advancing State `:main`, and promotes Cache only after State succeeds. If Release upload succeeds but State promotion fails, the public Release may be newer than canonical State; reconcile State and Release assets before retrying.

Retain at least the current and previous known-good State snapshots. Do not reuse existing run-scoped snapshot tags; GHCR tag immutability is not enforced by the scripts.

## Package and platform policy

- `x86_64` is the only enabled target.
- PKGBUILDs must list only architectures their source and output support.
- `arch=('any')` means architecture-independent output; it is not a pacman architecture or repository channel.
- Package sources remain independent of repository channels and architectures.
- The current bootc PKGBUILD disables default features and enables `install-to-disk`. SELinux is roadmap-only and must not be enabled or linked until a separate system integration is approved.
- Additions and updates are selected from the diff since the canonical State source watermark. A partial manual build does not advance that watermark.
- Deleting a package-base PKGBUILD in a reviewed PR selects an Ahriman package retirement; deleting only a local source file does not.
- Retirement modifies only the isolated candidate State in the Build job. The trusted publisher remains the only component that signs, uploads Release assets, and advances canonical State.

## Resource limits

GHCR layers and GitHub-hosted runner disk are finite. State data layers have conservative 8 GiB guards; oversized State fails closed. Cache has an aggregate safety guard and can be skipped without invalidating repository publication. Docker still needs local storage for received and constructed layers even when tar contexts are streamed. Measure actual State size, Cache size, peak disk use, build duration, and upload time before adding large packages.

## Upstream

pkgpool uses [Ahriman](https://github.com/arcan1s/ahriman), an independent upstream Arch Linux repository manager. See its repository for license, authorship, and upstream notices.
