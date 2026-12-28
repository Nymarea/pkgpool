# Forking and operating your own pkgpool repository

A fork is an independent package repository service. It must use its own GitHub identity, GHCR State and Cache images, pacman repository ID, signing key, and public keyring package.

**Never reuse Nymarea's private key, public keyring identity, or persistent State.** Start with a new signing key and an empty State.

## 1. Prepare GitHub

1. Fork this repository into the account or organization that will own the repository.
2. Keep the default branch named main, or update every workflow branch filter.
3. Enable GitHub Actions and review all workflows before enabling publication.
4. Ensure the workflows can publish packages with GITHUB_TOKEN. Explicit workflow permission blocks remain authoritative.
5. Keep your GHCR State and Cache packages private and grant your fork's Actions workflow read/write access:
   - ghcr.io/OWNER/REPOSITORY-state
   - ghcr.io/OWNER/REPOSITORY-build-cache
6. Keep GitHub Releases enabled; Releases are the public pacman download endpoint.

## 2. Choose your identity

Decide these values before the first workflow run:

| Setting | Example | Purpose |
| --- | --- | --- |
| GitHub owner | example-org | GHCR namespace and Ahriman upload owner |
| GitHub repository | my-pkgpool | GitHub upload target |
| pacman repository ID | example-stable | Ahriman repository and pacman.conf section |
| Architecture | x86_64 | Build target and Release path |
| Release tag | example-stable-x86_64 | Ahriman full Release naming |
| Keyring package | example-keyring | Client trust bootstrap |

Search the fork for upstream identity strings:

    grep -RInE 'Nymarea|nymarea|pkgpool' --exclude-dir=.git .

Review each match; do not blindly replace historical explanations or upstream references.

Update all active project identifiers in:
- Ahriman publish profile: set owner to your GitHub owner and repository to your fork's repository name. The owner is read from GITHUB_REPOSITORY_OWNER; the repository field currently says pkgpool.
- Workflows: change GHCR image names, pacman repository ID, architecture, Release tag, and any owner/repository literals.
- OCI Dockerfiles and manifest scripts: make State and Cache image references point to your own GHCR packages.
- Package and keyring files: rename the upstream nymarea-keyring package and all keyring payload/install-hook names consistently.
- Documentation: replace upstream-only names, fingerprints, and URLs with your own values.

The Release verification script uses the Actions-provided GITHUB_REPOSITORY value, so do not replace that with a fixed upstream repository. Do not enable another architecture or channel just by changing a label; each target needs a separately tested State/Release lifecycle.

## 3. Generate a new signing key

On a trusted Arch Linux machine, install GnuPG and run:

    PKGPOOL_GITHUB_REPOSITORY=OWNER/REPOSITORY \
      PKGPOOL_GPG_UID="Example Package Repository" \
      bash scripts/create-signing-key.sh

The script creates a dedicated Ed25519 key, public exports, keyring assets, and a fingerprint record. The private key is deliberately unencrypted because the pinned Ahriman 2.24.0 integration imports it non-interactively.

Set these GitHub Actions values in your fork:

| Type | Name | Value |
| --- | --- | --- |
| Secret | PKGPOOL_GPG_PRIVATE_KEY | Complete private-key.asc contents |
| Variable | PKGPOOL_GPG_KEY | Full 40-character primary-key fingerprint |

For example:

    gh secret set PKGPOOL_GPG_PRIVATE_KEY --repo OWNER/REPOSITORY < /path/to/private-key.asc
    gh variable set PKGPOOL_GPG_KEY --repo OWNER/REPOSITORY --body "FULL_FINGERPRINT"

Keep private-key.asc and the generated gnupg directory secret. Never commit them, put them in GHCR, include them in a Release, or expose them to PKGBUILD execution. Keep an offline backup.

## 4. Create your own keyring package

The upstream nymarea-keyring package is an example, not a package to publish unchanged.

1. Copy packages/nymarea-keyring to a directory named for your keyring package base.
2. Update pkgbase, pkgname, description, maintainer, and version in PKGBUILD.
3. Rename the keyring assets to your own basename: NAME.gpg, NAME-trusted, and NAME-revoked.
4. Update the install hook to run pacman-key --populate NAME.
5. Replace the public keyring payload with the new key generated for this fork. Never copy the upstream Nymarea key.
6. Recalculate PKGBUILD checksums.
7. Update validation scripts and documentation that reference the upstream package path or keyring basename.
8. Build and inspect the package, then test pacman-key --populate in a disposable Arch environment.

The public keyring assets may be committed. The signing private key must not be.

## 5. Initialize and publish

1. Confirm all workflow and OCI references point to your fork.
2. Confirm Build has no signing key or Release write permission; only Publish receives those privileges.
3. Run package-source validation.
4. Add at least one reviewed PKGBUILD, such as your keyring package.
5. Merge the reviewed change to main. The first trusted build can initialize empty State only when no compatible State exists and no public Release already exists.
6. Alternatively, run the manual Initialize Ahriman state workflow once before the first package build.
7. Confirm State was created in your private GHCR package. Cache creation is optional.
8. Confirm the Release contains the signed repository database and signature, package archives, and package signatures.
9. Test from a clean Arch Linux installation before announcing the repository.

Never rerun initialization to recover a failed build or overwrite an existing State. Restore a known-good snapshot or follow the recovery guide.

## 6. Configure client systems

Publish your public key fingerprint through an independent trusted channel. On a clean client, download the public binary keyring from your reviewed source, inspect its full fingerprint, compare it with the independently published fingerprint, and only then locally trust it.

Use strict signature requirements. Replace the example values below:

    [example-stable]
    SigLevel = PackageRequired DatabaseRequired TrustedOnly
    Server = https://github.com/OWNER/REPOSITORY/releases/download/$repo-$arch

Then synchronize and install your keyring package:

    sudo pacman -Sy
    sudo pacman -S example-keyring

Do not use TrustAll, optional package signatures, or disabled signature verification as a workaround.

## 7. Fork readiness checklist

- [ ] GHCR State and Cache references point to your own private packages.
- [ ] Your fork's Actions workflow has GHCR read/write access.
- [ ] Ahriman upload profile points to your GitHub owner and repository.
- [ ] Repository ID, architecture, Release tag, and workflow filters agree.
- [ ] A new signing key is stored only as an Actions secret and offline backup.
- [ ] The public keyring package contains only your public key and matching trust metadata.
- [ ] No Nymarea secret, key, State image, or Cache image is reused.
- [ ] Validation passes.
- [ ] The first Release is verified and tested from a clean Arch client.
- [ ] Branch protection requires review and successful validation before trusted publication.

## Upstream scope

Nymarea currently operates one Stable repository on x86_64, named nymarea-stable. Fingerprints and Release URLs in other pages describe Nymarea only. A fork must generate and publish its own values.
