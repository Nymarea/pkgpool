# GitHub Actions setup and operations

## Runners and persistent storage

All workflows use GitHub-hosted ephemeral runners. The build and publish jobs use `ubuntu-24.04`. No personal VM, self-hosted runner, persistent host directory, or GitHub Actions Cache is required.

Two private GHCR packages are used:

- `ghcr.io/nymarea/pkgpool-state`: authoritative Ahriman Repository State.
- `ghcr.io/nymarea/pkgpool-build-cache`: optional devtools, PKGBUILD/VCS, and pacman Cache.

Both image repository names are configured once in `[oci]` in `config/pkgpool.toml`; the workflows load them from that file rather than duplicating GHCR paths in YAML.

GitHub Releases remain the public pacman distribution endpoint.

See [signing keys and pacman keyring](key-management.md) for key generation, GitHub configuration, trust bootstrap, and rotation. Use the [release-readiness checklist](release-readiness.md) before a production package build or Release operation. If you are deploying a fork, follow the [forking guide](forking.md) before enabling workflows.

## Required GitHub Environments

Create both GitHub Environments under **Settings → Environments** and restrict deployments to the `main` branch only.

| Environment | Used by | Required configuration |
| --- | --- | --- |
| `pkgpool-state` | Candidate State staging and manual State initialization | Deployment branch restriction: `main` |
| `pkgpool-publish` | Signed Release publication | Deployment branch restriction: `main` |

Add this **repository Actions secret** under **Settings → Secrets and variables → Actions**:

| Type | Name | Value |
| --- | --- | --- |
| Repository secret | `PKGPOOL_REPOSITORY_SIGNING_KEY` | Complete ASCII-armored private key, including BEGIN/END lines |

Keep `pkgpool-publish` as a main-only deployment gate. The main-only Build workflow explicitly passes the repository secret to the reusable publisher; it is not exposed to the credential-isolated Build job.

The public fingerprint is read from `config/pkgpool.toml` (`[signing].public_key_fingerprint`), which is the single source of truth. Keep it synchronized with the public keyring package and `fingerprint.txt`; no GitHub Actions variable is required.

After configuring the new Actions secret and merging the workflow change, remove the obsolete `PKGPOOL_RELEASE_SIGNING_KEY` Environment secret and legacy repository secret `PKGPOOL_GPG_PRIVATE_KEY`. Do not duplicate private key material under multiple names. Do not paste it into issues, PRs, chat, logs, or repository files.

The private key is consumed only by the protected Publish job. Ahriman 2.24.0 requires an unencrypted exported key for non-interactive signing; use a dedicated repository key and keep an encrypted offline backup.

The workflows use the automatically provided `GITHUB_TOKEN`; no personal access token is required. Job permissions are scoped:

- validation: `contents: read`;
- build candidate: `contents: read`, `packages: read`;
- candidate staging: `actions: read`, `contents: read`, `packages: write`;
- publish: `contents: write`, `packages: write`;
- initialization: `contents: read`, `packages: write`.

The Build job never receives signing material or GHCR write access. After it succeeds, the Build workflow calls the trusted reusable Publish workflow in the same workflow run. The reusable workflow first runs `signing-preflight` in `pkgpool-publish`, validating that the explicitly passed repository Actions secret is present, imports successfully, matches the configured public fingerprint, and can create and verify a non-interactive test signature. This happens before candidate State staging, so a missing secret fails early without publishing a candidate. The preflight never prints or exports the key. Publish runs on separate ephemeral jobs/runners, checks out the exact caller commit, validates the candidate artifact, and never executes PKGBUILD build functions.

The top-level Build workflow holds the `pkgpool-ahriman-state` concurrency group from State restore through its reusable Publish job. Initialization uses the same group. Both use `queue: max` and `cancel-in-progress: false`, retaining up to 100 pending workflow runs rather than replacing an earlier pending run. Because Build and Publish are one workflow run, the lock cannot be released between candidate creation and publication. GitHub orders runs by when they enter the queue, not necessarily by event dispatch time. If the queue reaches its limit, additional runs are rejected and must be investigated and deliberately rerun. Do not start overlapping manual initialization or package builds.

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

Configure the `pkgpool-state` Environment before initialization. The signing key is not needed to initialize an empty State. Configure `pkgpool-publish` and the repository Actions secret before the first package publication; do not start a package-changing build until the signing secret is in place.

Initialize the repository State exactly once before the first package-changing build:

1. Configure the `pkgpool-state` Environment with deployments restricted to `main`.
2. Open **Actions → Initialize Ahriman state → Run workflow** and run it on `main`.
3. Confirm that the workflow succeeds and creates the initial State snapshot and `:main` tag in the private GHCR State package.
4. Only then enable package-changing builds.

Initialization does not require the signing key or create the Build Cache package. It does require the `pkgpool-state` Environment and GHCR package-write access.

