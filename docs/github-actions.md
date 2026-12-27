# GitHub Actions setup and operations

## Overview

pkgpool uses GitHub-hosted `ubuntu-24.04` runners. They are disposable; no host directories or runner disks are expected to persist between runs.

The private GHCR image `ghcr.io/nymarea/pkgpool-state` is the canonical persistent Ahriman state store. GitHub Releases are the public pacman distribution endpoint. Actions Cache is not used for state.

## Required repository configuration

### Actions variable

Create this repository variable:

| Name | Value |
| --- | --- |
| `PKGPOOL_GPG_KEY` | Full fingerprint of the repository signing key |

### Actions secret

Create this repository secret:

| Name | Value |
| --- | --- |
| `PKGPOOL_GPG_PRIVATE_KEY` | Complete unencrypted ASCII-armored private key, including BEGIN/END lines |

Ahriman 2.24.0 does not support passphrase-protected signing keys. Use a dedicated repository key, not a personal key. The private key is imported into a temporary GnuPG home only in the publish job.

The workflows use the automatically provided `GITHUB_TOKEN`; no personal access token is required. Job permissions are scoped:
- validation: `contents: read`;
- build candidate: `contents: read`, `packages: write`;
- publish: `contents: write`, `packages: write`;
- initialization: `contents: read`, `packages: write`.

### GHCR package access

The OCI image name is `ghcr.io/nymarea/pkgpool-state`. The Dockerfile labels it with the source repository `https://github.com/Nymarea/pkgpool`.

After the first initialization, open the package's GitHub Packages settings and verify:
- visibility is **Private**;
- `Nymarea/pkgpool` has Actions access with read and write permissions.

Do not make the state image public. It contains Ahriman's working database, cached sources, archives, and build state even though it must not contain credentials.

## One-time initialization

1. Open **Actions → Initialize Ahriman state**.
2. Run the workflow on `main`.
3. Confirm the job creates `ghcr.io/nymarea/pkgpool-state:main` and a run-specific immutable snapshot tag.
4. Confirm the GHCR package is private and grants the repository Actions access.

Initialization refuses to overwrite an existing state image. It initializes an empty Ahriman root with the build-only configuration and no signing key, then writes an `initialized` state snapshot. The first build run will build all package bases because the initialized manifest intentionally has no successful source commit.

Do not rerun initialization to repair a failed build. Restore a known-good snapshot or investigate the existing state first.

## Build and publication

A trusted push to `main` that changes `packages/**` starts the Stable x86_64 workflow. The workflow can also be started manually with:
- `package_bases=all` to build every package base;
- a space-separated list of package bases to build selected packages.

The build job restores the current state and computes changes against the last successful source commit stored in its manifest. This catches changes skipped when GitHub coalesces pending concurrency runs.

The publish job runs only after a candidate state has been created. It imports the signing key, runs Ahriman's repository update with the publish profile, and uploads Release assets to `nymarea-stable-x86_64`. Only after that succeeds does it publish an immutable state snapshot and move `:main`.

Package deletions are rejected. A package retirement process must be designed and reviewed separately.

## State image and retention

Tags:
- `:main`: current canonical state;
- `:candidate-<run-id>-<attempt>`: output of the build-only job, awaiting publication;
- `:snapshot-<run-id>-<attempt>`: immutable post-publication state, or the initial `initialized` state.

Keep at least the current and previous known-good snapshots. Candidate tags can be removed after the corresponding workflow has completed and the final snapshot is verified. GHCR storage and bandwidth policies can change; review current GitHub Packages terms periodically.

The state publisher refuses state larger than 9 GiB because GHCR limits an individual layer to 10 GB. Hosted runner disk capacity is also finite. Measure real peak disk use and build duration before adding large packages. If the state or build exceeds the runner's available disk, this architecture needs a larger supported runner or a redesigned state layout; do not silently switch to Actions Cache.

## Failure and recovery

- **Build job fails:** the canonical `:main` state is unchanged. Fix the package/build issue and rerun.
- **Publish job fails before Release upload:** `:main` is unchanged. The candidate tag remains available for diagnosis, but the next normal run rebuilds from canonical state.
- **Release upload succeeds but state snapshot fails:** the public Release may be newer than the canonical state. Rerun the workflow and verify that the repository database and assets reconcile; do not manually advance `:main` without checking the Ahriman state.
- **State pull fails:** check package visibility, repository Actions access, and the workflow's `packages: read` permission.
- **GPG import or signature fails:** verify the secret contains the complete private-key armor and that `PKGPOOL_GPG_KEY` is the matching full fingerprint.
- **Release upload fails:** verify the workflow's `contents: write` permission and that the Ahriman Release is not being used for unrelated assets.
- **State exceeds size guard:** do not remove Ahriman directories arbitrarily. Inspect the state composition and plan a deliberate storage redesign.

## Local validation

On Arch Linux:

```sh
bash -n scripts/*.sh
find scripts/state -type f -name '*.sh' -print0 | xargs -0 -n1 bash -n
bash scripts/validate-packages.sh
```

The GitHub validation workflow additionally runs ShellCheck and actionlint.
