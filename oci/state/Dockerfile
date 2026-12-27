FROM scratch

ARG OCI_SOURCE=https://github.com/Nymarea/pkgpool
ARG OCI_REVISION=unknown

LABEL org.opencontainers.image.source="${OCI_SOURCE}" \
      org.opencontainers.image.revision="${OCI_REVISION}" \
      org.opencontainers.image.title="pkgpool Repository State" \
      org.opencontainers.image.description="Authoritative Ahriman repository state; contains no build chroot or credentials"

COPY --chown=643:643 root/ahriman.db /var/lib/ahriman/ahriman.db
COPY --chown=643:643 root/archive/packages/ /var/lib/ahriman/archive/packages/
COPY --chown=643:643 root/repository/ /var/lib/ahriman/repository/
COPY --chown=643:643 root/.config/ /var/lib/ahriman/.config/
COPY metadata/ /metadata/
