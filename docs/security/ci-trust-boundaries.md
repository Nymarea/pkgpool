# CI trust boundaries and repository protection

This repository separates package execution from publication credentials. The separation is intentional and applies to every package base; it is not a bootc-specific workflow.

## Workflow trust model

1. **Build candidate** runs PKGBUILDs on an ephemeral runner. It has read-only GHCR access, no signing key, and no GHCR write permission. It restores the canonical State, builds selected package bases, then uploads a short-lived State artifact.
2. **Stage candidate** checks out trusted `main`, validates and safely extracts the artifact, and publishes the candidate State to GHCR. It does not execute PKGBUILDs.
3. **Publish** restores and verifies that candidate, signs package archives and repository metadata, publishes the Release assets, verifies their server-reported digests, and only then advances the canonical State.
4. **Build Cache** remains optional. Cache publication is best-effort and happens in the credentialed staging job, never in the package-execution job.

The candidate artifact is untrusted input. Its extractor rejects absolute paths, traversal components, hard links, special files, symlink escapes, and writes through symlink parents. Numeric ownership and permissions are preserved for Ahriman's UID/GID 643. The transfer and extraction path also enforces an 8 GiB expanded-size limit and a 200,000-member ceiling.

## Required GitHub settings

The workflow files declare two GitHub Environments. Configure their deployment branch policies before the next package build:

- **`pkgpool-state`** — allow deployments from the `main` branch only. This environment gates GHCR write access for candidate State staging and manual first-time State initialization.
- **`pkgpool-publish`** — allow deployments from the `main` branch only. Add the release signing secret to this environment:
  - Secret name: `PKGPOOL_RELEASE_SIGNING_KEY`
  - Value: the existing ASCII-armored private signing key.

After adding the environment secret, **delete the old repository-level `PKGPOOL_GPG_PRIVATE_KEY` secret**. Do not leave a duplicate repository-level signing secret: repository secrets are available to workflows from other refs, while environment secrets are protected by the environment's deployment-branch policy.

The public fingerprint variable `PKGPOOL_GPG_KEY` may remain a repository variable. It is not secret material.

The workflow has main-ref guards as defense in depth. Environment deployment policies are the enforceable boundary for the environment-scoped signing secret and write jobs; the YAML guard alone is not a security boundary against a modified workflow on another ref.

## Main branch policy

Review the repository's branch settings and ensure that `main` cannot be deleted or force-pushed. Require successful validation checks for changes to workflow, scripts, and package sources, and restrict who can change workflow files. Keep the project's chosen direct-to-main workflow in mind when configuring review requirements.

Classic branch protection was not verifiable during the repository audit. No repository rulesets were visible at that time, so do not assume that `main` is protected until the settings are checked directly.

## Manual operations

Both package-build and State-initialization workflows intentionally run only when dispatched against `main`. A dispatch against another ref is skipped. First-time initialization remains a separate operation; normal builds now require the canonical State to exist and will fail closed if it is missing.
