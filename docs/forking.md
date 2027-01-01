# Forking and deploying pkgpool

This guide is for maintainers who want to operate an independent pacman repository from a fork of pkgpool. A fork is a separate repository service: it needs its own signing identity, GHCR storage, Release assets, and client repository name.

**Do not reuse Nymarea's private signing key, public fingerprint, keyring package, GHCR images, or Release endpoint.** Treat the Nymarea configuration in the source as an example to replace.

## 1. Create the fork and choose your identity

Choose these values before enabling Actions:

| Setting | Example | Meaning |
| --- | --- | --- |
| GitHub repository | `your-org/pkgpool` | Fork repository |
| Ahriman repository | `example-stable` | pacman repository section name |
| Architecture | `x86_64` | Initially supported build target |
| Release tag | `example-stable-x86_64` | Ahriman Release name |
| State image | `ghcr.io/your-org/pkgpool-state` | Authoritative persistent state |
| Cache image | `ghcr.io/your-org/pkgpool-build-cache` | Optional build cache |

The selected repository name, architecture, and Release tag are validated against the explicit `repository.supported_targets` tuples in `config/pkgpool.toml`. For a fork, update `[repository]` and its supported-target tuple together. Do not reintroduce target literals in validators or rely on workflow variables alone. The current upstream configuration deliberately supports only `nymarea-stable/x86_64`.

## 2. Replace repository-specific configuration

Search the fork for the Nymarea repository identity and update every applicable occurrence:

- `config/ahriman/pkgpool-publish.ini.example`: keep the GitHub identity placeholders intact; the publisher injects owner/repository values derived from `[github].repository`.
- `config/pkgpool.toml`: set `[github].repository` to the fork's owner/repository slug and `[oci].state_image` / `[oci].cache_image` to the fork's GHCR repositories. State, Release, Ahriman upload, and OCI metadata paths derive their values from these settings; do not duplicate owner/repository or image names in workflows or Ahriman profiles.
- `scripts/build-repository.sh`, `scripts/publish-repository.sh`, `scripts/state/publish.sh`, and `scripts/state/verify.sh`: these consume the central repository identity; keep their behavior aligned with the fork's supported-target tuple rather than adding local identity guards.
- `oci/pkgpool-state/Dockerfile`, `scripts/state/publish.sh`, `scripts/state/publish-cache.sh`, and `docs/`: keep source labels derived from `[github].repository` and image names derived from `[oci]`.
- `packages/nymarea-keyring/`, `scripts/validate-keyring.sh`, and the key-management/client documentation: replace the package name, keyring filenames, trust records, fingerprints, and install hook for your own key.
- `scripts/install-repository.sh`: change only the bootstrap repository locator and independent signing fingerprint; all operational installer settings are read from the fork's `config/pkgpool.toml`.

Use a consistent search to find remaining references:

```sh
grep -RIn --exclude-dir=.git \
  -e 'Nymarea' -e 'nymarea' -e 'ghcr.io/nymarea' .
```

Review every match. Some occurrences are historical attribution or upstream references and should not be changed blindly.

## 3. Generate your own signing key and keyring package

On a trusted Arch Linux machine, generate a dedicated OpenPGP signing key. The helper script can bootstrap the Nymarea keyring layout, but a fork must review and replace its identity and public key assets before publishing.

