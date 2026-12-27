# Build Cache OCI image

The Cache image is assembled by `scripts/state/publish-cache.sh` with a streamed, numeric-owner tar archive piped into `docker import`.

This intentionally does not use Dockerfile `COPY`: a devtools chroot is a complete root filesystem with mixed numeric ownership, and Dockerfile COPY defaults to root ownership unless one fixed `--chown` is applied. The import path preserves the chroot's original UID/GID values and avoids writing a second full chroot archive to runner disk.

The imported image contains only:

- `/var/lib/ahriman/chroot/`
- `/var/lib/ahriman/cache/`
- `/var/lib/ahriman/pacman/`
- `/metadata/manifest.json`

It has no entrypoint, runtime, credentials, or authoritative Repository State.
