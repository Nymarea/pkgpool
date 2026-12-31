#!/usr/bin/env python3
"""Validate Ahriman Repository State and its filesystem/ownership contract."""
from __future__ import annotations

import os
from pathlib import Path
import re
import stat
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from pkgpool_config import ConfigError, ahriman_owner, load_config, repository_identity

REPOSITORY = ""
ARCHITECTURE = ""
OWNER_UID = OWNER_GID = 0
STATE_ROOTS = {"ahriman.db", "archive", "repository", ".config"}
CACHE_ROOTS = {"chroot", "cache", "pacman"}
ALLOWED_ROOTS = STATE_ROOTS | CACHE_ROOTS | {"packages"}
PACKAGE_ASSET = re.compile(r"^.+\.pkg\.tar\.zst(?:\.sig)?$")
PACKAGE_BASE = re.compile(r"^[A-Za-z0-9@._+-]{1,255}$")
REPOSITORY_METADATA: set[str] = set()
REPOSITORY_ALIASES: dict[str, str] = {}


def configure_identity(config_path: Path | None) -> None:
    global REPOSITORY, ARCHITECTURE, OWNER_UID, OWNER_GID
    global REPOSITORY_METADATA, REPOSITORY_ALIASES
    try:
        config = load_config(config_path)
        REPOSITORY, ARCHITECTURE = repository_identity(config)
        OWNER_UID, OWNER_GID = ahriman_owner(config)
    except ConfigError as error:
        fail(str(error))
    REPOSITORY_METADATA = {
        f"{REPOSITORY}.db", f"{REPOSITORY}.db.sig",
        f"{REPOSITORY}.db.tar.gz", f"{REPOSITORY}.db.tar.gz.sig",
        f"{REPOSITORY}.db.tar.gz.old",
        f"{REPOSITORY}.files", f"{REPOSITORY}.files.sig",
        f"{REPOSITORY}.files.tar.gz", f"{REPOSITORY}.files.tar.gz.sig",
        f"{REPOSITORY}.files.tar.gz.old",
    }
    REPOSITORY_ALIASES = {
        f"{REPOSITORY}.db": f"{REPOSITORY}.db.tar.gz",
        f"{REPOSITORY}.files": f"{REPOSITORY}.files.tar.gz",
        f"{REPOSITORY}.db.sig": f"{REPOSITORY}.db.tar.gz.sig",
    }

def fail(message: str) -> None:
    raise SystemExit(f"invalid Ahriman State: {message}")


def require_directory(root: Path, relative: str) -> Path:
    path = root / relative
    if path.is_symlink() or not path.is_dir():
        fail(f"required directory is missing or is a symlink: {relative}")
    return path


def require_regular_file(root: Path, relative: str) -> Path:
    path = root / relative
    if path.is_symlink() or not path.is_file() or path.stat().st_size <= 0:
        fail(f"required file is missing, empty, or not regular: {relative}")
    return path


def check_owner(path: Path, *, directory: bool, writable: bool = False) -> None:
    info = path.lstat()
    if (info.st_uid, info.st_gid) != (OWNER_UID, OWNER_GID):
        fail(f"wrong owner for {path}: {info.st_uid}:{info.st_gid}, expected {OWNER_UID}:{OWNER_GID}")
    if directory and not (info.st_mode & stat.S_IWUSR and info.st_mode & stat.S_IXUSR):
        fail(f"directory is not owner-writable/searchable: {path}")
    if not directory and not (info.st_mode & stat.S_IRUSR):
        fail(f"file is not owner-readable: {path}")
    if not directory and writable and not (info.st_mode & stat.S_IWUSR):
        fail(f"file is not owner-writable: {path}")


def walk_without_following(root: Path):
    for current, dirs, files in os.walk(root, topdown=True, followlinks=False):
        current_path = Path(current)
        for name in list(dirs):
            path = current_path / name
            yield path
            if path.is_symlink():
                dirs.remove(name)
        for name in files:
            yield current_path / name


def validate_entry_types(root: Path) -> None:
    for path in walk_without_following(root):
        mode = path.lstat().st_mode
        if not (stat.S_ISDIR(mode) or stat.S_ISREG(mode) or stat.S_ISLNK(mode)):
            fail(f"special filesystem entry is not allowed: {path.relative_to(root)}")


