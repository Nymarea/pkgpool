# Build host setup

## Isolation

Use a dedicated Linux VM or build host. The initial Ahriman Docker command uses `--privileged` because devtools requires mount and cgroup operations. Do not attach this runner to a personal workstation or expose it to pull-request jobs.

The runner must have labels `self-hosted`, `linux`, `x64`, and `pkgpool`.

## Host directories

```sh
sudo install -d -o 643 -g 643 -m 0755 /srv/pkgpool/state
sudo install -d -o root -g root -m 0755 /srv/pkgpool/config
sudo install -d -o 643 -g 643 -m 0700 /srv/pkgpool/gnupg
```

The official Ahriman image uses UID/GID `643`. Keep state and GnuPG directories writable by that identity.

Copy `config/ahriman/pkgpool.ini.example` to `/srv/pkgpool/config/ahriman.ini`. Do not commit the active host configuration.

## Signing key

Create or import a dedicated repository-signing key into the persistent GnuPG home for UID 643. Set its fingerprint in the repository Actions variable `PKGPOOL_GPG_KEY`.

Ahriman 2.24.0 documents that its GPG signing integration does not support passphrase-protected keys. Protect this unencrypted key by isolating the VM, restricting host access, protecting backups, and limiting runner administrators. Never put the private key in Git or a workflow artifact.

Distribute only the public key to pacman clients through a separately trusted channel.

## GitHub token

Create a token able to create and update releases in `Nymarea/pkgpool`. A fine-grained token should be restricted to this repository with **Contents: read and write** permission. A classic token for a public repository needs `public_repo` scope as described by Ahriman.

Store it as the Actions repository secret `PKGPOOL_GITHUB_TOKEN`.

## Actions variables

Set these repository Actions variables to paths on the self-hosted runner:

| Variable | Example |
| --- | --- |
| `PKGPOOL_STATE_DIR` | `/srv/pkgpool/state` |
| `PKGPOOL_CONFIG_FILE` | `/srv/pkgpool/config/ahriman.ini` |
| `PKGPOOL_GNUPGHOME_DIR` | `/srv/pkgpool/gnupg` |
| `PKGPOOL_GPG_KEY` | Full signing-key fingerprint |

The token must be a secret, not a variable.

## Runtime mounts

The build script pins `ghcr.io/arcan1s/ahriman:2.24.0` and mounts:

| Container path | Host source | Access |
| --- | --- | --- |
| `/var/lib/ahriman` | `PKGPOOL_STATE_DIR` | Read/write |
| `/etc/ahriman.ini.d/10-pkgpool.ini` | `PKGPOOL_CONFIG_FILE` | Read-only |
| `/workspace/packages` | checkout's `packages/` | Read-only |
| `/run/ahriman/gnupg` | `PKGPOOL_GNUPGHOME_DIR` | Read/write |

Ahriman owns its internal state layout. Do not pre-create its database, cache, archive, or repository subdirectories.

## First-run checklist

Before merging the first package source, verify Docker access, runner labels, volume permissions, active config readability, GPG key availability for UID 643, token write access, image pull access, and sufficient disk space.

The first package build is the integration test for Ahriman setup, Release naming, asset upload, and pacman database signature verification. Do not publish a real package until it succeeds.
