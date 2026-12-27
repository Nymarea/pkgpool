#!/usr/bin/env bash
# Verify extracted Ahriman State or Build Cache.
set -Eeuo pipefail

kind="${1:?Usage: verify.sh state|cache <root> [manifest]}"
root="${2:?Root directory is required}"
manifest="${3:-}"

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

case "$kind" in
    state)
        [[ -s "$root/ahriman.db" ]] || die "Ahriman database is missing"
        [[ ! -e "$root/ahriman.db-wal" && ! -e "$root/ahriman.db-shm" ]] ||
            die "SQLite sidecar files remain; refusing to snapshot an open database"
        [[ -d "$root/archive/packages" ]] || die "Package archive is missing"
        [[ -d "$root/repository/nymarea-stable/x86_64" ]] || die "Repository tree is missing"
        [[ -d "$root/.config/ahriman" ]] || die "Generated Ahriman configuration is missing"
        pending="$root/packages/nymarea-stable/x86_64"
        if [[ -d "$pending" ]] && find "$pending" -mindepth 1 -print -quit | grep -q .; then
            die "Ahriman has pending prebuilt packages; refusing to snapshot"
        fi
        dangling="$(find "$root/repository" -type l -xtype l -print -quit)"
        [[ -z "$dangling" ]] || die "Dangling repository symlink: $dangling"
        ;;
    cache)
        [[ -d "$root/chroot" && -d "$root/cache" && -d "$root/pacman" ]] ||
            die "Build Cache directory structure is incomplete"
        ;;
    *)
        die "Unknown state kind: $kind"
        ;;
esac

if [[ -n "$manifest" ]]; then
    [[ -s "$manifest" ]] || die "Manifest is missing"
    jq -e --arg kind "$kind" '
        .schema_version == 1 and
        .kind == $kind and
        .repository == "nymarea-stable" and
        .architectures == ["x86_64"]
    ' "$manifest" >/dev/null || die "Manifest is incompatible"
fi

printf 'Verified %s data at %s\n' "$kind" "$root"
