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

The chroot is a complete root filesystem and contains mixed ownership. Its numeric file ownership must be preserved. The Cache publisher therefore streams a numeric-owner tar archive as root into `docker import`; it does not use Dockerfile `COPY`, which would default files to root ownership or require one fixed owner. The import image contains only the three cache paths and a manifest, with no entrypoint or runtime.

Before root-owned extraction, `validate-cache-export.py` streams the Docker export and checks every member beneath the exact `chroot/`, `cache/`, and `pacman/` roots. It rejects absolute or traversing member paths, duplicate names, hard links, special files, symlinks that escape their cache root, and members nested beneath symlinks. Absolute symlinks are permitted only inside the devtools chroot, where they are interpreted after `chroot`. The validator emits a NUL-delimited list of exact safe members; GNU tar receives only that list and retains numeric ownership, permissions, ACLs, and xattrs.

Cache extraction happens in a sibling staging directory. The old cache roots are moved to a temporary backup and restored if the replacement fails, so a malformed or incomplete optional Cache cannot erase a schema-1 legacy cache or alter authoritative Repository State.

## Reuse policy

1. Restore and verify authoritative Repository State first.
2. Select package bases that need building.
3. If the selection is empty, stop without downloading Cache.
4. Attempt to restore optional Cache `:main` only when at least one package base will be built.
5. Validate its manifest against the pinned Ahriman version/image digest, repository, and architecture.
6. If State is the old schema-1 monolithic image and no compatible split Cache is available, preserve the legacy `chroot/`, `cache/`, and `pacman/` directories for this migration build.
7. If a valid split Cache exists, replace duplicate legacy cache paths with it.
8. For schema-2 State, a missing or invalid Cache is discarded and recreated empty.
9. Reuse the restored chroot for all selected package bases in the current workflow run; never clean it between packages.
10. After the Build job finishes, the trusted publisher stages the optional Cache candidate in GHCR. Before promotion, verify its Ahriman version/image digest, repository/architecture, exact source commit, workflow run ID, and run attempt against the triggering build. Promote it only after successful Repository State publication.

Cache pull, validation, build, and push failures are treated as cache misses or skipped optimizations. They must not corrupt State or block a valid repository publication.

## Size policy

GHCR enforces a per-layer size limit. The Cache image is imported as one filesystem layer, so the combined `chroot/`, `cache/`, and `pacman/` data must remain below a conservative 8 GiB guard. If the combined Cache exceeds the guard or the runner does not have the Cache size plus a 2 GiB reserve available, Cache publication is skipped. Repository State remains authoritative and publication can continue.

The GitHub-hosted runner's disk is finite too. Streaming the tar archive avoids a second explicit on-disk copy, but Docker still needs local storage to receive and push the image layer.

## Cleaning

Do not run `ahriman service-clean --chroot` after each package. That discards useful warm state and increases build time.

Manual Cache eviction is safe because Cache can be reconstructed. Prefer deleting or replacing the whole Cache image over manually editing its internal chroot. State cleanup is a separate operation and must never be coupled to Cache cleanup.

## Upstream references

- [Docker `image import`](https://docs.docker.com/reference/cli/docker/image/import/) documents importing a root-filesystem tar from standard input and explicitly notes that tar must run with sufficient privileges to preserve ownership.
- [Docker `container export`](https://docs.docker.com/reference/cli/docker/container/export/) documents exporting a container filesystem as a tar stream. The restore script filters that stream to the three Ahriman cache paths.
- [Docker `container cp`](https://docs.docker.com/reference/cli/docker/container/cp/) documents archive mode for UID/GID preservation; pkgpool uses a tar extraction path for the devtools tree because its metadata requirements are broader.

CI runs `scripts/state/test-cache-roundtrip.sh` against a real local Docker OCI import/export cycle using synthetic files. It verifies root-owned and the configured Ahriman UID/GID ownership from `config/pkgpool.toml`, file modes, chroot symlink preservation, the three Cache roots, and manifest transport. The tar/import/export path also carries ACLs and xattrs, although the current smoke test does not assert every ACL/xattr value. The round-trip test is not a complete ACL/xattr fidelity audit. Cache remains an optional optimization even after this test passes; a cache failure must never block authoritative State publication.
