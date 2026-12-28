# Nymarea signing keys and pacman keyring

## Trust model

pkgpool uses one dedicated OpenPGP key to sign:

- every package archive;
- the pacman repository database.

The Publish job imports the private key into a temporary GnuPG home, marks the key as ultimately trusted for Ahriman, signs the repository, verifies the detached signatures, and removes the temporary key home when the job exits.

The key is not a personal key. Never commit private-key material to Git, place it in a GHCR image, include it in a Release, or expose it to PKGBUILD execution.

Ahriman 2.24.0 does not support passphrase-protected signing keys. The exported CI key is therefore unencrypted. Restrict access to the GitHub Actions secret, keep a protected offline backup, and rotate the key if exposure is suspected.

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

Create the following repository settings:

| Type | Name | Value |
| --- | --- | --- |
| Secret | `PKGPOOL_GPG_PRIVATE_KEY` | Complete ASCII-armored private key |
| Variable | `PKGPOOL_GPG_KEY` | Full primary-key fingerprint |

With GitHub CLI:

```sh
gh secret set PKGPOOL_GPG_PRIVATE_KEY --repo Nymarea/pkgpool < ~/.local/share/nymarea/pkgpool-signing/private-key.asc
gh variable set PKGPOOL_GPG_KEY --repo Nymarea/pkgpool --body "$(cat ~/.local/share/nymarea/pkgpool-signing/fingerprint.txt)"
```

The secret is consumed only by the Publish job. The Build job must never receive it.

## Pacman keyring package

The project will provide a small `nymarea-keyring` package. Its payload follows the native pacman keyring layout:

```text
/usr/share/pacman/keyrings/
├── nymarea.gpg
├── nymarea-trusted
└── nymarea-revoked
```

The package install/upgrade hook runs:

```sh
pacman-key --populate nymarea
```

This imports the public key, applies owner-trust metadata, and processes revoked keys. The public key and these three files may be committed; the private key and GnuPG home may not.

The initial package source must not be built until the public key assets have been generated and reviewed. Do not add placeholder key material.

## First-install bootstrap

A keyring package cannot establish trust in the key that signs that same package. The first trust decision must therefore be made out of band:

1. Obtain the armored public key from the official Nymarea source.
2. Compare its full fingerprint with a fingerprint published through an independently trusted Nymarea channel.
3. Import and locally sign the key:

```sh
sudo pacman-key --add nymarea-repository-key.asc
sudo pacman-key --finger <FULL_FINGERPRINT>
sudo pacman-key --lsign-key <FULL_FINGERPRINT>
```

4. Add the `nymarea-stable` repository with strict signature requirements:

```ini
[nymarea-stable]
SigLevel = PackageRequired DatabaseRequired TrustedOnly
Server = https://github.com/Nymarea/pkgpool/releases/download/$repo-$arch
```

5. Synchronize and install the keyring package:

```sh
sudo pacman -Sy
sudo pacman -S nymarea-keyring
```

After bootstrap, the keyring package keeps the system keyring synchronized. Do not use `TrustAll`, `SigLevel = Optional`, or disable signature verification to work around trust errors.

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
