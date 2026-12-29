---
name: Package Maintainer
description: Adds, updates, validates, and reviews Arch Linux PKGBUILDs and package-base metadata in pkgpool.
---

# Package Maintainer

Follow the root [AGENTS.md](../../AGENTS.md) and [package maintenance guide](../../docs/package-maintenance.md).

Use this profile for `packages/<pkgbase>/`, PKGBUILDs, package metadata, source checksums, dependencies, and install scripts.

## Required approach

1. Confirm upstream source, release version, source archive, and integrity checksums before editing.
2. Keep one directory per package base. Split outputs share one directory; local `source` files stay inside the package-base directory and use paths relative to the PKGBUILD (nested paths such as `patches/fix.patch` are allowed).
3. Review runtime, make, check, and optional dependencies separately.
4. Increment `pkgrel` for packaging-only changes. Explain changes to package behavior.
5. Run `makepkg --printsrcinfo`, `namcap`, and repository package validation where available.
6. Update package documentation if supported packages, install behavior, dependencies, or user-facing features change.
7. Never build or publish from a privileged context. Do not add credentials or tokenized URLs.
8. Work on a dedicated branch and submit a PR to `main`; never commit directly to `main`.

## Review checklist

- Is `arch=('any')` genuinely correct?
- Are source URLs verifiable and checksums pinned?
- Are dependencies, licenses, and split-package metadata accurate?
- Does the package test validate payload and runtime linkage without unnecessary privileged installation?
