# GitHub Actions operations

## Runners

All workflows use GitHub-hosted ephemeral runners. The build and publish jobs use ubuntu-24.04. No VM, self-hosted runner, persistent host directory, or Actions Cache is required.

The Ahriman container is pinned to the reviewed 2.24.0 image digest. The container runs with the permissions required by devtools; privileged execution is confined to the disposable build runner.

## Workflows

- validate.yml: unprivileged source validation on pull requests and pushes.
- build-stable.yml: restore State/Cache, build selected package bases, publish candidate OCI images, then run a separate signing and Release job.
- initialize-state.yml: one-time manual initialization of the empty Ahriman State image.

## Build selection

For package-source pushes, package bases are detected by comparing the current source commit with source_commit recorded in the last promoted State manifest. A change to a package base selects that base; changes to several bases select each one. Package deletion is rejected until the retirement workflow exists. Changes to workflows, scripts, OCI definitions, or Ahriman configuration do not automatically publish packages. After reviewing such infrastructure changes, use workflow_dispatch with package_bases set to all.

The manual input also accepts a space-separated list of package-base directory names.

## GHCR

The workflows use GITHUB_TOKEN with packages:read and packages:write for the two GHCR images. Contents:write is granted only to the Publish job. Keep both GHCR packages private unless public access is deliberately selected. Ensure the repository has Actions access to both packages.

Candidate tags are unique per workflow run and attempt. State and Cache main tags are only promoted after successful Release verification.

## Required repository settings

Actions variable:
- PKGPOOL_GPG_KEY: full fingerprint of the dedicated repository-signing key.

Actions secret:
- PKGPOOL_GPG_PRIVATE_KEY: unencrypted ASCII-armored private key for Ahriman 2.24.0.

No personal access token is required. The publish job uses its scoped GITHUB_TOKEN for GitHub Releases.

## First initialization

After reviewing permissions and configuring the signing key, run Actions -> Initialize Ahriman State. This workflow creates the empty nymarea-stable/x86_64 repository and the initial State image. It does not publish a package Release and does not require the private signing key.

Do not run initialization more than once against an existing State. The script refuses to overwrite a non-empty State.