The initialization workflow refuses to overwrite an existing State. Do not rerun it to repair a failed build. Restore a known-good State snapshot or investigate the existing State first. The normal Build workflow requires canonical State to exist and fails closed when it is missing or invalid.

## Build and publication

A trusted push to `main` that changes `packages/**`, the Ahriman build profile, shared repository identity, or OCI image definitions starts the Stable x86_64 workflow. Ordinary script, workflow, test, and documentation changes run lightweight validation only. The State restore script is the one deliberate exception: changing scripts/state/pull.sh runs a restore/selection integration pass, but package builds still require unprocessed package-source changes or an explicit manual selection. The workflow can also be started manually with:

- `package_bases=all` to build every current package base and apply any package retirements pending since the last successful State source watermark;
- a space-separated list of package bases to build selected packages. Partial runs keep the previous source watermark.

The build job:

1. restores and verifies Repository State `:main`;
2. selects package bases against the source commit recorded in the last successful State; a change to `config/ahriman/pkgpool-build.ini.example` selects every current package base and applies pending retirements, because build-policy changes can affect all package outputs;
3. stops before downloading Cache when no package bases need building;
4. restores the optional Cache `:main` only when a build is required;
5. preserves legacy chroot/cache/pacman paths during the one-time schema-1 migration if no compatible split Cache is available;
6. logs out of GHCR before executing PKGBUILD code;
7. processes all selected package bases with one shared devtools chroot; Ahriman may consume a valid prebuilt artifact where one is already available and build from the local PKGBUILD when needed;
8. packages the updated State into a short-lived candidate artifact with run metadata and uploads it to the Actions artifact store; it does not push to GHCR.

Package processing does not imply that every selected package must be rebuilt from source on every run. Reuse of valid prebuilt artifacts is an intentional Ahriman workflow; in particular, the `bootc` and `nymarea-keyring` artifacts reused by the verified Stable run were expected behavior, not a build failure. Do not add a force-rebuild rule merely to make every run compile those packages again.

For a manual run, `package_bases=all` builds every current package base, applies all pending PKGBUILD retirements since the State watermark, and advances the watermark to the current commit. A manual run naming only selected package bases keeps the previous watermark, ensuring unselected package changes and retirements are picked up by a later push or full manual run. This may rebuild the manually selected packages on that later run, which is an intentional simple and safe trade-off instead of maintaining per-package watermark metadata.

The Build job has no signing key, GHCR write permission, or GitHub Release write permission. The Ahriman container receives neither the GHCR login token nor the GitHub Release token.

