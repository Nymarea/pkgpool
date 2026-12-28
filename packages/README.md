# Package sources

This directory contains one subdirectory per **PKGBUILD package base**.

```text
packages/
└── <pkgbase>/
    ├── PKGBUILD
    ├── <pkgname>.install  # optional makepkg install script
    ├── local source files # optional
    └── patches/           # optional patch organization
```

The directory name must match the `pkgbase` emitted by `makepkg --printsrcinfo`. A split PKGBUILD belongs in one directory and may produce multiple binary packages.

Local files referenced by a PKGBUILD's `source` array must be stored beside that PKGBUILD, as required by makepkg. Keep source filenames unique within each package base.

Do not create separate source trees for Stable, Testing, x86_64, aarch64, or `any`. Those are build and publication concerns, not separate source copies.
