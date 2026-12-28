# Using the Nymarea pacman repository

## Current endpoint

- pacman repository: `nymarea-stable`
- architecture: `x86_64`
- GitHub repository: `Nymarea/pkgpool`
- GitHub Release tag: `nymarea-stable-x86_64`

Testing and aarch64 endpoints are reserved but not published.

## pacman.conf

After the first successful publication and trusted public-key distribution, add this to `/etc/pacman.conf`:

```ini
[nymarea-stable]
SigLevel = PackageRequired DatabaseRequired TrustedOnly
Server = https://github.com/Nymarea/pkgpool/releases/download/$repo-$arch
```

`$repo` expands to `nymarea-stable` and `$arch` expands to `x86_64`. Pacman then appends the requested database or package asset name.

`PackageRequired DatabaseRequired TrustedOnly` requires a valid signature for every package archive and the repository database. Pacman must already trust the Nymarea signing key.

Do not add this section before the release exists and the signing key is trusted.

## Trust the repository key

The `nymarea-keyring` package distributes the public signing key and its owner-trust/revocation metadata under `/usr/share/pacman/keyrings/`. The first installation still requires an out-of-band fingerprint check: a keyring package cannot bootstrap trust in its own signing key.

For the initial bootstrap, download the public binary keyring and compare its full fingerprint with the independently published Nymarea fingerprint before locally trusting it:

```sh
curl -fLO https://raw.githubusercontent.com/Nymarea/pkgpool/main/packages/nymarea-keyring/nymarea.gpg
sudo pacman-key --add nymarea.gpg
sudo pacman-key --finger 4A27CE5E2C48FEDD643E7C3F5700D60C23B28F76
sudo pacman-key --lsign-key 4A27CE5E2C48FEDD643E7C3F5700D60C23B28F76
sudo pacman -Sy
sudo pacman -S nymarea-keyring
```

The fingerprint must be verified through an independent trusted Nymarea channel; downloading a key and its fingerprint from the same untrusted source is not independent verification.

## Install

```sh
sudo pacman -S <package-name>
```

## Future targets

When Testing is published, it will use the same path pattern:

```ini
[nymarea-testing]
SigLevel = Optional DatabaseRequired
Server = https://github.com/Nymarea/pkgpool/releases/download/$repo-$arch
```

Do not add this section until its corresponding release exists and its signing key is trusted. The same convention is reserved for a future aarch64-compatible target.

## Troubleshooting

- **Unknown trust or invalid database signature:** verify the imported public key, its full fingerprint, local trust, and the signature asset in the release.
- **404 from GitHub:** verify that the release tag for `$repo-$arch` exists and contains the database and signature assets.
- **Database not found:** ensure the pacman section name matches the Ahriman repository name exactly.
- **Package not found:** ensure that the package was built for the selected architecture and published to the selected channel.

Do not weaken signature verification as a routine workaround. Resolve the key, signature, or publication mismatch instead.
