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
SigLevel = Optional DatabaseRequired
Server = https://github.com/Nymarea/pkgpool/releases/download/$repo-$arch
```

`$repo` expands to `nymarea-stable` and `$arch` expands to `x86_64`. Pacman then appends the requested database or package asset name.

`SigLevel = Optional DatabaseRequired` allows unsigned package archives but requires a valid repository database signature. This matches the initial Ahriman configuration, which signs the repository database.

Do not add this section before the release exists and the signing key is trusted.

## Trust the repository key

Obtain the Nymarea repository **public** signing key through a trusted distribution channel. Do not trust a key merely because it was downloaded from the same unauthenticated repository it authenticates.

For a locally supplied armored public key:

```sh
sudo pacman-key --add nymarea-repository-key.asc
sudo pacman-key --lsign-key <FULL_FINGERPRINT>
sudo pacman -Sy
```

A future `nymarea-keyring` package may automate public-key distribution. It is not part of this bootstrap.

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
