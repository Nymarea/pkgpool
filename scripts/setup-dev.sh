#!/usr/bin/env bash
# Install local development tools and run the same focused validation suite as CI.
set -Eeuo pipefail

if (( EUID != 0 )); then
  command -v sudo >/dev/null 2>&1 || {
    printf 'error: run as root or install sudo\n' >&2
    exit 1
  }
  exec sudo -- bash "$0" "$@"
fi

command -v pacman >/dev/null 2>&1 || {
  printf 'error: setup-dev.sh supports Arch Linux and pacman-based development hosts\n' >&2
  exit 1
}

pacman -Syu --needed --noconfirm \
  base-devel git namcap shellcheck actionlint util-linux gnupg libarchive jq python docker sudo

printf '\nDevelopment dependencies are installed.\n'
printf 'For OCI round-trip checks, start Docker with: systemctl start docker\n'
printf 'The validation runner will skip only Docker-dependent OCI tests if the daemon is unavailable.\n\n'

repo_root="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
exec bash "$repo_root/scripts/check.sh"
