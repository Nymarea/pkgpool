# GitHub Actions setup and operations

## Runners and persistent storage

All workflows use GitHub-hosted ephemeral runners. The build and publish jobs use `ubuntu-24.04`. No personal VM, self-hosted runner, persistent host directory, or GitHub Actions Cache is required.

Two private GHCR packages are used:

- `ghcr.io/nymarea/pkgpool-state`: authoritative Ahriman Repository State.
- `ghcr.io/nymarea/pkgpool-build-cache`: optional devtools, PKGBUILD/VCS, and pacman Cache.

GitHub Releases remain the public pacman distribution endpoint.

See [signing keys and pacman keyring](key-management.md) for key generation, GitHub configuration, trust bootstrap, and rotation. If you are deploying a fork, follow the [forking guide](forking.md) before enabling workflows.

## Required GitHub Environments

Create both GitHub Environments under **Settings → Environments** and restrict deployments to the `main` branch only.

| Environment | Used by | Required configuration |
| --- | --- | --- |
| `pkgpool-state` | Candidate State staging and manual State initialization | Deployment branch restriction: `main` |
| `pkgpool-publish` | Signed Release publication | Deployment branch restriction: `main`; environment secret below |

Add this Environment secret to **`pkgpool-publish`**:

| Type | Name | Value |
| --- | --- | --- |
| Environment secret | `PKGPOOL_RELEASE_SIGNING_KEY` | Complete ASCII-armored private key, including BEGIN/END lines |

Keep the public fingerprint as a repository variable:

| Type | Name | Value |
| --- | --- | --- |
| Repository variable | `PKGPOOL_GPG_KEY` | Full 40-character primary-key fingerprint |

After confirming the Environment secret is present, remove the legacy repository secret `PKGPOOL_GPG_PRIVATE_KEY`. Never duplicate private key material in a repository-level secret. Do not paste it into issues, PRs, chat, logs, or repository files.

The private key is consumed only by the protected Publish job. Ahriman 2.24.0 requires an unencrypted exported key for non-interactive signing; use a dedicated repository key and keep an encrypted offline backup.

The workflows use the automatically provided `GITHUB_TOKEN`; no personal access token is required. Job permissions are scoped:

- validation: `contents: read`;
- build candidate: `contents: read`, `packages: read`;
- candidate staging: `actions: read`, `contents: read`, `packages: write`;
- publish: `contents: write`, `packages: write`;
- initialization: `contents: read`, `packages: write`.

The Build job never receives signing material or GHCR write access. The separate trusted publisher checks out `main`, validates the completed Build run's artifact metadata, and does not execute PKGBUILD build functions.

## GHCR package access

The OCI image names are:

- `ghcr.io/nymarea/pkgpool-state`
- `ghcr.io/nymarea/pkgpool-build-cache`

Both Dockerfiles label their image with source repository `https://github.com/Nymarea/pkgpool`.

After each package is created, open its GitHub Packages settings and verify:

- visibility is **Private**;
- `Nymarea/pkgpool` has Actions access with read and write permissions.

The State package is created by initialization. The Cache package is created by the first successful build whose Cache passes the size and secret checks. Cache creation can be skipped when a cache layer exceeds the safety limit.

Do not make either package public. State contains Ahriman's database and package archives; Cache contains cached sources and a devtools root filesystem. Neither image may contain credentials.

## First State initialization

Configure the `pkgpool-state` Environment before initialization. The signing key is not needed to initialize an empty State. Configure `pkgpool-publish` before the first package publication; do not start a package-changing build until its signing secret is in place.

The first trusted package push to `main` can initialize the State automatically. The build workflow:
1. attempts to restore `ghcr.io/nymarea/pkgpool-state:main`;
2. if and only if the State manifest is absent, verifies that the public Stable Release tag does not exist;
3. initializes an empty Ahriman root with the build-only configuration and publishes an immutable initial snapshot plus `:main`;
4. continues with package selection and build.

This automatic path is fail-closed. A missing State after the public Release exists is a recovery incident, not permission to reset repository history. An inaccessible or malformed State also causes the workflow to fail rather than initialize over it.

You may instead run **Actions → Initialize Ahriman state** manually before the first package push. It creates the same empty, unsigned State without requiring the signing key, but it does require the `pkgpool-state` Environment. The initialization script refuses to overwrite an existing State. It does not create the Build Cache package.

Do not rerun initialization to repair a failed build. Restore a known-good State snapshot or investigate the existing State first.

## Build and publication

A trusted push to `main` that changes `packages/**` starts the Stable x86_64 workflow. The workflow can also be started manually with:

