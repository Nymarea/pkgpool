# Security model

## Trust boundaries

PKGBUILDs are executable Bash and must be treated as untrusted until reviewed and merged. Pull-request validation runs without secrets, GHCR write access, persistent State, or privileged Docker.

The build job runs only from main and uses an ephemeral GitHub-hosted runner. It executes PKGBUILDs but does not receive the repository signing key or GitHub Release contents permission. GHCR credentials are not passed into the Ahriman container.

The publish job runs on a separate fresh runner. It receives the GPG private key and contents:write permission, but it does not execute PKGBUILDs or build package sources. It only restores the already-created candidate State, signs repository metadata, uploads assets, verifies the Release, and promotes snapshots.

## Credentials

- PKGPOOL_GPG_KEY is a repository Actions variable containing the full fingerprint.
- PKGPOOL_GPG_PRIVATE_KEY is a repository Actions secret containing the unencrypted ASCII-armored private key.
- GITHUB_TOKEN is scoped per job and used for GHCR and Release operations.
- No personal access token is required.

Ahriman 2.24.0's signing integration does not support passphrase-protected private keys. The key therefore must be unencrypted. Its exposure is minimized by keeping it only in the publish job's temporary GnuPG home. Never store it in Git, State, Cache, OCI build context, or workflow artifacts.

## Container isolation

Ahriman/devtools requires privileged container operations for chroot mounts. Run only on GitHub-hosted ephemeral runners. Never run this build container on a personal workstation or self-hosted machine that contains unrelated credentials.

## Recovery

State and Cache are separate. A missing or corrupt Cache can be discarded. State must be restored from an immutable snapshot. The current main tag must always reference the last successfully published State.
