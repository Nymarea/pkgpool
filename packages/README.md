# Package sources

This directory contains one subdirectory per **PKGBUILD package base**.

```text
packages/
└── <pkgbase>/
    ├── PKGBUILD
    ├── <pkgname>.install  # optional makepkg install script
    ├── local source files # optional; keep inside this package-base directory
    └── patches/           # optional patch organization
```

The directory name must match the `pkgbase` emitted by `makepkg --printsrcinfo`. A split PKGBUILD belongs in one directory and may produce multiple binary packages.

Local files referenced by a PKGBUILD's `source` array must remain inside that package-base directory and use paths relative to the PKGBUILD. Subdirectories such as `patches/` are valid when the source entry uses that relative path. Never reference files outside the package base; keep source filenames unique within each package base.

Do not create separate source trees for Stable, Testing, x86_64, aarch64, or `any`. Those are build and publication concerns, not separate source copies.


## Lifecycle

- Add or update a package by changing its package-base directory in a pull request.
- Retire a package by deleting its `PKGBUILD` in a reviewed pull request; the main-branch pipeline applies the removal to its isolated Ahriman State candidate.
- Removing only local source files does not retire a package.
- Do not edit Ahriman State or GitHub Release assets manually as part of normal package maintenance.

See [package maintenance](../docs/package-maintenance.md) for the complete lifecycle and versioning rules.
