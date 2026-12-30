# Nymarea signing keys and pacman keyring

## Trust model

pkgpool uses one dedicated OpenPGP key to sign:

- every package archive;
- the pacman repository database.

The trusted Publish job imports the private key into a fresh temporary GnuPG home under `RUNNER_TEMP`, outside the State tree. It signs the canonical pacman repository database path and every package archive with GPG, verifies every detached signature, and only then invokes Ahriman's `repo-sync` command once to synchronize the verified repository assets with GitHub Releases. The temporary GnuPG home is removed when the job exits. The publisher rejects a pre-existing `.gnupg` path in State, including symlinks, so untrusted build output cannot redirect secret writes into snapshot content. PKGBUILD execution never receives the signing key or Release credentials.

The key is not a personal key. Never commit private-key material to Git, place it in a GHCR image, include it in a Release, or expose it to PKGBUILD execution.

The current CI integration expects an unencrypted exported signing key so it can import it non-interactively. Restrict access to the GitHub Actions secret, keep a protected offline backup, and rotate the key if exposure is suspected. Never place the key in the build cache, State image, repository tree, or Release.

## Generate the signing key

Run this on a trusted Arch Linux machine from a checkout of pkgpool:

```sh
bash scripts/create-signing-key.sh
```

The script creates a dedicated GnuPG home and exports:

| File | Purpose | Git allowed? |
| --- | --- | --- |
| `private-key.asc` | Secret key imported by the Publish job | **Never** |
| `public-key.asc` | Armored public key for initial trust bootstrap | Yes |
| `keyring/nymarea.gpg` | Pacman binary keyring | Yes |
| `keyring/nymarea-trusted` | Pacman owner-trust metadata | Yes |
| `keyring/nymarea-revoked` | Revoked key list, initially empty | Yes |
| `fingerprint.txt` | Full 40-character fingerprint | Public metadata |

The default output directory is `~/.local/share/nymarea/pkgpool-signing`. The script refuses to overwrite an existing directory. It creates an Ed25519 signing key with a two-year expiry and does not use a passphrase because of the Ahriman limitation.

Do not upload the private GnuPG home or `private-key.asc` to GitHub. Keep the full fingerprint in a separate trusted record.

## Configure GitHub Actions

Create the following GitHub Environments and restrict both to deployments from `main` only:

- `pkgpool-state`: candidate State staging and manual State initialization.
- `pkgpool-publish`: trusted Release publication.

Add this **repository Actions secret** under **Settings → Secrets and variables → Actions**:

| Type | Name | Value |
| --- | --- | --- |
| Repository secret | `PKGPOOL_REPOSITORY_SIGNING_KEY` | Complete ASCII-armored private key |

The public fingerprint is maintained in `config/pkgpool.toml` under `[signing].public_key_fingerprint`. This central value must match `fingerprint.txt` and the public keyring package. No duplicate GitHub Actions variable is needed.

The trusted main-only Build workflow passes this secret explicitly to the reusable publisher. The secret is not available to the unprivileged package-build job. Keep the `pkgpool-publish` Environment as a main-only deployment gate; the private key itself is deliberately stored as an Actions repository secret so the main workflow can pass it explicitly through the reusable-workflow contract instead of relying on implicit Environment-secret lookup. Remove obsolete `PKGPOOL_RELEASE_SIGNING_KEY` Environment secret and legacy `PKGPOOL_GPG_PRIVATE_KEY` repository secret after the new secret is configured and the workflow change is merged.

Set the repository Actions secret through GitHub repository settings. Do not expose its value in shell history, terminal output, logs, issues, pull requests, or chat.

The signing key is passed only to the trusted reusable publisher and is consumed by its preflight and Publish jobs. A `signing-preflight` job first imports the explicitly passed repository Actions secret, checks its fingerprint against central config, and verifies that it can sign without a passphrase before candidate State staging. The Build job receives neither the signing key nor GitHub Release write permission. The workflow uses the automatically provided `GITHUB_TOKEN`; no personal access token is required.

