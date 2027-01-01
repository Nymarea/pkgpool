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

Generated `.config/ahriman` files are created by Ahriman's `service-setup`. They are part of State because they describe the initialized service configuration. The pinned Ahriman version, immutable OCI image reference (including its digest), and service UID/GID are declared centrally in `config/pkgpool.toml` under `[ahriman]`; the digest is extracted from the image reference and checked against one explicit `supported_runtimes` tuple. Initialization and configuration validation do not require Docker `--privileged`.

## Permission and symlink contract

Ahriman currently runs as UID/GID `643:643`, read from `[ahriman].uid` and `[ahriman].gid` in `config/pkgpool.toml` and validated against the explicit `[[ahriman.supported_identities]]` list. The pair must match the pinned image's actual service account. The State root, SQLite database, archive, repository, generated configuration, and State OCI layer ownership all derive from those values. All directories under `archive/packages`, `archive/repos`, `repository`, and `.config/ahriman` must be owner-writable/searchable; regular State files must remain owner-readable. Restore normalizes directory ownership and write/search bits without recursively changing package-file modes. Disposable Cache ownership is not rewritten by the State restore path.

Repository symlinks are constrained to the repository architecture directory:

- Package and package-signature links must resolve to the same-named file in Ahriman’s canonical `archive/packages/{first-letter}/{package-base}/` tree.
- The `.db`, `.files`, and `.db.sig` compatibility aliases may point only to their corresponding canonical `.tar.gz` files in the same repository directory.
- No other repository symlink, nested repository directory, special file, or unexpected repository asset is accepted.
- Symlinks are not permitted in `archive` or generated configuration. `.config/` must contain only the canonical `ahriman/` directory; every entry below `.config/ahriman/` is checked for expected UID/GID when permission validation is enabled. Cache symlinks must remain inside their own Cache root; absolute symlinks are permitted only inside the devtools chroot, where they are interpreted after chroot.

The shared `validate-state-tree.py`, `extract-candidate-artifact.py`, `validate-candidate-state.py`, and `state/verify.sh` all read the selected repository identity from the shared TOML parser. Their required repository paths, metadata aliases, candidate inventory checks, and manifest checks therefore move together when a supported target is changed.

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

The Build workflow emits a short-lived transfer envelope containing the authoritative State paths plus the three optional Cache roots. This envelope is untrusted input, not a State image. The trusted staging job validates it before extraction and then publishes only the explicit Repository State allowlist; `chroot/`, `cache/`, and `pacman/` never enter the State OCI image.

Before extraction and publication:

1. Candidate metadata must match the triggering workflow run, attempt, and head SHA.
2. Package-base selections must use valid tokens, contain no duplicates, and have no overlap between updates and retirements. The Build job records both the requested selection and its expanded package-base list; `all` is allowed as the sole requested update token alongside explicit retirements.
3. The tar archive must contain only the approved State/Cache roots, with required directories and a non-empty regular SQLite database.
4. Absolute/traversing paths, duplicate members, hard links, special files, symlink-parent traversal, non-canonical repository links, and links escaping their own Cache root are rejected.
5. SQLite journal/WAL/SHM sidecars, the GnuPG home, non-empty transient package queues, and unexpected top-level or repository assets are rejected.
6. The expanded update list must match actual package archives and repository links; retired package bases must no longer have repository links. State ownership and write/search permissions must satisfy the configured Ahriman UID/GID before a candidate State image can be published.
7. No GitHub token or private-key material may be present.
8. Each OCI data layer and transfer artifact must remain below the 8 GiB safety guard.

Restore extracts into a private sibling staging directory, normalizes only authoritative State ownership and directory permissions, validates the complete tree, and publishes the manifest and State directory only after validation succeeds. A failed extraction is discarded and the same destination can be retried. The archive and repository are copied into separate OCI layers but are always restored and promoted as one State image.

## Snapshot lifecycle

The Build job restores State `:main`, updates it after package processing, and uploads it as a short-lived Actions artifact with run metadata. The trusted reusable Publish workflow validates and safely extracts that artifact in a separate job, then the `pkgpool-state` staging job publishes a unique GHCR candidate. It is part of the same top-level Build workflow run, so the State concurrency lock remains held through final publication. The separate `pkgpool-publish` job updates and signs the repository, uploads the Release, requires an exact Release/local asset inventory match and verifies each server-reported digest, and only then creates a unique post-publication snapshot and advances `:main`.

Tags:

- `:main`: last successfully published State.
- `:candidate-<run-id>`: unsigned State awaiting publication.
- `:snapshot-<run-id>`: unique post-publication State snapshot.

Do not reuse an existing run-scoped tag. Tag names are unique by workflow run ID. The manifest separately records and validates the producer attempt. GHCR tag immutability is not enforced by these scripts; operators must not repoint an existing run-scoped tag. Keep the current and previous known-good State snapshots.

## Recovery

- A failed build leaves State `:main` unchanged.
- A failed Release upload leaves State `:main` unchanged.
- A failed State snapshot after Release upload can leave the public Release ahead of canonical State. Reconcile the Ahriman database, package archive, and Release assets before retrying or advancing `:main`.
- A missing or invalid Build Cache does not require restoring or reinitializing Repository State.

Do not rerun initialization to repair a failed build. Do not delete State directories to fit GHCR limits. If an authoritative State layer exceeds its guard, stop and redesign storage deliberately.
