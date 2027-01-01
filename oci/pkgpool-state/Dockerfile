FROM scratch

ARG AHRIMAN_UID
ARG AHRIMAN_GID

LABEL org.opencontainers.image.title="Nymarea pkgpool Repository State"
LABEL org.opencontainers.image.description="Authoritative Ahriman repository state; build caches are excluded"
ARG PKGPOOL_SOURCE_REPOSITORY
LABEL org.opencontainers.image.source="https://github.com/${PKGPOOL_SOURCE_REPOSITORY}"

# Keep large, independently bounded data sets in separate OCI layers.
# Repository package entries may be symlinks into archive/packages, so both
# trees must be captured and restored together with symlinks preserved.
COPY --chown=${AHRIMAN_UID}:${AHRIMAN_GID} ahriman.db /var/lib/ahriman/ahriman.db
COPY --chown=${AHRIMAN_UID}:${AHRIMAN_GID} archive/packages/ /var/lib/ahriman/archive/packages/
COPY --chown=${AHRIMAN_UID}:${AHRIMAN_GID} archive/repos/ /var/lib/ahriman/archive/repos/
COPY --chown=${AHRIMAN_UID}:${AHRIMAN_GID} repository/ /var/lib/ahriman/repository/
COPY --chown=${AHRIMAN_UID}:${AHRIMAN_GID} .config/ahriman/ /var/lib/ahriman/.config/ahriman/
COPY metadata/manifest.json /metadata/manifest.json
