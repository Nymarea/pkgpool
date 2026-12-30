#!/usr/bin/env python3
"""Bind the candidate's declared package updates and retirements to restored Ahriman State."""
import json
from pathlib import Path
import re
import sys

PACKAGE_BASE = re.compile(r"^[A-Za-z0-9@._+-]{1,255}$")
PACKAGE_SUFFIX = ".pkg.tar.zst"


def fail(message: str) -> None:
    raise SystemExit(f"candidate State does not match its metadata: {message}")


if len(sys.argv) != 3:
    fail("usage: validate-candidate-state.py STATE_DIR CANDIDATE_JSON")
state_arg = Path(sys.argv[1])
metadata_path = Path(sys.argv[2])
if state_arg.is_symlink() or not state_arg.is_dir():
    fail("State root must be a real directory")
if metadata_path.is_symlink() or not metadata_path.is_file() or metadata_path.stat().st_size > 65536:
    fail("candidate.json must be a regular file no larger than 64 KiB")
try:
    metadata = json.loads(metadata_path.read_text(encoding="utf-8"))
except (OSError, UnicodeError, json.JSONDecodeError) as error:
    fail(f"cannot read candidate metadata: {error}")
if not isinstance(metadata, dict) or metadata.get("kind") != "candidate" or metadata.get("schema_version") != 1:
    fail("unsupported candidate metadata schema")


def package_bases(field: str) -> list[str]:
    value = metadata.get(field)
    if not isinstance(value, str):
        fail(f"{field} must be a string")
    result = value.split()
    if len(result) != len(set(result)):
        fail(f"{field} contains duplicate package bases")
    if any(not PACKAGE_BASE.fullmatch(item) or item in {".", "..", "all"} for item in result):
        fail(f"{field} contains an invalid or reserved package base")
    return result


updated = package_bases("resolved_package_bases")
removed = package_bases("removed_package_bases")
if set(updated) & set(removed):
    fail("a package base is both updated and retired")

root = state_arg.resolve(strict=True)
packages_root = (root / "archive/packages").resolve(strict=True)
repository_dir = root / "repository/nymarea-stable/x86_64"
if not repository_dir.is_dir() or repository_dir.is_symlink():
    fail("stable x86_64 repository directory is missing")

package_links = []
for entry in repository_dir.iterdir():
    if not entry.is_symlink():
        continue
    target = entry.resolve(strict=True)
    try:
        relative = target.relative_to(packages_root)
    except ValueError:
        continue
    if len(relative.parts) == 3 and relative.parts[0] == relative.parts[1][0]:
        package_links.append((entry, relative.parts[1], target))

for package_base in updated:
    archive_dir = packages_root / package_base[0] / package_base
    if not archive_dir.is_dir() or archive_dir.is_symlink():
        fail(f"updated package archive directory is missing: {package_base}")
    archive_files = [
        path for path in archive_dir.iterdir()
        if path.is_file() and not path.is_symlink() and path.name.endswith(PACKAGE_SUFFIX)
    ]
    if not archive_files:
        fail(f"updated package has no canonical package archive: {package_base}")
    if not any(base == package_base and target.name.endswith(PACKAGE_SUFFIX)
               for _, base, target in package_links):
        fail(f"updated package has no repository symlink to its canonical archive: {package_base}")

for package_base in removed:
    if any(base == package_base for _, base, _ in package_links):
        fail(f"retired package is still linked into the repository: {package_base}")

print(f"Validated candidate package inventory: {len(updated)} updated, {len(removed)} retired.")
