# Using the Nymarea pacman repository

## Current endpoint

- Repository: `nymarea-stable`
- Architecture: `x86_64`
- GitHub repository: `Nymarea/pkgpool`
- GitHub Release tag: `nymarea-stable-x86_64`

Testing and aarch64 endpoints are reserved and are not published.

## First-time installation

The first trust decision must be made out of band. A keyring package cannot bootstrap trust in the key that signs itself.

The recommended installer downloads the public key over HTTPS, verifies its exact primary fingerprint, imports and locally trusts the key, writes a dedicated pacman repository configuration drop-in, and installs `nymarea-keyring`.

Clone the repository, inspect the installer, then run it:

```sh
git clone --depth 1 https://github.com/Nymarea/pkgpool.git
cd pkgpool
less scripts/install-repository.sh
sudo bash scripts/install-repository.sh
```

Expected primary fingerprint:

```text
4A27CE5E2C48FEDD643E7C3F5700D60C23B28F76
```

Verify that value through an independently trusted Nymarea channel before running the installer. The script pins this fingerprint and fails if the downloaded key differs. It does not disable package or database signature verification.

The installer creates `/etc/pacman.d/nymarea-stable.conf` and adds an `Include` line to `/etc/pacman.conf` if needed. The repository stanza is:

```ini
[nymarea-stable]
SigLevel = PackageRequired DatabaseRequired TrustedOnly
Server = https://github.com/Nymarea/pkgpool/releases/download/$repo-$arch
```

The same stanza is available as [a standalone configuration file](../config/pacman/nymarea-stable.conf).

## Manual installation

If you prefer not to run the helper, download and inspect the key yourself:

```sh
curl --fail --location --output nymarea.gpg \
  https://raw.githubusercontent.com/Nymarea/pkgpool/main/packages/nymarea-keyring/nymarea.gpg
gpg --show-keys --with-fingerprint nymarea.gpg
```

After independently confirming the full fingerprint:

```sh
sudo pacman-key --add nymarea.gpg
sudo pacman-key --lsign-key 4A27CE5E2C48FEDD643E7C3F5700D60C23B28F76
```

Add the repository stanza above to pacman configuration, then run:

```sh
sudo pacman -Syu nymarea-keyring
```

The keyring package keeps public keys and trust/revocation metadata synchronized. Do not use `TrustAll`, `SigLevel = Optional`, or disable signature verification.

## Install packages

```sh
sudo pacman -S <package-name>
```

## Future targets

Testing and aarch64 are reserved but not currently published. Do not add repository sections until the corresponding signed Release assets exist and their signing keys are trusted.

## Troubleshooting

- **Unknown trust or invalid database signature:** verify the imported key, full fingerprint, local trust, and Release signature assets.
- **404 from GitHub:** confirm the signed Release tag exists and contains database and signature assets.
- **Database not found:** ensure the pacman section name matches the Ahriman repository name exactly.
- **Package not found:** ensure the package was built for the selected architecture and published to the selected channel.
- **Installer refuses the key:** stop. Do not bypass the fingerprint check; verify the key through an independent Nymarea channel.

Never weaken signature verification as a routine workaround.