def validate_archive_packages(packages_dir: Path) -> None:
    for first_letter in packages_dir.iterdir():
        if first_letter.is_symlink() or not first_letter.is_dir() or len(first_letter.name) != 1:
            fail(f"invalid package archive prefix directory: {first_letter.name}")
        for package_base in first_letter.iterdir():
            if (package_base.is_symlink() or not package_base.is_dir()
                    or not PACKAGE_BASE.fullmatch(package_base.name)
                    or package_base.name[0] != first_letter.name):
                fail(f"invalid package-base archive directory: {package_base.relative_to(packages_dir)}")
            for package_file in package_base.iterdir():
                if package_file.is_symlink() or not package_file.is_file() or not PACKAGE_ASSET.fullmatch(package_file.name):
                    fail(f"unexpected package archive entry: {package_file.relative_to(packages_dir)}")


def validate_repository_inventory(repo_dir: Path) -> None:
    for entry in repo_dir.iterdir():
        if entry.is_dir() and not entry.is_symlink():
            fail(f"nested directory in repository inventory: {entry.name}")
        if entry.is_symlink() or entry.is_file():
            if entry.name in REPOSITORY_METADATA or PACKAGE_ASSET.fullmatch(entry.name):
                continue
            fail(f"unexpected repository asset: {entry.name}")
        else:
            fail(f"unsupported repository entry: {entry.name}")


def validate_transient_packages(root: Path) -> list[Path]:
    """Validate Ahriman's disposable packages/<repository>/<architecture> staging tree.

    Ahriman creates these directories as part of normal service setup. The
    architecture directory must be empty after package-add --now completes;
    only its contents are transient build artifacts and must never be
    transferred into Repository State.
    """
    packages = root / "packages"
    if not packages.exists() and not packages.is_symlink():
        return []
    if packages.is_symlink() or not packages.is_dir():
        fail("transient package staging root is not a real directory: packages")

    paths = [packages]
    repositories = list(packages.iterdir())
    if not repositories:
        return paths
    if len(repositories) != 1:
        fail("transient package staging tree contains unexpected repository entries")
    repository = repositories[0]
    if repository.is_symlink() or not repository.is_dir() or repository.name != REPOSITORY:
        fail(f"unexpected transient package staging repository: {repository.name}")
    paths.append(repository)

    architectures = list(repository.iterdir())
    if not architectures:
        fail("transient package staging repository has no architecture directory")
    if len(architectures) != 1:
        fail("transient package staging tree contains unexpected architecture entries")
    architecture = architectures[0]
    if architecture.is_symlink() or not architecture.is_dir() or architecture.name != ARCHITECTURE:
        fail(f"unexpected transient package staging architecture: {architecture.name}")
    paths.append(architecture)

    if any(architecture.iterdir()):
        fail("Ahriman transient package staging directory is not empty after package processing")
    return paths


def validate_links(root: Path, repo_dir: Path, packages_dir: Path, allow_cache: bool) -> None:
    for link in walk_without_following(root):
        if not link.is_symlink():
            continue
        relative = link.relative_to(root)
        parts = relative.parts
        target = os.readlink(link)
        if parts[0] == "repository":
            if link.parent != repo_dir or os.path.isabs(target):
                fail(f"repository symlink is not a direct repository entry: {relative}")
            resolved = (link.parent / target).resolve(strict=True)
            expected_metadata = REPOSITORY_ALIASES.get(link.name)
            if expected_metadata is not None:
                expected = (repo_dir / expected_metadata).resolve(strict=True)
                if resolved != expected:
                    fail(f"repository metadata alias has an unexpected target: {relative} -> {target}")
            else:
                if not PACKAGE_ASSET.fullmatch(link.name):
                    fail(f"unexpected repository symlink name: {relative}")
                try:
                    archive_parts = resolved.relative_to(packages_dir.resolve(strict=True)).parts
                except ValueError:
                    fail(f"package symlink escapes canonical archive/packages: {relative} -> {target}")
                if (len(archive_parts) != 3 or archive_parts[0] != archive_parts[1][0]
                        or archive_parts[2] != link.name or not PACKAGE_BASE.fullmatch(archive_parts[1])):
                    fail(f"package symlink does not target the canonical first-letter/package-base archive path: {relative} -> {target}")
            if not resolved.is_file():
                fail(f"repository symlink target is not a regular file: {relative}")
            continue
        if parts[0] in {"archive", ".config"}:
            fail(f"symlink is not permitted in authoritative State path: {relative}")
        if parts[0] in CACHE_ROOTS and allow_cache:
            cache_root = (root / parts[0]).resolve(strict=True)
            if os.path.isabs(target):
                if parts[0] != "chroot":
                    fail(f"absolute symlink is only permitted inside devtools chroot: {relative}")
                continue
            resolved = (link.parent / target).resolve(strict=False)
            try:
                resolved.relative_to(cache_root)
            except ValueError:
                fail(f"cache symlink escapes its own cache root: {relative} -> {target}")
            continue
        fail(f"symlink is outside an approved State/Cache location: {relative}")


