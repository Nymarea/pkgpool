# Using the Nymarea pacman repository

## Current endpoint

- Repository: `nymarea-stable`
- Architecture: `x86_64`
- GitHub repository: `Nymarea/pkgpool`
- GitHub Release tag: `nymarea-stable-x86_64`

Testing and aarch64 endpoints are reserved and are not published.

## First-time installation

The first trust decision must be made out of band: a keyring package cannot bootstrap trust in the key that signs itself. Independently verify the full primary fingerprint before running the installer.

Download only the standalone installer (no repository clone is required):

```sh
curl --fail --location --proto '=https' --tlsv1.2 \
  --output nymarea-install.sh \
  https://raw.githubusercontent.com/Nymarea/pkgpool/main/scripts/install-repository.sh
```

Review the downloaded script, verify the fingerprint through an independently trusted Nymarea channel, then execute it:

```sh
sudo bash nymarea-install.sh
```

Expected primary fingerprint:

```text
4A27CE5E2C48FEDD643E7C3F5700D60C23B28F76
```

The installer does not require a Git checkout. It downloads `config/pkgpool.toml` and the shared config validator over HTTPS, then reads the repository name, architecture, Release URL, public-key URL, pacman paths, strict signature policy, and keyring package name from that single configuration source. It keeps only the bootstrap repository locator and an independent primary-key fingerprint pin in the installer itself. If `curl`, `gnupg`, or Python 3 is missing, it installs those bootstrap dependencies through a normal `pacman -Syu` transaction. It verifies the configured fingerprint against the independent pin and the downloaded key before importing or locally trusting it. It then writes the pacman repository drop-in, adds its Include line once, and installs the configured keyring package.

The configured repository stanza is:

```ini
[nymarea-stable]
SigLevel = PackageRequired DatabaseRequired TrustedOnly
Server = https://github.com/Nymarea/pkgpool/releases/download/$repo-$arch
```

The installer generates the same stanza from TOML; [the checked-in file](../config/pacman/nymarea-stable.conf) is reference output for manual review, not an independent settings source.

## Manual installation

If you prefer not to run the helper, download and inspect the key yourself:

```sh
curl --fail --location --proto '=https' --tlsv1.2 --output nymarea.gpg \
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