- `package_bases=all` to build every package base;
- a space-separated list of package bases to build selected packages.

The build job:

1. restores and verifies Repository State `:main`;
2. selects package bases against the source commit recorded in the last successful State;
3. stops before downloading Cache when no package bases need building;
4. restores the optional Cache `:main` only when a build is required;
5. preserves legacy chroot/cache/pacman paths during the one-time schema-1 migration if no compatible split Cache is available;
6. logs out of GHCR before executing PKGBUILD code;
7. builds all selected package bases with one shared devtools chroot;
8. logs in to GHCR only after the package build, then pushes a State candidate and an optional Cache candidate.

For a manual run, `package_bases=all` advances the source watermark to the current commit. A manual run naming only selected package bases keeps the previous watermark, ensuring unselected package changes are picked up by a later push. This may rebuild the manually selected packages on that later run, which is an intentional simple and safe trade-off instead of maintaining per-package watermark metadata.

The Build job has no signing key and no GitHub Release write permission. The Ahriman container receives neither the GHCR login token nor the GitHub Release token.

The separate `workflow_run` Publish workflow (loaded from the default branch) restores the State candidate, imports the environment-scoped signing key, directly signs the canonical repository database and every package archive with GPG, cryptographically verifies all detached signatures, then runs only `repo-triggers ahriman.core.upload.UploadTrigger` with the publish profile. It verifies that every local repository asset exists in the expected GitHub Release and compares GitHub's server-reported SHA-256 digest for each asset with the local candidate before promotion. It intentionally does not run `repo-update`, because that command can initiate package builds. Only after Release verification does it publish an immutable State snapshot and advance State `:main`. Cache promotion is best-effort and happens afterward.

Package deletions are rejected. A package retirement process must be designed and reviewed separately.

## Tags and retention

State tags:

- `:main`: current canonical published State;
- `:candidate-<run-id>-<attempt>`: unsigned candidate awaiting publication;
- `:snapshot-<run-id>-<attempt>`: immutable post-publication State, or initial State.

Cache tags:

- `:main`: last promoted compatible Cache;
- `:candidate-<run-id>-<attempt>`: Cache created by the current build;
- `:snapshot-<run-id>-<attempt>`: immutable Cache promoted after successful State publication.

Keep at least the current and previous known-good State snapshots. Candidate tags can be removed after the corresponding workflow has completed and the final State snapshot is verified. GHCR storage and bandwidth policies can change; review current GitHub Packages terms periodically.

Each independently copied State data layer has an 8 GiB safety ceiling, below GHCR's 10 GB per-layer limit. The Cache is imported as one filesystem layer, with an 8 GiB aggregate guard across chroot, source cache, and pacman cache. State is authoritative and fails closed if any layer exceeds its guard. Cache is optional and its publication is skipped when oversized. Hosted runner disk capacity is finite too. State publication checks for roughly twice the State data size plus a 1 GiB reserve; optional Cache publication is skipped unless Cache size plus a 2 GiB reserve fits. Streamed tar contexts reduce explicit staging copies but do not eliminate Docker's local layer storage. Measure peak disk use and build duration before adding large packages.

## Failure and recovery

- **Build job fails:** canonical State `:main` is unchanged. Fix the package/build issue and rerun.
- **Cache pull or validation fails:** the Cache is discarded and Ahriman prepares a fresh environment. State remains usable.
- **Cache push or promotion fails:** repository publication may still succeed; the next run can use the previous Cache or rebuild it.
- **Publish job fails before Release upload:** State `:main` is unchanged. Candidate tags remain available for diagnosis.
- **Release upload succeeds but State snapshot fails:** the public Release may be newer than canonical State. Reconcile the Ahriman database, package archive, and Release assets before retrying or advancing `:main`.
- **State pull fails:** check package visibility, repository Actions access, and `packages: read` permission.
- **GPG import or signature fails:** verify the secret contains complete private-key armor and `PKGPOOL_GPG_KEY` is the matching full fingerprint.
- **Release verification fails:** inspect the Release assets and the local Ahriman repository directory. Do not promote State until all expected assets are present.
- **State exceeds a size guard:** do not remove Ahriman directories arbitrarily. Inspect State composition and plan a deliberate storage redesign.

## Local validation

On Arch Linux:

```sh
bash -n scripts/*.sh
find scripts -type f -name '*.sh' -print0 | xargs -0 -n1 bash -n
bash scripts/validate-packages.sh
```

The GitHub validation workflow additionally runs ShellCheck and actionlint.
