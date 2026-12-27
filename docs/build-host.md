# Build host setup

## Host and isolation

Use a dedicated Linux x86_64 VM. Do not register a self-hosted runner on a personal workstation and never expose its Docker access or secrets to pull-request jobs.

Install Docker Engine and configure the GitHub Actions runner on this VM. In GitHub, open **Nymarea/pkgpool → Settings → Actions → Runners → New self-hosted runner**. Choose Linux / x64, follow GitHub's displayed installation commands on the VM, and add the custom runner label `pkgpool`. The runner must have labels `self-hosted`, `linux`, `x64`, and `pkgpool`.

Keep the runner service running under a dedicated unprivileged host account. That account needs access to Docker; this is effectively privileged access to the VM, which is why the VM must be isolated.

## Host directories

Use these paths on the VM:

```sh
sudo install -d -o 643 -g 643 -m 0755 /srv/pkgpool/state
RUNNER_USER=actions-runner
sudo install -d -o "$RUNNER_USER" -g "$(id -gn "$RUNNER_USER")" -m 0755 /srv/pkgpool/config
sudo install -o "$RUNNER_USER" -g "$(id -gn "$RUNNER_USER")" -m 0644 config/ahriman/pkgpool.ini.example /srv/pkgpool/config/ahriman.ini
sudo install -d -o 643 -g 643 -m 0700 /srv/pkgpool/gnupg
```

The official Ahriman image runs as UID/GID `643`. Keep its state and GnuPG directories writable by that identity. The config directory must be writable by the runner account so the one-time initialization marker can be created.

The example is installed as `/srv/pkgpool/config/ahriman.ini` by the commands above. Replace `actions-runner` with the actual Linux account that runs your GitHub Actions runner. The active file must remain outside Git. Its contents contain no token or private key; Ahriman reads those from the job environment.

## Generate the repository signing key

Ahriman 2.24.0's GPG integration does not support passphrase-protected keys. Generate a dedicated key in the persistent GnuPG home mounted for UID 643. Do not reuse a personal key.

For example, use the official Ahriman image to run GPG interactively:

```sh
docker run --rm -it \
  --user 643:643 \
  --entrypoint gpg \
  --env GNUPGHOME=/run/ahriman/gnupg \
  --mount type=bind,src=/srv/pkgpool/gnupg,dst=/run/ahriman/gnupg \
  ghcr.io/arcan1s/ahriman:2.24.0 \
  --full-generate-key
```

Choose a suitable signing key and leave the passphrase empty as required by Ahriman. Protect the VM, GnuPG directory, backups, and runner account accordingly.

List secret keys and copy the full fingerprint:

```sh
docker run --rm \
  --user 643:643 \
  --entrypoint gpg \
  --env GNUPGHOME=/run/ahriman/gnupg \
  --mount type=bind,src=/srv/pkgpool/gnupg,dst=/run/ahriman/gnupg \
  ghcr.io/arcan1s/ahriman:2.24.0 \
  --list-secret-keys --keyid-format long
```

Export only the public key for distribution to pacman clients:

```sh
docker run --rm \
  --user 643:643 \
  --entrypoint gpg \
  --env GNUPGHOME=/run/ahriman/gnupg \
  --mount type=bind,src=/srv/pkgpool/gnupg,dst=/run/ahriman/gnupg \
  ghcr.io/arcan1s/ahriman:2.24.0 \
  --armor --export <FULL_FINGERPRINT> > nymarea-repository-key.asc
```

Verify the exported public key and its fingerprint before distributing it. Never upload or commit the private key.

## GitHub Actions variables and secret

Open **Nymarea/pkgpool → Settings → Secrets and variables → Actions**.

Create these repository variables:

| Name | Value |
| --- | --- |
| `PKGPOOL_STATE_DIR` | `/srv/pkgpool/state` |
| `PKGPOOL_CONFIG_FILE` | `/srv/pkgpool/config/ahriman.ini` |
| `PKGPOOL_GNUPGHOME_DIR` | `/srv/pkgpool/gnupg` |
| `PKGPOOL_GPG_KEY` | Full fingerprint from GPG |
| `PKGPOOL_PACKAGER` | `Nymarea pkgpool <packages@localhost>` or your chosen public packager identity |

Create this repository **secret**:

| Name | Value |
| --- | --- |
| `PKGPOOL_GITHUB_TOKEN` | Fine-grained GitHub personal access token |

For the token, select **Only select repositories → Nymarea/pkgpool** and grant **Contents: Read and write**. The token is used only by trusted initialization/build jobs to create and update Releases. If the Nymarea organization requires approval for fine-grained tokens, complete that approval in GitHub.

No GitHub account password is needed or should be shared. Do not paste the token, GPG private key, runner registration token, or any password into chat or commit them to the repository.

## One-time initialization

After the VM, runner, directories, active config, GPG key, GitHub variables, and token secret are ready:

1. Open **Actions → Initialize Ahriman build repository**.
2. Select **Run workflow** on `main`.
3. Wait for the job to complete successfully.

This workflow runs `service-setup` once for `nymarea-stable` / `x86_64`, configures repository-database signing, and validates the resulting Ahriman configuration. A marker is written beside the active config to prevent accidental reinitialization. Do not delete that marker or rerun initialization against an existing state directory without first backing up and reviewing the state.

## Runtime mounts

The build script pins `ghcr.io/arcan1s/ahriman:2.24.0` and mounts:

| Container path | Host source | Access |
| --- | --- | --- |
| `/var/lib/ahriman` | `PKGPOOL_STATE_DIR` | Read/write |
| `/etc/ahriman.ini.d/10-pkgpool.ini` | `PKGPOOL_CONFIG_FILE` | Read-only |
| `/workspace/packages` | checkout's `packages/` | Read-only |
| `/run/ahriman/gnupg` | `PKGPOOL_GNUPGHOME_DIR` | Read/write |

Ahriman owns its internal state layout. Do not pre-create its database, cache, archive, or repository subdirectories.

## Build and publish

After initialization, a trusted merge to `main` that changes a package base triggers the Stable x86_64 workflow. The workflow re-registers changed local PKGBUILDs with Ahriman, refreshes the build environment's package databases, builds, signs the repository database, and uploads the repository assets to the `nymarea-stable-x86_64` GitHub Release.

The first package build is the integration test for Ahriman setup, Release naming, asset upload, and pacman database signature verification. Start with a harmless test package and verify installation from a clean Arch VM before adding production packages.

## Security notes

The build container requires `--privileged` for devtools' mount and cgroup operations. The official Ahriman documentation also describes a narrower alternative using `--cap-add=SYS_ADMIN` and a cgroup mount; switch only after testing it on the target VM.

The signing key is unencrypted because of Ahriman's current limitation. Protect it through host isolation, restrictive permissions, controlled backups, and limited runner administration. The GitHub token is a repository Actions secret and is injected only into trusted jobs.
