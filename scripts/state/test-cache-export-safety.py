#!/usr/bin/env python3
"""Regression tests for the untrusted Docker-export Cache tar validator."""
from io import BytesIO
from pathlib import Path
import subprocess
import sys
import tarfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from pkgpool_config import load_config, repository_identity

REPOSITORY, ARCHITECTURE = repository_identity(load_config())
import tempfile

ROOT = Path(__file__).resolve().parents[2]
VALIDATOR = ROOT / "scripts/state/validate-cache-export.py"
CHROOT = "var/lib/ahriman/chroot"
CACHE = "var/lib/ahriman/cache"
PACMAN = "var/lib/ahriman/pacman"


def add_dir(archive: tarfile.TarFile, name: str) -> None:
    member = tarfile.TarInfo(name)
    member.type = tarfile.DIRTYPE
    member.mode = 0o755
    archive.addfile(member)


def add_file(archive: tarfile.TarFile, name: str, data: bytes = b"data") -> None:
    member = tarfile.TarInfo(name)
    member.size = len(data)
    member.mode = 0o644
    archive.addfile(member, BytesIO(data))


def add_symlink(archive: tarfile.TarFile, name: str, target: str) -> None:
    member = tarfile.TarInfo(name)
    member.type = tarfile.SYMTYPE
    member.linkname = target
    archive.addfile(member)


def make_archive(path: Path, extra=None) -> None:
    with tarfile.open(path, "w") as archive:
        for name in (
            CHROOT, f"{CHROOT}/{REPOSITORY}", f"{CHROOT}/{REPOSITORY}/root",
            f"{CHROOT}/{REPOSITORY}/root/etc", f"{CHROOT}/{REPOSITORY}/root/usr",
            f"{CHROOT}/{REPOSITORY}/root/usr/lib", CACHE, PACMAN,
            f"{PACMAN}/{REPOSITORY}", f"{PACMAN}/{REPOSITORY}/{ARCHITECTURE}",
        ):
            add_dir(archive, name)
        add_file(archive, f"{CHROOT}/{REPOSITORY}/root/etc/os-release")
        add_file(archive, f"{CACHE}/source.tar")
        add_file(archive, f"{PACMAN}/{REPOSITORY}/{ARCHITECTURE}/sync.db")
        add_symlink(archive, f"{CHROOT}/{REPOSITORY}/root/usr/bin", "/usr/bin")
        if extra is not None:
            extra(archive)


def validate(archive_path: Path, list_path: Path) -> subprocess.CompletedProcess:
    return subprocess.run(
        [sys.executable, str(VALIDATOR), str(list_path)],
        input=archive_path.read_bytes(), capture_output=True, check=False,
    )


def expect_rejected(tmp: Path, name: str, extra) -> None:
    archive_path = tmp / f"{name}.tar"
    list_path = tmp / f"{name}.members"
    make_archive(archive_path, extra)
    result = validate(archive_path, list_path)
    if result.returncode == 0:
        raise SystemExit(f"validator accepted unsafe Cache export: {name}")
    if list_path.exists():
        raise SystemExit(f"validator emitted an extraction list for unsafe export: {name}")


with tempfile.TemporaryDirectory(prefix="pkgpool-cache-export-test.") as directory:
    tmp = Path(directory)
    valid_archive = tmp / "valid.tar"
    valid_list = tmp / "valid.members"

    def valid_extra(archive):
        add_symlink(archive, f"{CHROOT}/{REPOSITORY}/root/etc/os-release-link", "../usr/lib/os-release")
        add_file(archive, "var/lib/ahriman/chroot-malicious/escape")

    make_archive(valid_archive, valid_extra)
    valid_result = validate(valid_archive, valid_list)
    if valid_result.returncode != 0:
        raise SystemExit("validator rejected valid Cache export: " + valid_result.stderr.decode("utf-8", "replace"))
    members = valid_list.read_bytes().split(b"\0")
    if not any(item.endswith(b"/cache/source.tar") for item in members):
        raise SystemExit("validated member list omitted the PKGBUILD/VCS cache")
    if any(b"chroot-malicious" in item for item in members):
        raise SystemExit("validated member list included a lookalike path")

    expect_rejected(tmp, "traversal", lambda archive: add_file(archive, f"{CHROOT}/../../../../tmp/host-file"))
    expect_rejected(tmp, "escaping-symlink", lambda archive: add_symlink(
        archive, f"{CHROOT}/{REPOSITORY}/root/etc/escape", "../../../../../../outside"
    ))

    def symlink_parent(archive):
        add_symlink(archive, f"{CHROOT}/{REPOSITORY}/root/etc/redirect", "../usr")
        add_file(archive, f"{CHROOT}/{REPOSITORY}/root/etc/redirect/passwd")

    expect_rejected(tmp, "symlink-parent", symlink_parent)

    def hard_link(archive):
        member = tarfile.TarInfo(f"{CACHE}/hard-link")
        member.type = tarfile.LNKTYPE
        member.linkname = f"{CACHE}/source.tar"
        archive.addfile(member)

    expect_rejected(tmp, "hard-link", hard_link)

    def fifo(archive):
        member = tarfile.TarInfo(f"{PACMAN}/device")
        member.type = tarfile.FIFOTYPE
        archive.addfile(member)

    expect_rejected(tmp, "special-file", fifo)
    expect_rejected(tmp, "duplicate", lambda archive: add_file(archive, f"{CACHE}/source.tar", b"duplicate"))
    expect_rejected(tmp, "absolute-host-link", lambda archive: add_symlink(archive, f"{CACHE}/host-link", "/etc/passwd"))

print("Build Cache export safety tests passed: allowed roots, chroot links, traversal, symlink parents, hard links, special files, and duplicates verified.")
