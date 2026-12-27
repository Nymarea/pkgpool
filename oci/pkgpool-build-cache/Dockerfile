FROM scratch
LABEL org.opencontainers.image.title="Nymarea pkgpool Build Cache"
LABEL org.opencontainers.image.description="Disposable Ahriman devtools, source and pacman caches"
LABEL org.opencontainers.image.source="https://github.com/Nymarea/pkgpool"
COPY chroot/ /var/lib/ahriman/chroot/ # preserve mixed ownership inside devtools rootfs
COPY --chown=643:643 cache/ /var/lib/ahriman/cache/
COPY --chown=643:643 pacman/ /var/lib/ahriman/pacman/
COPY metadata/manifest.json /metadata/manifest.json
