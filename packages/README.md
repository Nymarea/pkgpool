# Package sources

This directory contains one subdirectory per **PKGBUILD package base**. No package sources are included at bootstrap.

```text
packages/
└── <pkgbase>/
    ├── PKGBUILD
    ├── files/       # optional local source files
    └── patches/     # optional patches
```

The directory name must match the `pkgbase` emitted by `makepkg --printsrcinfo`. A split PKGBUILD belongs in one directory and may produce multiple binary packages.

Do not create separate source trees for Stable, Testing, x86_64, aarch64, or `any`. Those are build and publication concerns, not separate source copies.
