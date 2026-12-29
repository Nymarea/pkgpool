#!/usr/bin/env python3
"""Validate a Docker-exported Ahriman Cache tar stream and emit safe members."""
from pathlib import PurePosixPath
import sys
import tarfile

LIST_PATH = sys.argv[1]
PREFIXES = ("var/lib/ahriman/chroot", "var/lib/ahriman/cache", "var/lib/ahriman/pacman")
CHROOT_PREFIX = PREFIXES[0]
MAX_ARCHIVE_MEMBERS = 1_000_000
MAX_SELECTED_MEMBERS = 200_000
MAX_SELECTED_BYTES = 8 * 1024 * 1024 * 1024
MAX_PATH_BYTES = 4096
selected = []
selected_names = set()
symlinks = set()
roots = set()
selected_bytes = 0
archive_members = 0


def fail(message: str) -> None:
    raise SystemExit(f"unsafe Build Cache export: {message}")


def matching_prefix(normalized: str) -> str | None:
    for prefix in PREFIXES:
        if normalized == prefix or normalized.startswith(prefix + "/"):
            return prefix
    return None


try:
    with tarfile.open(fileobj=sys.stdin.buffer, mode="r|*") as archive:
        for member in archive:
            archive_members += 1
            if archive_members > MAX_ARCHIVE_MEMBERS:
                fail(f"archive has more than {MAX_ARCHIVE_MEMBERS} members")
            raw_name = member.name
            if len(raw_name.encode("utf-8", "surrogateescape")) > MAX_PATH_BYTES:
                fail(f"member path is too long: {raw_name!r}")
            path = PurePosixPath(raw_name)
            if path.is_absolute():
                fail(f"absolute archive member path: {raw_name!r}")
            if ".." in path.parts:
                fail(f"path traversal component in member: {raw_name!r}")
            parts = tuple(part for part in path.parts if part not in ("", "."))
            if not parts:
                continue
            normalized = "/".join(parts)
            prefix = matching_prefix(normalized)
            if prefix is None:
                continue
            if normalized in selected_names:
                fail(f"duplicate member path: {normalized!r}")
            selected_names.add(normalized)
            if member.islnk():
                fail(f"hard links are not allowed: {raw_name!r}")
            if not (member.isdir() or member.isfile() or member.issym()):
                fail(f"special file type is not allowed: {raw_name!r}")
            if member.isfile():
                if member.size < 0:
                    fail(f"negative file size: {raw_name!r}")
                selected_bytes += member.size
                if selected_bytes > MAX_SELECTED_BYTES:
                    fail("selected Cache data exceeds the 8 GiB safety limit")
            if normalized == prefix:
                if not member.isdir():
                    fail(f"Cache root is not a directory: {normalized!r}")
                roots.add(prefix)
            if member.issym():
                raw_target = member.linkname
                if len(raw_target.encode("utf-8", "surrogateescape")) > MAX_PATH_BYTES:
                    fail(f"symlink target is too long: {raw_name!r}")
                target = PurePosixPath(raw_target)
                if target.is_absolute():
                    # Absolute links in the devtools rootfs are interpreted after chroot.
                    if prefix != CHROOT_PREFIX:
                        fail(f"absolute symlink outside chroot: {raw_name!r}")
                else:
                    resolved = list(parts[:-1])
                    prefix_parts = prefix.split("/")
                    for component in target.parts:
                        if component in ("", "."):
                            continue
                        if component == "..":
                            if len(resolved) <= len(prefix_parts):
                                fail(f"symlink escapes its Cache root: {raw_name!r}")
                            resolved.pop()
                        else:
                            resolved.append(component)
                symlinks.add(normalized)
            if len(selected) >= MAX_SELECTED_MEMBERS:
                fail(f"Cache has more than {MAX_SELECTED_MEMBERS} selected members")
            selected.append(raw_name)

    if roots != set(PREFIXES):
        missing = sorted(set(PREFIXES) - roots)
        fail(f"one or more required Cache roots are missing: {', '.join(missing)}")
    for raw_name in selected:
        normalized = "/".join(
            part for part in PurePosixPath(raw_name).parts if part not in ("", ".")
        )
        for parent in PurePosixPath(normalized).parents:
            if str(parent) in symlinks:
                fail(f"member traverses a symlink: {raw_name!r}")
    with open(LIST_PATH, "wb") as member_list:
        for raw_name in selected:
            member_list.write(raw_name.encode("utf-8", "surrogateescape") + b"\0")
except (tarfile.TarError, OSError, UnicodeError) as error:
    fail(str(error))

print(f"Validated Build Cache export: {len(selected)} members, {selected_bytes} bytes across the three allowed roots.")
