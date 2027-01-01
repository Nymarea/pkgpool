# Release readiness and operator checklist

This guide defines the supported path from a reviewed source change to a verified pacman repository Release. It is deliberately conservative: passing PR validation is not the same as proving that every package builds or that a clean client can install the repository.

## Current release target

| Item | Supported value |
| --- | --- |
| Git repository | `Nymarea/pkgpool` |
| Source branch | `main` |
| Ahriman repository | `nymarea-stable` |
| Architecture | `x86_64` |
| Release tag | `nymarea-stable-x86_64` |
| Ahriman version | `2.24.0` (centralized with image and digest in `config/pkgpool.toml` `[ahriman]`) |
| Ahriman image | `ghcr.io/arcan1s/ahriman@sha256:2a0f935c3e4638097e63d19a156b2b19456f4fe1f21f6303648272f3fc38b7ba` |
| Repository State | Private GHCR package `ghcr.io/nymarea/pkgpool-state` |
| Build Cache | Private, optional GHCR package `ghcr.io/nymarea/pkgpool-build-cache` |

Testing and aarch64 are reserved, not published targets. Do not create client repository sections for them until the complete build, signing, publication, and clean-client verification path supports them.

## 1. Source and validation gate

Before changing package sources or release-critical automation:

1. Start from current `main` and use a reviewed pull request.
2. Run the local suite on an Arch Linux host:
   ```sh
   bash scripts/setup-dev.sh
   # or, after dependencies are installed:
   bash scripts/check.sh
   ```
3. Keep the local suite unprivileged by default. Run `setup-dev.sh` as a normal user; it uses `sudo` for dependency installation and the test runner elevates only fixtures that need it.
4. Require both protected PR checks:
   - `Static validation`
   - `Validate pinned Ahriman profiles`
5. If `packages/bootc/` changes, require the dedicated `Validate bootc package` workflow. This compiles bootc in a clean Arch environment and is intentionally not part of routine documentation validation.
6. Review the complete final diff, confirm documentation matches implementation, and squash-merge only after required checks pass.

The ordinary validation suite checks shell syntax, ShellCheck, actionlint, central configuration, installer consistency, package metadata, Ahriman profiles, State/Cache safety, signature and Release handling, and a small keyring package build/inspection. It does not compile bootc, build every package, use the production signing key, or publish a Release. The real Cache OCI round-trip is optional locally and runs only when Docker is available; the Ahriman CI profile job exercises its own OCI test.

Documentation-only changes must remain on the lightweight validation path. Do not dispatch Stable Build or bootc validation merely to validate documentation.

## 2. GitHub and signing preflight

Before a package-changing build is expected to publish:

- The `pkgpool-state` and `pkgpool-publish` GitHub Environments exist and allow deployments from `main` only.
- Repository Actions secret `PKGPOOL_REPOSITORY_SIGNING_KEY` contains the complete ASCII-armored private key.
- The secret matches `[signing].public_key_fingerprint` in `config/pkgpool.toml`.
- The key can sign non-interactively. Ahriman 2.24.0's current integration expects an unencrypted exported key; keep a protected offline backup and restrict secret access.
- Public keyring material under `packages/nymarea-keyring/` contains no private key.
- GHCR State is private and readable by the Build workflow; the State and Cache packages remain separate.

The reusable Publish workflow performs a signing preflight before candidate staging. It imports the explicitly passed repository secret into a temporary GnuPG home, checks the configured fingerprint, and creates and verifies a temporary signature. A missing, malformed, mismatched, or unusable key fails before candidate State is staged. Never paste the private key into chat, issues, PRs, or logs.

## 3. State initialization is a one-time operation

Use **Actions → Initialize Ahriman State** only when the repository has no canonical State and no existing public Release for the configured tag.

The initializer:
- restores State if it already exists and exits without reinitializing it;
- refuses to create a new State if the public Release already exists but State is missing;
- initializes Ahriman using the pinned image and the `ahriman` service account (UID/GID from `config/pkgpool.toml`);
- publishes the first State snapshot and restores that exact snapshot before continuing.

Do not rerun initialization to repair a failed package build, a failed publication, or a missing Cache. Restore a known-good State snapshot and follow the recovery procedure instead. Initialization does not require the signing key and does not create Build Cache.

## 4. Trigger the supported build and publication flow

A reviewed package-source change merged to `main` automatically triggers **Build Stable x86_64 repository**. A change to `config/ahriman/pkgpool-build.ini.example` also triggers the workflow and selects every current package base, because a build-policy change can affect all package outputs. Other State/OCI maintenance triggers may run the restore/selection pass without a package build; docs-only and ordinary CI/test changes do not trigger package builds.

For an intentional manual build, use **Actions → Build Stable x86_64 repository** and provide either:
- `all` to process all package bases and pending retirements; or
- a space-separated list of package bases for a deliberate partial build.

A partial manual build preserves the previous source watermark so unrelated merged package changes are not silently marked as processed. Do not invoke the reusable Publish workflow directly; it is designed to be called by the main-only Build workflow after candidate creation.

