# CI trust boundaries and repository protection

This repository separates package execution from publication credentials. The separation is intentional and applies to every package base; it is not a bootc-specific workflow.

## Workflow trust model

1. **Build candidate** runs PKGBUILDs on an ephemeral runner. It has read-only GHCR access, no signing key, and no GHCR write permission. It restores the canonical State, builds selected package bases, then uploads a short-lived State artifact and run metadata. A manual dispatch against a non-main ref is skipped.
2. **Trusted publisher workflow** is triggered by `workflow_run` and is loaded from the default branch. It accepts only successful build runs whose source branch is `main`; it checks the artifact's run ID, attempt, and source commit before processing it.
3. **Stage candidate** checks out trusted `main`, validates and safely extracts the artifact, and publishes the candidate State to GHCR. It does not execute PKGBUILDs.
4. **Publish** restores and verifies that candidate, signs package archives and repository metadata, publishes the Release assets, requires an exact match between Release and local asset inventories, verifies server-reported digests, and only then advances the canonical State. Its temporary GnuPG home is created under the Runner's temporary directory, outside Repository State, and removed on exit. The publisher rejects any pre-existing `.gnupg` path in State so candidate-controlled symlinks cannot redirect the signing key into a snapshot layer.
5. **Build Cache** remains optional. Cache publication is best-effort and happens in the credentialed staging job, never in the package-execution job.

The build, initialization, and trusted publisher workflows share the same State concurrency group with `queue: max` and `cancel-in-progress: false`. Up to 100 pending runs are retained rather than replacing an earlier pending run. GitHub orders queued runs by the time they enter the group, not necessarily by event dispatch time. A full queue rejects additional runs; maintainers must monitor and deliberately rerun any rejected operation.

The candidate artifact is untrusted input. Its extractor rejects absolute paths, traversal components, hard links, special files, symlink escapes, and writes through symlink parents. Numeric ownership and permissions are preserved for Ahriman's UID/GID 643. The transfer and extraction path also enforces an 8 GiB expanded-size limit and a 200,000-member ceiling.

## Required GitHub settings

The workflow files declare two GitHub Environments. Configure their deployment branch policies before the next package build:

- **`pkgpool-state`** — allow deployments from the `main` branch only. This environment gates GHCR write access for candidate State staging and manual first-time State initialization.
- **`pkgpool-publish`** — allow deployments from the `main` branch only. Add the release signing secret to this environment:
  - Secret name: `PKGPOOL_RELEASE_SIGNING_KEY`
  - Value: the existing ASCII-armored private signing key.

After adding the environment secret, **delete the old repository-level `PKGPOOL_GPG_PRIVATE_KEY` secret**. Do not leave a duplicate repository-level signing secret: repository secrets are available to workflows from other refs, while environment secrets are protected by the environment's deployment-branch policy.

The public fingerprint variable `PKGPOOL_GPG_KEY` may remain a repository variable. It is not secret material.

The build workflow has a main-ref guard as defense in depth. More importantly, privileged staging and publication live in a separate `workflow_run` workflow loaded from the default branch and filtered to successful `main` build runs. Environment deployment policies further restrict the environment-scoped signing secret and write jobs.

## Main branch policy

The repository has a ruleset named **Protect main** targeting the default branch, but its enforcement is currently **disabled** (checked 2026-12-29). The ruleset already contains deletion and non-fast-forward protection, pull-request requirement, required conversation resolution, linear history, and the two validation status checks. It is not protecting `main` while disabled.

Before treating the repository as protected, enable the ruleset and align its remaining settings with the project policy:

- Enforcement: **Active**.
- Bypass actors: none.
- Required status checks: `Static validation` and `Validate Ahriman 2.24.0 profiles`.
- Require branches to be up to date: **enabled** (the current ruleset has strict checks disabled).
- Pull requests: required; approvals may remain **0** for this single-maintainer workflow; conversation resolution required.
- Merge methods: **Squash only** (the current ruleset still allows merge and rebase).
- Deletion, force-push prevention, and linear history: enabled.

The connected GitHub integration can read rulesets but does not have an available mutation action for enabling or editing them. This is a maintainer-side GitHub Settings task; until completed, PR discipline is procedural rather than server-enforced.

## Manual operations

Both package-build and State-initialization workflows intentionally run only when dispatched against `main`. A dispatch against another ref is skipped. First-time initialization remains a separate operation; normal builds now require the canonical State to exist and will fail closed if it is missing.
