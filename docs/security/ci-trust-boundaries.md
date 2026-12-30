# CI trust boundaries and repository protection

This repository separates package execution from publication credentials. The separation is intentional and applies to every package base; it is not a bootc-specific workflow.

## Workflow trust model

1. **Build candidate** runs PKGBUILDs on an ephemeral runner. It has read-only GHCR access, no signing key, and no GHCR write permission. It restores the canonical State, builds selected package bases, then uploads a short-lived State artifact and run metadata. A manual dispatch against a non-main ref is skipped.
2. **Trusted reusable publisher** is called by the main-only Build workflow after the unprivileged Build job succeeds. It runs in the same workflow run but on separate ephemeral jobs/runners, checks out the exact caller commit, and validates the artifact's run ID, attempt, and source commit.
3. **Stage candidate** safely extracts the untrusted artifact and publishes the candidate State to GHCR. It does not execute PKGBUILDs.
4. **Publish** restores and verifies that candidate, signs package archives and repository metadata, publishes the Release assets, requires an exact match between Release and local asset inventories, verifies server-reported digests, and only then advances the canonical State. Its temporary GnuPG home is created under the Runner's temporary directory, outside Repository State, and removed on exit. The publisher rejects any pre-existing `.gnupg` path in State so candidate-controlled symlinks cannot redirect the signing key into a snapshot layer.
5. **Build Cache** remains optional. Cache publication is best-effort and happens in the credentialed staging job, never in the package-execution job.

The top-level Build workflow holds the State concurrency group from State restore through the reusable Publish job; initialization uses the same group. Both use `queue: max` and `cancel-in-progress: false`, retaining up to 100 pending workflow runs. Because Build and Publish are one workflow run, a subsequent Build cannot start between candidate creation and publication. GitHub orders queued runs by queue-entry time, not necessarily event dispatch time. A full queue rejects additional runs.

The candidate artifact is untrusted input. Its extractor rejects absolute paths, traversal components, hard links, special files, symlink escapes, and writes through symlink parents. Numeric ownership and permissions are preserved for Ahriman's UID/GID 643. The transfer and extraction path also enforces an 8 GiB expanded-size limit and a 200,000-member ceiling.

## Required GitHub settings

The workflow files declare two GitHub Environments. Configure their deployment branch policies before the next package build:

- **`pkgpool-state`** — allow deployments from the `main` branch only. This environment gates GHCR write access for candidate State staging and manual first-time State initialization.
- **`pkgpool-publish`** — allow deployments from the `main` branch only. Keep this Environment as a deployment gate; do not store the private signing key in it.

Store the private key as a repository Actions secret under **Settings → Secrets and variables → Actions**:

- Secret name: `PKGPOOL_REPOSITORY_SIGNING_KEY`
- Value: the complete ASCII-armored private signing key.

The main-only Build workflow passes this secret explicitly to the reusable publisher. It is not mapped into the unprivileged Build job, and the trusted publisher runs on separate ephemeral jobs/runners after PKGBUILD execution has finished. Remove obsolete `PKGPOOL_RELEASE_SIGNING_KEY` Environment secret and legacy `PKGPOOL_GPG_PRIVATE_KEY` repository secret after the new secret is configured and the updated workflow is merged. Do not duplicate the key under multiple names.

The public fingerprint is read from `config/pkgpool.toml` (`[signing].public_key_fingerprint`); no duplicate GitHub Actions variable is required. The reusable publisher runs a `signing-preflight` job in `pkgpool-publish` before candidate staging, checking that the explicitly passed Actions secret imports, matches the central fingerprint, and can sign non-interactively without displaying its contents.

The Build workflow runs only on `main`; its trusted reusable Publish workflow is called only after the Build job succeeds and checks out the exact caller commit. Separate jobs/runners and job-scoped permissions keep signing and write credentials out of PKGBUILD execution. Environment deployment policies restrict the credentialed preflight and publication jobs; the repository secret is passed only through the trusted reusable-workflow interface.

## Main branch policy

The repository has a ruleset named **Protect main** targeting the default branch. Its enforcement is **Active** (checked 2026-12-29), with no bypass actors. It already protects `main` with deletion and non-fast-forward prevention, pull-request requirement, required conversation resolution, linear history, and both validation status checks. Two settings differ from the preferred project policy:

- Strict/up-to-date required status checks are currently disabled.
- Merge, squash, and rebase are all allowed; the preferred policy is Squash only.

The desired settings are:

- Enforcement: **Active** (already configured).
- Bypass actors: none (already configured).
- Required status checks: `Static validation` and `Validate Ahriman 2.24.0 profiles` (already configured).
- Require branches to be up to date: **enable** (currently disabled).
- Pull requests: required; approvals **0**; conversation resolution required (already configured).
- Merge methods: **Squash only** (currently merge and rebase are also allowed).
- Deletion, force-push prevention, and linear history: enabled (already configured).

The connected GitHub integration can read rulesets but does not have an available mutation action for enabling or editing them. This is a maintainer-side GitHub Settings task; until completed, PR discipline is procedural rather than server-enforced.

## Manual operations

Both package-build and State-initialization workflows intentionally run only when dispatched against `main`. A dispatch against another ref is skipped. First-time initialization remains a separate operation; normal builds now require the canonical State to exist and will fail closed if it is missing.