## Pacman keyring package

The repository provides the architecture-independent `nymarea-keyring` package. Its payload follows pacman's native keyring layout:

```text
/usr/share/pacman/keyrings/
├── nymarea.gpg
├── nymarea-trusted
└── nymarea-revoked
```

The package depends on `pacman` and runs `pacman-key --populate nymarea` after installation and upgrade. The hook imports the public key, applies owner-trust metadata, and processes revoked keys. The three public keyring assets are maintained beside the PKGBUILD at `packages/nymarea-keyring/` and validated in CI.

The current primary-key fingerprint is:

```text
4A27CE5E2C48FEDD643E7C3F5700D60C23B28F76
```

A keyring package cannot establish trust in the key that signs that same package. The first trust decision must therefore be made out of band.

## First-install bootstrap

The recommended path is the reviewed installer script in this repository. It downloads the public key over HTTPS, checks the exact primary fingerprint from `config/pkgpool.toml`, imports and locally trusts the key, writes a strict pacman repository drop-in, and installs the keyring package:

```sh
git clone --depth 1 https://github.com/Nymarea/pkgpool.git
cd pkgpool
less scripts/install-repository.sh
sudo bash scripts/install-repository.sh
```

Read the script before running it. The expected fingerprint is `4A27CE5E2C48FEDD643E7C3F5700D60C23B28F76`; verify this value through an independently trusted Nymarea channel. The script refuses to continue if the downloaded key does not contain exactly that primary fingerprint.

For a manual bootstrap:

1. Download the public binary keyring:

```sh
curl --fail --location --output nymarea.gpg \
  https://raw.githubusercontent.com/Nymarea/pkgpool/main/packages/nymarea-keyring/nymarea.gpg
```

2. Inspect the key and verify its full fingerprint independently:

```sh
gpg --show-keys --with-fingerprint nymarea.gpg
```

3. Only after the fingerprint matches, import and locally trust it:

```sh
sudo pacman-key --add nymarea.gpg
sudo pacman-key --lsign-key 4A27CE5E2C48FEDD643E7C3F5700D60C23B28F76
```

4. Add the strict repository configuration from `config/pacman/nymarea-stable.conf` to pacman's configuration (or include that file), then synchronize and install the keyring package:

```sh
sudo pacman -Syu nymarea-keyring
```

The keyring package cannot bootstrap trust in the key that signs itself. The first trust decision must be made out of band. Do not use `TrustAll`, `SigLevel = Optional`, or disable signature verification.

## Rotation and revocation

A signing-key rotation must be staged, not performed as a one-step replacement:

1. Generate the replacement key in a separate secure environment.
2. Add the new public key to the keyring package while retaining the current key.
3. Publish and install that keyring update using the old trusted key.
4. Switch the repository signing variable/secret to the new key.
5. Verify package and database signatures from a clean client.
6. Only after clients have had a reasonable migration window, mark the old key revoked in `nymarea-revoked` and publish a further keyring update.

Never remove the old key before clients can authenticate the update that introduces the replacement key.

## Backup and recovery

- Keep at least one encrypted offline backup of the private key and its recovery material.
- Keep a separate copy of the full fingerprint and key creation/expiry dates.
- Limit who can edit Actions secrets and the publication workflow.
- If the key is compromised, stop publication, revoke it, generate a replacement, and follow the staged rotation procedure.
- Do not overwrite or silently replace a published key. Treat fingerprint changes as a security event.

## References

- [Ahriman 2.24.0 signing configuration](https://ahriman.readthedocs.io/en/stable/configuration.html)
- [Ahriman 2.24.0 repository signing FAQ](https://ahriman.readthedocs.io/en/stable/faq/general.html)
- [pacman-key keyring package format](https://man.archlinux.org/man/pacman-key.8)
- [pacman signature policy](https://man.archlinux.org/man/pacman.conf.5)
