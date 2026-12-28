#!/usr/bin/env python3
"""Validate and extract an untrusted candidate State tarball without path escapes."""
from pathlib import Path, PurePosixPath
import sys
import tarfile

archive = Path(sys.argv[1])
destination = Path(sys.argv[2])
members = []
names = set()
symlinks = set()
total_bytes = 0
max_bytes = 8 * 1024 * 1024 * 1024
max_members = 200_000

with tarfile.open(archive, "r:*") as bundle:
    all_members = bundle.getmembers()
    if len(all_members) > max_members:
        raise SystemExit(f"candidate artifact has too many members: {len(all_members)}")
    for member in all_members:
        raw = member.name
        path = PurePosixPath(raw)
        parts = tuple(part for part in path.parts if part not in ("", "."))
        if path.is_absolute() or any(part == ".." for part in path.parts):
            raise SystemExit(f"unsafe archive member path: {raw!r}")
        normalized = "/".join(parts)
        if normalized in names:
            raise SystemExit(f"duplicate archive member: {normalized!r}")
        names.add(normalized)
        if member.isfile():
            total_bytes += member.size
            if total_bytes > max_bytes:
                raise SystemExit("candidate artifact expands beyond the 8 GiB safety limit")
        if len(raw) > 4096:
            raise SystemExit(f"archive member path is too long: {raw!r}")
        if member.islnk():
            raise SystemExit(f"hard links are not allowed in candidate artifacts: {raw!r}")
        if not (member.isdir() or member.isfile() or member.issym()):
            raise SystemExit(f"special archive member is not allowed: {raw!r}")
        if member.issym():
            target = PurePosixPath(member.linkname)
            if target.is_absolute():
                # Absolute links are normal inside a filesystem image/chroot:
                # they are interpreted relative to that chroot's root at use
                # time. Never allow them in the host-visible repository tree.
                if not normalized.startswith("chroot/"):
                    raise SystemExit(f"absolute symlink outside chroot is not allowed: {raw!r}")
            else:
                resolved = list(parts[:-1])
                for component in target.parts:
                    if component in ("", "."):
                        continue
                    if component == "..":
                        if not resolved:
                            raise SystemExit(f"symlink escapes artifact root: {raw!r}")
                        resolved.pop()
                    else:
                        resolved.append(component)
            symlinks.add(normalized)
        members.append((member, normalized))

    # Never permit an archive member to be extracted through a symlink path.
    for member, normalized in members:
        parents = PurePosixPath(normalized).parents
        if any(str(parent) in symlinks for parent in parents if str(parent) != "."):
            raise SystemExit(f"archive member traverses a symlink: {member.name!r}")

    # All member paths and link targets have been checked. The fully-trusted
    # filter preserves numeric ownership/modes required by Ahriman UID 643.
    bundle.extractall(destination, members=[item[0] for item in members], filter="fully_trusted")
