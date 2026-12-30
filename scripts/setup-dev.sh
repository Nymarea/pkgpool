#!/usr/bin/env bash
# Install local development tools and run the same focused validation suite as CI.
set -Eeuo pipefail

if (( EUID == 0 )); then
  printf 'error: run setup-dev.sh as your normal user; it uses sudo only for package installation and privileged tests\n' >&2
  exit 1
fi

command -v sudo >/dev/null 2>&1 || {
  printf 'error: sudo is required to install development dependencies\n' >&2
  exit 1
}
sudo -v

command -v pacman >/dev/null 2>&1 || {
  printf 'error: setup-dev.sh supports Arch Linux and pacman-based development hosts\n' >&2
  exit 1
}

sudo pacman -Syu --needed \
  base-devel git curl namcap shellcheck actionlint util-linux gnupg libarchive jq python docker sudo

printf '\nDevelopment dependencies are installed.\n'
printf 'For the real OCI Cache round-trip test, start Docker with: systemctl start docker\n'
printf 'The validation runner will skip only that Docker-dependent test if the daemon is unavailable.\n\n'

repo_root="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
exec bash "$repo_root/scripts/check.sh"
