FROM scratch

ARG OCI_SOURCE=https://github.com/Nymarea/pkgpool
ARG OCI_REVISION=unknown

LABEL org.opencontainers.image.source="${OCI_SOURCE}" \
      org.opencontainers.image.revision="${OCI_REVISION}" \
      org.opencontainers.image.title="pkgpool Build Cache" \
      org.opencontainers.image.description="Disposable Ahriman/devtools build cache; contains no repository database or credentials"

COPY --chown=643:643 root/chroot/ /var/lib/ahriman/chroot/
COPY --chown=643:643 root/cache/ /var/lib/ahriman/cache/
COPY --chown=643:643 root/pacman/ /var/lib/ahriman/pacman/
COPY metadata/ /metadata/
