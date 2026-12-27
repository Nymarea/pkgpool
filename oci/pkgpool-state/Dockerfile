FROM scratch

LABEL org.opencontainers.image.title="Nymarea pkgpool Ahriman state"
LABEL org.opencontainers.image.description="Data-only persistent Ahriman state for Nymarea pkgpool"
LABEL org.opencontainers.image.source="https://github.com/Nymarea/pkgpool"

# The complete Ahriman root is one shared state unit. Preserve numeric
# ownership expected by the official Ahriman image (UID/GID 643).
COPY --chown=643:643 var/lib/ahriman/ /var/lib/ahriman/
COPY metadata/ /metadata/