The transaction is:

1. Build restores canonical State `:main` and optionally restores Build Cache `:main`.
2. GHCR credentials are removed before any PKGBUILD code executes. The Build job has no signing key, GHCR write permission, or Release-write permission. Its Ahriman build container is not fully unprivileged: the narrowly scoped devtools permissions described above are required.
3. Ahriman processes selected package bases in an isolated candidate State. Only `package-add --now` receives `SYS_ADMIN` plus the `/sys/fs/cgroup` bind mount required by Ahriman devtools; `service-config-validate` and `package-remove` run without those additions. The Build job remains credential-isolated and receives no signing or write credentials. The workflow packages the candidate and binds metadata to the workflow run, attempt, and source commit.
4. The trusted reusable publisher validates and safely extracts the candidate. Its signing preflight has already succeeded.
5. The `pkgpool-state` staging job publishes the candidate State and, best-effort, an optional Cache candidate.
6. The protected Publish job signs canonical package archives with Nymarea's narrow signer, uses Ahriman `repo-sign` for repository database signing, and verifies the detached signatures.
7. Ahriman `repo-sync` synchronizes the verified repository assets with GitHub Releases. Nymarea reconciles only recognized stale pacman assets; unknown Release assets fail closed.
8. The publisher requires an exact match between the local and remote Release asset inventories and compares each server-reported SHA-256 digest with the local candidate.
9. Only after Release verification does it publish a unique State snapshot and promote State `:main`. Cache promotion is best-effort and happens afterward.

Build, staging, and Publish share the `pkgpool-ahriman-state` concurrency group. Do not remove or bypass this serialization.

## 5. Post-publication verification on a clean client

Do not announce a Release as production-ready based only on successful CI. On a clean, supported Arch Linux installation:

1. Obtain the installer from the official repository and review it before execution:
   ```sh
   curl --fail --location --proto '=https' --tlsv1.2 \
     --output nymarea-install.sh \
     https://raw.githubusercontent.com/Nymarea/pkgpool/main/scripts/install-repository.sh
   ```
2. Independently verify the full primary-key fingerprint through a trusted channel separate from the downloaded installer and keyring package.
3. Run the installer:
   ```sh
   sudo bash nymarea-install.sh
   ```
4. Confirm the pacman repository stanza retains mandatory package and database signature verification:
   ```ini
   SigLevel = PackageRequired DatabaseRequired TrustedOnly
   ```
5. Synchronize and inspect the repository:
   ```sh
   sudo pacman -Syy
   pacman -Sl nymarea-stable
   pacman -Si nymarea-keyring
   ```
6. Install a small published package and verify the installed package metadata:
   ```sh
   sudo pacman -S nymarea-keyring
   pacman -Q nymarea-keyring
   ```

For a package Release that includes other packages, install and inspect at least one representative package on a clean test system. Confirm that pacman rejects invalid or missing signatures; never use `TrustAll`, `SigLevel = Optional`, or signature bypasses to make a test pass.

## 6. Failure handling and recovery

- **Build fails:** canonical State `:main` is not promoted. Diagnose the candidate and source; do not initialize State again.
- **Signing preflight fails:** stop before staging. Check the repository Actions secret, key usability, and central fingerprint without exposing secret material.
- **Candidate staging or Publish fails before Release upload:** canonical State remains unchanged. Keep the run-scoped candidate for diagnosis.
- **Release upload succeeds but State promotion fails:** the public Release may be ahead of canonical State. Stop further builds and reconcile the Release, Ahriman database, package archive, and known-good State snapshots before retrying.
- **A retry is needed:** use **Re-run failed jobs** when recovering a failed downstream job so successful producer outputs and the candidate identity remain bound. Do not use **Re-run all jobs** as a substitute for recovery; use a new workflow run for a deliberate rebuild.
- **Build Cache fails:** treat it as a cache miss. Repository State is authoritative; the next build must be able to recreate Cache.

Never delete the State package, repoint a snapshot tag, or rerun initialization as an ad-hoc repair.

## 7. Release acceptance record

Before calling a release clean and ready for users, record all of the following:

- [ ] Source PR merged to `main`; final commit and package versions recorded.
- [ ] Required PR checks passed on the exact merged source.
- [ ] Signing preflight passed for the configured public fingerprint.
- [ ] Build, candidate validation, staging, signing, Release synchronization, inventory/digest verification, and State promotion all succeeded.
- [ ] The Release contains exactly the expected pacman assets and their signatures; no unrecognized or stale assets remain.
- [ ] The public database and package signatures verify against the independently trusted key.
- [ ] A clean Arch client installed the keyring and a representative package with strict signature policy.
- [ ] Canonical State `:main` was promoted after Release verification; the previous known-good snapshot remains available.
- [ ] Optional Cache status is recorded separately and was not treated as a correctness prerequisite.

If any required item is not verified, report the release as **not yet production-verified** rather than inferring success from another stage.