The Ahriman version, image reference, and digest are centralized in `config/pkgpool.toml` (`[ahriman]`). Runtime scripts read them through the shared config library; the validation workflow reads the image reference from TOML for its direct Docker smoke tests. Workflow YAML does not carry a second copy of the runtime pin. The Build runner is credential-isolated, but the Ahriman container that executes `package-add --now` is not an unprivileged container: devtools needs tmpfs and cgroup operations. Following the [official Ahriman 2.24.0 Docker guidance](https://ahriman.readthedocs.io/en/stable/faq/docker.html), only this package-build invocation receives `--cap-add=SYS_ADMIN` and a read/write bind mount of `/sys/fs/cgroup`. `service-setup`, `service-config-validate`, `package-remove`, `repo-sign`, and `repo-sync` use the routine profile without these additions. The workflow does not use Docker `--privileged`; the broader capability profile is limited to the disposable Build invocation on the ephemeral hosted runner. After a successful Build run, the separate trusted publisher validates the artifact identity and contents, then the `pkgpool-state` staging job publishes the State candidate and optional Cache candidate. The `pkgpool-publish` job signs and publishes the repository.

The trusted reusable `Publish Stable x86_64 repository` workflow, called only after the Build job succeeds on `main`, restores the State candidate and imports the explicitly passed repository Actions signing key into a temporary GnuPG home outside State. Nymarea's narrow signer signs the canonical package archives, Ahriman `repo-sign` signs the repository database, and the publisher cryptographically verifies all detached signatures before Ahriman `repo-sync` synchronizes the verified assets with GitHub Releases. It then removes stale package archives and recognized pacman database assets that are absent from the candidate. Unknown Release assets fail closed. It then verifies that the Release asset inventory exactly matches the local repository directory (no missing or stale extra assets) and compares GitHub's server-reported SHA-256 digest for every asset with the local candidate before State promotion. It intentionally does not run `repo-update`, because that command can initiate package builds. Only after Release verification does it publish a unique State snapshot and advance State `:main`. Cache promotion is best-effort and happens afterward.

A reviewed deletion of `packages/<pkgbase>/PKGBUILD` is the explicit retirement signal. The credential-isolated Build job invokes Ahriman's `package-remove` against its isolated candidate State without devtools capabilities; the trusted publisher then signs and publishes the updated database. Removing only a local source file does not retire a package. A full manual rebuild also applies pending retirements; a partial manual build leaves the source watermark unchanged.

## Tags and retention

State tags:

- `:main`: current canonical published State;
- `:candidate-<run-id>`: unsigned candidate awaiting publication. The image manifest records the producer attempt;
- `:snapshot-<run-id>`: unique post-publication State snapshot, or initial State. A retry verifies and reuses an existing snapshot before advancing `:main`.

Cache tags:

- `:main`: last promoted compatible Cache;
- `:candidate-<run-id>`: Cache created by the current build. Its manifest records the producer attempt;
- `:snapshot-<run-id>`: unique Cache snapshot promoted after successful State publication.

Keep at least the current and previous known-good State snapshots. Candidate tags can be removed after the corresponding workflow has completed and the final State snapshot is verified. GHCR storage and bandwidth policies can change; review current GitHub Packages terms periodically.

Each independently copied State data layer has an 8 GiB safety ceiling, below GHCR's 10 GB per-layer limit. The Cache is imported as one filesystem layer, with an 8 GiB aggregate guard across chroot, source cache, and pacman cache. State is authoritative and fails closed if any layer exceeds its guard. Cache is optional and its publication is skipped when oversized. Hosted runner disk capacity is finite too. State publication checks for roughly twice the State data size plus a 1 GiB reserve; optional Cache publication is skipped unless Cache size plus a 2 GiB reserve fits. Streamed tar contexts reduce explicit staging copies but do not eliminate Docker's local layer storage. Measure peak disk use and build duration before adding large packages.

## Failure and recovery

- **Build job fails:** canonical State `:main` is unchanged. Fix the package/build issue and rerun.
- **Publication needs a retry:** choose **Re-run failed jobs**, not **Re-run all jobs**. GitHub preserves the outputs of successful jobs when only failed jobs are rerun, so the publisher reuses the original Build/Stage producer attempt. Artifact and candidate OCI tags are keyed by the stable workflow run ID; their metadata retains that producer attempt and the publisher validates it. A full rerun creates a new producer attempt and must not silently reuse an older published State snapshot; if a complete rebuild is intended, start a new workflow run.
- **Release reconciliation fails during deletion:** each invocation fetches the complete current Release inventory before deleting. A retry therefore continues with only the stale assets that remain; unknown assets still stop reconciliation before any deletion.
- **State snapshot exists but advancing `:main` failed:** rerun publication. The State publisher pulls the run-scoped snapshot, verifies its complete manifest provenance against the candidate run, source commit, Ahriman version, and image digest, then retries only the `:main` tag push. It refuses to promote a snapshot with mismatched metadata.
- **Cache pull or validation fails:** the Cache is discarded and Ahriman prepares a fresh environment. State remains usable.
- **Cache push or promotion fails:** repository publication may still succeed; the next run can use the previous Cache or rebuild it.
- **Publish job fails before Release upload:** State `:main` is unchanged. Candidate tags remain available for diagnosis.
- **Release upload succeeds but State snapshot fails:** the public Release may be newer than canonical State. Reconcile the Ahriman database, package archive, and Release assets before retrying or advancing `:main`.
- **State pull fails:** check package visibility, repository Actions access, and `packages: read` permission.
- **Signing preflight fails:** verify `PKGPOOL_REPOSITORY_SIGNING_KEY` exists under repository Settings → Secrets and variables → Actions, is passed by the Build workflow, contains the complete ASCII-armored private key, and that `config/pkgpool.toml` contains the matching full fingerprint.
- **GPG import or signature fails:** verify the private key corresponds to `config/pkgpool.toml` `[signing].public_key_fingerprint` and is usable for non-interactive signing.
- **Release verification fails:** compare the complete Release asset list with the local Ahriman repository directory. Resolve missing assets, unknown extras, duplicate names, or digest mismatches before promotion. Recognized stale pacman assets are reconciled automatically; unknown assets are never deleted automatically.
- **State exceeds a size guard:** do not remove Ahriman directories arbitrarily. Inspect State composition and plan a deliberate storage redesign.

## Local validation

On a prepared Arch Linux host, use the same entry point as CI:

```sh
bash scripts/check.sh
```

For a fresh host, `bash scripts/setup-dev.sh` installs the validation toolchain and invokes that entry point. The suite runs Bash syntax checks, ShellCheck, actionlint, configuration and installer tests, State/Cache safety and recovery tests, package metadata checks, signing isolation, Release verification, and a small keyring package build/inspection.

The real Cache OCI round-trip runs only when Docker is available; otherwise it is explicitly reported as skipped. The suite does not compile bootc, build every package, use the production signing key, or publish a Release. Individual test scripts may be run for focused diagnosis, but they are not a substitute for the shared suite.

Third-party Actions are pinned to reviewed full commit SHAs, and Arch validation containers are pinned by immutable image digest. Update these pins deliberately after verifying the upstream release and image digest; update this guide in the same PR.
