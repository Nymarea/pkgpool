FROM scratch

LABEL org.opencontainers.image.title="Nymarea pkgpool Repository State"
LABEL org.opencontainers.image.description="Authoritative Ahriman repository state; build caches are excluded"
LABEL org.opencontainers.image.source="https://github.com/Nymarea/pkgpool"

# Keep large, independently bounded data sets in separate OCI layers.
# Repository package entries may be symlinks into archive/packages, so both
# trees must be captured and restored together with symlinks preserved.
COPY --chown=643:643 ahriman.db /var/lib/ahriman/ahriman.db
COPY --chown=643:643 archive/packages/ /var/lib/ahriman/archive/packages/
COPY --chown=643:643 archive/repos/ /var/lib/ahriman/archive/repos/
COPY --chown=643:643 repository/ /var/lib/ahriman/repository/
COPY --chown=643:643 .config/ahriman/ /var/lib/ahriman/.config/ahriman/
COPY metadata/manifest.json /metadata/manifest.json
