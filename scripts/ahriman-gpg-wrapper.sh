#!/usr/bin/env sh
# Ahriman's subprocess helper intentionally passes only PATH to child processes.
# Pin GnuPG to the isolated home mounted outside Repository State.
exec /usr/bin/gpg --homedir /run/ahriman-gnupg "$@"