- Keep the private key offline and out of Git.
- Restrict both GitHub Environments, `pkgpool-state` and `pkgpool-publish`, to `main`.
- Put the unencrypted ASCII-armored private key in repository Actions secret `PKGPOOL_REPOSITORY_SIGNING_KEY` under Settings → Secrets and variables → Actions. The main-only Build workflow explicitly passes it to the trusted reusable publisher; Ahriman 2.24.0 requires an unencrypted key for non-interactive signing.
- Set the full uppercase 40-character primary-key fingerprint in `config/pkgpool.toml` under `[signing].public_key_fingerprint`; no Actions variable is required. Set `[ahriman].version` and `[ahriman].image` to the pinned runtime you intend to use; the image reference itself carries the SHA-256 digest, which is extracted and checked against the matching `[[ahriman.supported_runtimes]]` tuple. Set `[ahriman].uid` and `[ahriman].gid` to the service identity used by that image, and update `[[ahriman.supported_runtimes]]` with the exact version, image digest, and service UID/GID tuple only after verifying the image's actual identity. Runtime scripts read these values from TOML; the validation workflow reads the image reference for its direct Docker smoke tests.
- Build your own `*-keyring` package with your public binary keyring, owner-trust file, and revoked-key file.
- Update the package's install hook to call `pacman-key --populate <your-keyring-name>`.
- Verify the package contents and fingerprint in CI.

The keyring package cannot authenticate itself on first installation. Publish your fingerprint through an independent trusted channel and document the first-install bootstrap procedure for your users.

**Important:** `scripts/install-repository.sh` is the Nymarea-specific standalone bootstrap. A fork must change its bootstrap repository locator and independent primary-key fingerprint, then set and validate all operational values in the fork's `config/pkgpool.toml`. The installer reads repository identity, Release URL, key URL, pacman paths, signature policy, and keyring package name from that TOML through the shared validator. Do not offer the upstream bootstrap unchanged.

See [key management](key-management.md) for the detailed signing and rotation model.

## 4. Configure GitHub Actions and GHCR

In the fork's repository settings:

1. Enable GitHub Actions.
2. Create the `pkgpool-state` and `pkgpool-publish` Environments and restrict deployments to `main`. Add repository Actions secret `PKGPOOL_REPOSITORY_SIGNING_KEY` under Settings → Secrets and variables → Actions. Set the public fingerprint in `config/pkgpool.toml`; do not create a duplicate Actions variable.
3. Ensure the workflow's `GITHUB_TOKEN` has the permissions declared in each job. Initialize the empty State once using the dedicated workflow before starting package builds.
4. Allow Actions to publish packages to GHCR.
5. After the first State and Cache package is created, open each package's settings and grant the fork repository Actions read/write access. Keep both images private.
6. Confirm the State package and Cache package are separate; never store the signing key in either image.

The Cache is optional. The State image is authoritative and must be retained and backed up. Do not run initialization again to repair an existing repository.

## 5. Configure the client repository

Choose a unique pacman repository name and publish only after the first signed Release exists. Your client instructions should use your own Release URL and strict signature policy, for example:

```ini
[example-stable]
SigLevel = PackageRequired DatabaseRequired TrustedOnly
Server = https://github.com/your-org/pkgpool/releases/download/$repo-$arch
```

Replace the example with your actual GitHub owner, repository, Ahriman repository name, and supported architecture. Document the independent fingerprint verification and keyring bootstrap before asking users to enable the repository.

## 6. Validate before production use

Before accepting package contributions or announcing the repository:

- Run `bash scripts/check.sh` on an Arch development host.
- Run the GitHub validation workflow and resolve every failure.
- Run the initialization workflow exactly once for a genuinely empty repository.
- Publish a small test package through the normal build/publish pipeline.
- On a clean Arch Linux installation, bootstrap and independently verify the public key, install your keyring package, synchronize with strict signature requirements, and install the test package.
- Confirm that the published database and every package signature verify.
- Test State restore from the latest snapshot and confirm that a missing Cache does not prevent a build.

Do not claim production readiness until the clean-client installation and State recovery tests pass.

## 7. Fork maintenance

Keep your fork synchronized with upstream deliberately. Review architecture and workflow changes before merging them because they can affect State formats, signing, or publication semantics. Back up the current and previous known-good State snapshots and keep signing-key recovery material offline.

For changes to PKGBUILDs, use [package maintenance](package-maintenance.md). For routine workflow operation and failure recovery, use [GitHub Actions operations](github-actions.md).
