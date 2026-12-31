#!/usr/bin/env python3
"""Validate and extract an untrusted Ahriman candidate artifact without path escapes."""
from pathlib import Path, PurePosixPath
import argparse
import sys
import tarfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from pkgpool_config import ConfigError, load_config, repository_identity

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--config", type=Path, default=None)
parser.add_argument("archive", type=Path)
parser.add_argument("destination", type=Path)
args = parser.parse_args()
try:
    repository, architecture = repository_identity(load_config(args.config))
except ConfigError as error:
    raise SystemExit(f"invalid pkgpool configuration: {error}") from error

archive = args.archive
destination = args.destination
metadata_aliases = {
    f"{repository}.db": f"{repository}.db.tar.gz",
    f"{repository}.files": f"{repository}.files.tar.gz",
    f"{repository}.db.sig": f"{repository}.db.tar.gz.sig",
}
allowed_roots = {
    "ahriman.db", "archive", "repository", ".config",
    "chroot", "cache", "pacman",
}
required_directories = {
    "archive", "archive/packages", "archive/repos",
    "repository", f"repository/{repository}",
    f"repository/{repository}/{architecture}",
    ".config", ".config/ahriman", ".config/ahriman/pacman.conf.d",
    "chroot", "cache", "pacman",
}
required_files = {"ahriman.db"}
members = []
by_name = {}
symlinks = set()
total_bytes = 0
max_bytes = 8 * 1024 * 1024 * 1024
max_members = 200_000


def fail(message: str) -> None:
    raise SystemExit(message)


def normalized_parts(raw: str) -> tuple[str, ...]:
    path = PurePosixPath(raw)
    if path.is_absolute() or any(part == ".." for part in path.parts):
        fail(f"unsafe archive member path: {raw!r}")
    return tuple(part for part in path.parts if part not in ("", "."))


def resolve_relative(parent: tuple[str, ...], target: str) -> tuple[str, ...]:
    path = PurePosixPath(target)
    if path.is_absolute():
        fail(f"absolute symlink is not allowed here: {target!r}")
    resolved = list(parent)
    for component in path.parts:
        if component in ("", "."):
            continue
        if component == "..":
            if not resolved:
                fail(f"symlink escapes artifact root: {target!r}")
            resolved.pop()
        else:
            resolved.append(component)
    return tuple(resolved)


if archive.is_symlink() or not archive.is_file() or archive.stat().st_size > max_bytes:
    fail("candidate archive must be a regular file no larger than 8 GiB")
if destination.is_symlink() or not destination.is_dir() or any(destination.iterdir()):
    fail("candidate extraction destination must be an empty, real directory")

with tarfile.open(archive, "r:*") as bundle:
    all_members = bundle.getmembers()
    if len(all_members) > max_members:
        fail(f"candidate artifact has too many members: {len(all_members)}")

    for member in all_members:
        raw = member.name
        if len(raw.encode("utf-8", "surrogateescape")) > 4096:
            fail(f"archive member path is too long: {raw!r}")
        parts = normalized_parts(raw)
        normalized = "/".join(parts) if parts else "."
        if normalized in by_name:
            fail(f"duplicate archive member: {normalized!r}")
        if parts and parts[0] not in allowed_roots:
            fail(f"unexpected top-level candidate artifact path: {normalized!r}")
        if not parts and not member.isdir():
            fail("candidate artifact root entry must be a directory")
        if member.islnk():
            fail(f"hard links are not allowed in candidate artifacts: {raw!r}")
        if not (member.isdir() or member.isfile() or member.issym()):
            fail(f"special archive member is not allowed: {raw!r}")
        if member.isfile():
            total_bytes += member.size
            if member.size < 0 or total_bytes > max_bytes:
                fail("candidate artifact expands beyond the 8 GiB safety limit")

        if member.issym():
            if not parts:
                fail("candidate artifact root cannot be a symlink")
            target = member.linkname
            if len(target.encode("utf-8", "surrogateescape")) > 4096:
                fail(f"symlink target is too long: {raw!r}")
            if parts[0] == "repository":
                if parts[:3] != ("repository", repository, architecture) or len(parts) != 4:
                    fail(f"repository symlink is not a direct repository entry: {raw!r}")
                if PurePosixPath(target).is_absolute():
                    fail(f"absolute repository symlink is not allowed: {raw!r}")
                resolved = resolve_relative(parts[:-1], target)
                expected_metadata = metadata_aliases.get(parts[-1])
                if expected_metadata is not None:
                    expected = ("repository", repository, architecture, expected_metadata)
                    if resolved != expected:
                        fail(f"repository metadata alias has an unexpected target: {raw!r} -> {target!r}")
                else:
                    if not (parts[-1].endswith(".pkg.tar.zst") or parts[-1].endswith(".pkg.tar.zst.sig")):
                        fail(f"unexpected repository symlink name: {raw!r}")
                    if (len(resolved) != 5 or resolved[:2] != ("archive", "packages")
                            or resolved[2] != resolved[3][0] or resolved[4] != parts[-1]):
                        fail(f"package symlink must target its canonical first-letter/package-base archive path: {raw!r} -> {target!r}")
            elif parts[0] == "chroot":
                if not PurePosixPath(target).is_absolute():
                    resolved = resolve_relative(parts[:-1], target)
                    if resolved[:1] != ("chroot",):
                        fail(f"chroot symlink escapes its root: {raw!r} -> {target!r}")
            elif parts[0] in {"cache", "pacman"}:
                resolved = resolve_relative(parts[:-1], target)
                if resolved[:1] != (parts[0],):
                    fail(f"Cache symlink escapes its own root: {raw!r} -> {target!r}")
            else:
                fail(f"symlink is not permitted in authoritative State path: {raw!r}")
            symlinks.add(normalized)

        by_name[normalized] = member
        members.append((member, normalized))

    for required in required_directories:
        member = by_name.get(required)
        if member is None or not member.isdir():
            fail(f"candidate artifact is missing required directory: {required}")
    for required in required_files:
        member = by_name.get(required)
        if member is None or not member.isfile() or member.size <= 0:
            fail(f"candidate artifact is missing a non-empty regular file: {required}")
    for sidecar in ("ahriman.db-journal", "ahriman.db-wal", "ahriman.db-shm", ".gnupg"):
        if sidecar in by_name:
            fail(f"candidate artifact contains forbidden State entry: {sidecar}")


    for member, normalized in members:
        parents = PurePosixPath(normalized).parents
        if any(str(parent) in symlinks for parent in parents if str(parent) != "."):
            fail(f"archive member traverses a symlink: {member.name!r}")

    bundle.extractall(destination, members=[item[0] for item in members], filter="fully_trusted")
