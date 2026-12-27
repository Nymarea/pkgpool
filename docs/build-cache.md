# Build Cache

## Purpose

Build Cache accelerates package builds but is not required for repository correctness. It is stored separately from Repository State in ghcr.io/nymarea/pkgpool-build-cache.

## Included paths

~~~text
/var/lib/ahriman/
├── chroot/
│   └── nymarea-stable/
├── cache/
└── pacman/
    └── nymarea-stable/
        └── x86_64/
~~~

Ahriman's chroot is one devtools environment per repository, shared by packages and architectures in that repository. The local package/VCS cache is common; pacman database caches are repository/architecture-specific.

## Reuse policy

1. Attempt to restore the Cache main image.
2. Validate its manifest against the pinned Ahriman image, repository, and architecture.
3. Reuse it for all package bases in the current workflow run.
4. Never clean the chroot between packages.
5. Build a new Cache candidate after successful package processing.
6. Promote Cache main only after the repository Release has been verified and State main promoted.

If Cache is absent, invalid, or incompatible, discard it and let Ahriman/devtools initialize a fresh environment. Cache failure must not invalidate Repository State.

## Size policy

GHCR enforces a per-layer size limit. OCI Dockerfiles keep chroot, cache, and pacman data in separate layers. A conservative preflight ceiling is enforced below the registry limit.

If Cache exceeds the ceiling, the workflow skips producing a new Cache candidate. The repository build and publication may still succeed; Cache is an optimization, not a prerequisite.

Repository State has a separate hard size guard. State may never be partially packaged to fit a registry limit. ArchiveRotationTrigger initially keeps the current package version plus two additional versions to bound archive growth.

## Cleaning

Do not run service-clean --chroot after each package. That destroys useful warm state and increases build time. Manual Cache eviction is safe because it can be reconstructed from the pinned Ahriman image and configured repositories.
