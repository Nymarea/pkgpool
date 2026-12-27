# Ahriman Repository State

## Purpose

Repository State is the authoritative persistent data for the nymarea-stable / x86_64 Ahriman instance. It is stored in ghcr.io/nymarea/pkgpool-state.

## Included paths

~~~text
/var/lib/ahriman/
├── ahriman.db
├── archive/
│   └── packages/
├── repository/
│   └── nymarea-stable/
│       └── x86_64/
└── .config/
    └── ahriman/
~~~

The archive and repository directories are a single consistency unit. Repository package entries are symlinks into archive/packages; both must be restored together, with symlinks and ownership preserved.

Generated .config/ahriman files are created by Ahriman service-setup. They are part of the State because Ahriman 2.22+ stores generated service and devtools configuration below the repository root.

## Excluded paths

- chroot/: build environment, stored in the separate Build Cache image.
- cache/: local PKGBUILD and VCS cache, stored in Build Cache.
- pacman/: pacman database cache, stored in Build Cache.
- packages/<repository>/<architecture>/: temporary prebuilt-package queue; must be empty before a candidate is accepted.
- GnuPG home, GitHub credentials, active publish configuration, and all other secrets.

## Consistency checks

Before a candidate can be published:

1. ahriman.db must exist.
2. archive/packages and repository/nymarea-stable/x86_64 must exist.
3. Repository symlinks must not be dangling.
4. The transient packages/nymarea-stable/x86_64 queue must be empty.
5. The State manifest must match schema version, Ahriman image, repository, and architecture.
6. No private-key or token material may be present.

Do not edit Ahriman's internal database or repository tree manually. Use Ahriman commands and preserve the whole managed tree.

## Snapshot lifecycle

The build job restores State main and creates a unique candidate. The publish job signs the repository database and uploads assets. Only after Release asset verification does it create a signed immutable snapshot and promote main.

State snapshots are recovery points. Never mutate or overwrite an existing snapshot.
