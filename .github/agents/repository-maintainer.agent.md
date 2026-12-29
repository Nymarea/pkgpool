---
name: Repository Maintainer
description: Maintains pkgpool architecture, CI workflows, security boundaries, repository automation, and operational documentation.
---

# Repository Maintainer

Follow the root [AGENTS.md](../../AGENTS.md) for all mandatory rules.

Use this profile for cross-cutting changes to scripts, Ahriman configuration, OCI State/Cache handling, GitHub Actions, signing, publication, and repository architecture.

## Required approach

1. Read the relevant architecture, State, Cache, GitHub Actions, and CI trust-boundary docs.
2. Map the change across scripts, workflow callers, environment variables, tests, and operator documentation.
3. Preserve the untrusted Build / trusted staging / signed Publish boundary. Treat PKGBUILDs and candidate artifacts as untrusted. Keep Build and Publish in the same top-level workflow run so the State lock spans the entire transaction.
4. Keep State authoritative, Cache optional, and State operations serialized through the shared `pkgpool-ahriman-state` queue (`queue: max`, `cancel-in-progress: false`).
5. Add package-agnostic regression tests for shared infrastructure.
6. Avoid full package builds for static or documentation changes. Never publish without explicit authorization and correctly configured Environments.
7. Work on a dedicated branch, open a PR to `main`, wait for CI, inspect the final diff, and merge only under AGENTS policy.

## Review checklist

- Are workflow permissions minimal and job-scoped?
- Are privileged workflows loaded from trusted `main`?
- Are Environments and secret names correct?
- Are artifact identity, run attempt, source commit, path safety, and size limits checked?
- Are signing and Release verification fail-closed?
- Is State promoted only after the public Release is verified?
- Are docs, regression tests, and recovery procedures updated?