def main() -> None:
    import argparse

    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--include-cache", action="store_true")
    parser.add_argument("--allow-cache", action="store_true")
    parser.add_argument("--permissions", action="store_true")
    parser.add_argument("--config", type=Path, default=None)
    parser.add_argument("state_dir", type=Path)
    args = parser.parse_args()
    configure_identity(args.config)
    include_cache = args.include_cache
    allow_cache = include_cache or args.allow_cache
    permissions = args.permissions
    state_path = args.state_dir
    root = state_path.resolve(strict=True)
    if not root.is_dir() or state_path.is_symlink():
        fail("State root must be a real directory")

    entries = {entry.name for entry in root.iterdir()}
    allowed = ALLOWED_ROOTS if allow_cache else STATE_ROOTS | {"packages"}
    unexpected = sorted(entries - allowed)
    if unexpected:
        fail(f"unexpected top-level entries: {', '.join(unexpected)}")
    transient_package_dirs = validate_transient_packages(root)

    database = require_regular_file(root, "ahriman.db")
    archive = require_directory(root, "archive")
    packages = require_directory(root, "archive/packages")
    repos = require_directory(root, "archive/repos")
    repository = require_directory(root, "repository")
    repo_name = require_directory(root, f"repository/{REPOSITORY}")
    repo_dir = require_directory(root, f"repository/{REPOSITORY}/{ARCHITECTURE}")
    config = require_directory(root, ".config")
    ahriman_config = require_directory(root, ".config/ahriman")
    require_directory(root, ".config/ahriman/pacman.conf.d")
    if {entry.name for entry in config.iterdir()} != {"ahriman"}:
        fail(".config must contain only the canonical ahriman/ directory")

    if {entry.name for entry in archive.iterdir()} != {"packages", "repos"}:
        fail("archive must contain only the canonical packages/ and repos/ directories")
    if {entry.name for entry in repository.iterdir()} != {REPOSITORY}:
        fail("repository must contain only the configured repository")
    if {entry.name for entry in repo_name.iterdir()} != {ARCHITECTURE}:
        fail("repository must contain only the configured architecture")
    validate_archive_packages(packages)
    validate_repository_inventory(repo_dir)

    for sidecar in ("ahriman.db-journal", "ahriman.db-wal", "ahriman.db-shm"):
        if (root / sidecar).exists() or (root / sidecar).is_symlink():
            fail(f"SQLite sidecar must be checkpointed before State transfer: {sidecar}")
    if (root / ".gnupg").exists() or (root / ".gnupg").is_symlink():
        fail("GnuPG home must never be stored in Repository State")

    present_cache = entries & CACHE_ROOTS
    if include_cache and present_cache != CACHE_ROOTS:
        missing = sorted(CACHE_ROOTS - present_cache)
        fail(f"candidate transfer is missing Cache roots: {', '.join(missing)}")
    if allow_cache:
        for cache_root in sorted(present_cache):
            require_directory(root, cache_root)

    validate_entry_types(root)
    validate_links(root, repo_dir, packages, allow_cache)

    if permissions:
        for path in (root, database, archive, packages, repos, repository, repo_name,
                     repo_dir, config, ahriman_config, ahriman_config / "pacman.conf.d"):
            check_owner(path, directory=path.is_dir(), writable=path == database)
        for path in transient_package_dirs:
            check_owner(path, directory=True)
        for relative_root in ("archive/packages", "archive/repos", "repository", ".config/ahriman"):
            for path in walk_without_following(root / relative_root):
                check_owner(path, directory=path.is_dir() and not path.is_symlink())

    print(f"Validated Repository State at {root} (cache={'included' if present_cache else 'excluded'}).")


if __name__ == "__main__":
    main()
