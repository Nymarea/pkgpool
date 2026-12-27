# Build Cache

## Purpose

Build Cache accelerates package builds but is not required for repository correctness. It is stored separately from Repository State in the private GHCR package `ghcr.io/nymarea/pkgpool-build-cache`.

A Cache image may be deleted at any time. The next build must be able to prepare a fresh environment from the pinned Ahriman image and configured package repositories.

## Included paths

```text
/var/lib/ahriman/
├── chroot/
│   └── nymarea-stable/
├── cache/
└── pacman/
    └── nymarea-stable/
        └── x86_64/
```

- `chroot/<repo>` is one devtools environment per Ahriman repository, shared across package bases and architectures for that repository.
- `cache/` holds local PKGBUILD and VCS cache data shared across repositories and architectures.
- `pacman/<repo>/<arch>` holds repository/architecture-specific pacman database caches.

The chroot is a complete root filesystem and contains mixed ownership. Its numeric file ownership must be preserved in the OCI image. Never blanket-`chown` the contents of `chroot/` to UID 643.

## Reuse policy

1. Restore the authoritative Repository State first.
2. Attempt to restore the optional Cache `:main`.
3. Validate its manifest against the pinned Ahriman version/image digest, repository, and architecture.
4. If the State is the old schema-1 monolithic image and no compatible split Cache is available, preserve the legacy `chroot/`, `cache/`, and `pacman/` directories for this migration build.
5. If a valid split Cache exists, replace any duplicate legacy cache paths with it.
6. For schema-2 State, a missing or invalid Cache is discarded and recreated empty.
7. Reuse the restored chroot for all selected package bases in the current workflow run.
8. Never clean the chroot between packages.
9. Publish a new Cache candidate after package processing; promote it only after successful Repository State publication.

Cache pull, validation, build, and push failures are treated as cache misses or skipped optimizations. They must not corrupt State or block a valid repository publication.

## Size policy

GHCR enforces a per-layer size limit. The Cache Dockerfile keeps chroot, source cache, and pacman cache in separate layers. Each has a conservative 8 GiB preflight guard.

If any Cache layer exceeds the guard, Cache publication is skipped. Repository State remains authoritative and publication can continue. The GitHub-hosted runner's disk is finite too; Docker still needs local space to unpack and construct layers even when the build context is streamed.

## Cleaning

Do not run `ahriman service-clean --chroot` after each package. That discards useful warm state and increases build time.

Manual Cache eviction is safe because Cache can be reconstructed. Prefer deleting or replacing the whole Cache image over manually editing its internal chroot. State cleanup is a separate operation and must never be coupled to Cache cleanup.
