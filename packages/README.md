# Package sources

This directory contains one subdirectory per **PKGBUILD package base**.

```text
packages/
└── <pkgbase>/
    ├── PKGBUILD
    ├── files/       # optional local source files
    └── patches/     # optional patches
```

The directory name must match the `pkgbase` emitted by `makepkg --printsrcinfo`. A split PKGBUILD belongs in one directory and may produce multiple binary packages.

Package-specific source material may live in additional subdirectories and be referenced explicitly by the PKGBUILD. For example, `nymarea-keyring/keyrings/` contains the public pacman keyring payload installed by the `nymarea-keyring` package.

Do not create separate source trees for Stable, Testing, x86_64, aarch64, or `any`. Those are build and publication concerns, not separate source copies.
