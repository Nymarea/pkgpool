# Ahriman Repository State

## Purpose

Repository State is the authoritative persistent data for `nymarea-stable / x86_64`. It is stored in the private GHCR package `ghcr.io/nymarea/pkgpool-state`.

The State image must be sufficient to restore Ahriman's published repository and continue managing it without requiring a Build Cache image.

## Included paths

```text
/var/lib/ahriman/
├── ahriman.db
├── archive/
│   ├── packages/
│   └── repos/
├── repository/
│   └── nymarea-stable/x86_64/
└── .config/
    └── ahriman/
```

The archive and repository directories are one consistency unit. Repository package entries may be symlinks into `archive/packages`; preserve both trees and their symlinks.

Generated `.config/ahriman` files are created by Ahriman's `service-setup`. They are part of State because they describe the initialized service configuration.

## Excluded paths

- `chroot/`: devtools build environment, stored in the separate Build Cache image.
- `cache/`: local PKGBUILD and VCS cache, stored in Build Cache.
- `pacman/`: pacman database cache, stored in Build Cache.
- `packages/<repo>/<arch>/`: transient prebuilt-package queue; it must be empty before a State candidate is accepted.
- GnuPG home, GitHub credentials, active publish configuration, and all other secrets. The Publish job creates its temporary GnuPG home outside this tree; a `.gnupg` path inside State is rejected.

Do not edit Ahriman's internal database or repository tree manually. Use Ahriman commands and preserve the complete managed State set.

## Manifest and compatibility

The split State image uses manifest schema 2 with `kind=state`. It records the Ahriman version and exact pinned image digest, repository/architecture inventory, source commit, workflow run, and stage.

The verifier temporarily accepts the existing schema-1 monolithic image to support the one-time State/Cache split. Schema 1 is not produced by the new publisher. Once schema 2 becomes canonical, missing Cache data is a cache miss, not a State migration.

## Candidate checks

Before a State candidate can be published:

1. `ahriman.db` must exist.
2. SQLite WAL/SHM sidecars must not remain.
3. `archive/packages`, `archive/repos`, `repository/`, and generated configuration must be present.
4. The transient package queue must be empty.
5. Repository symlinks must not be dangling.
6. The manifest must match schema, Ahriman version, repository, architecture, and expected stage.
7. No GitHub token or private-key material may be present.
8. Each OCI data layer must remain below the 8 GiB safety guard.

The archive and repository are copied into separate OCI layers but are always restored and promoted as one State image.

## Snapshot lifecycle

The Build job restores State `:main`, updates it after package processing, and uploads it as a short-lived Actions artifact with run metadata. The trusted reusable Publish workflow validates and safely extracts that artifact in a separate job, then the `pkgpool-state` staging job publishes a unique GHCR candidate. It is part of the same top-level Build workflow run, so the State concurrency lock remains held through final publication. The separate `pkgpool-publish` job updates and signs the repository, uploads the Release, requires an exact Release/local asset inventory match and verifies each server-reported digest, and only then creates a unique post-publication snapshot and advances `:main`.

Tags:

- `:main`: last successfully published State.
- `:candidate-<run-id>-<attempt>`: unsigned State awaiting publication.
- `:snapshot-<run-id>-<attempt>`: unique post-publication State snapshot.

Do not reuse an existing run-scoped tag. Tags are unique by workflow run ID and attempt, but GHCR tag immutability is not enforced by these scripts; operators must not repoint them. Keep the current and previous known-good State snapshots.

## Recovery

- A failed build leaves State `:main` unchanged.
- A failed Release upload leaves State `:main` unchanged.
- A failed State snapshot after Release upload can leave the public Release ahead of canonical State. Reconcile the Ahriman database, package archive, and Release assets before retrying or advancing `:main`.
- A missing or invalid Build Cache does not require restoring or reinitializing Repository State.

Do not rerun initialization to repair a failed build. Do not delete State directories to fit GHCR limits. If an authoritative State layer exceeds its guard, stop and redesign storage deliberately.
