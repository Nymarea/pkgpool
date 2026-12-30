#!/usr/bin/env bash
# Regression-test Ahriman profile isolation and the trusted publication sequence.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
readonly ROOT_DIR

python3 - "$ROOT_DIR/config/ahriman/pkgpool-build.ini.example" \
  "$ROOT_DIR/config/ahriman/pkgpool-publish.ini.example" \
  "$ROOT_DIR/scripts/publish-repository.sh" \
  "$ROOT_DIR/scripts/sign-package-archives.sh" <<'PY'
from pathlib import Path
import sys

build_path, publish_path, publisher_path, package_signer_path = map(Path, sys.argv[1:])


def section_values(path: Path, section: str) -> dict[str, list[str]]:
    in_section = False
    values: dict[str, list[str]] = {}
    for number, raw in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        line = raw.strip()
        if not line or line.startswith(("#", ";")):
            continue
        if line.startswith("[") and line.endswith("]"):
            in_section = line[1:-1].strip() == section
            continue
        if not in_section or "=" not in line:
            continue
        key, value = (part.strip() for part in line.split("=", 1))
        if key.endswith("[]"):
            values.setdefault(key[:-2], []).append(value)
        else:
            values[key] = [value] if value else []
    return values


def require(condition: bool, message: str) -> None:
    if not condition:
        raise SystemExit(message)


build = section_values(build_path, "build").get("triggers", [])
publish = section_values(publish_path, "build").get("triggers", [])
sign = section_values(publish_path, "sign")
require(build == [
    "ahriman.core.housekeeping.ArchiveRotationTrigger",
    "ahriman.core.housekeeping.LogsRotationTrigger",
    "ahriman.core.housekeeping.EventsRotationTrigger",
], f"build profile trigger list mismatch: {build!r}")
require(publish == [], f"publish profile must have no build-result triggers: {publish!r}")
require(sign.get("target") == ["repository"],
        f"publish profile must delegate only repository signing to Ahriman: {sign.get('target')!r}")
require(sign.get("key") == ["$PKGPOOL_GPG_KEY"],
        "Ahriman repository signing key must come from the central configured fingerprint")

publisher = publisher_path.read_text(encoding="utf-8")
package_signer = package_signer_path.read_text(encoding="utf-8")
package_sign = publisher.find("/tmp/sign-package-archives.sh")
repo_sign = publisher.find("repo-sign")
verify = publisher.find("/tmp/verify-repository-signatures.sh")
repo_sync = publisher.find("repo-sync")
require(-1 not in (package_sign, repo_sign, verify, repo_sync),
        "publisher must invoke package signing, Ahriman repo-sign, verification, and Ahriman repo-sync")
require(package_sign < repo_sign < verify < repo_sync,
        "publication order must be package-sign -> repo-sign -> verify -> repo-sync")
require("repo-triggers" not in publisher,
        "publisher must use Ahriman's dedicated repo-sync command, not direct trigger invocation")
require("UploadTrigger" not in publish_path.read_text(encoding="utf-8"),
        "UploadTrigger must not be configured as a build-result trigger in the publish profile")
require("Ahriman owns repository database signing" in package_signer,
        "Nymarea's package signer must not duplicate Ahriman's repository database signing")
require('repository_dir="$PKGPOOL_STATE_DIR/repository/' in publisher and
        'database_archive_signature="$repository_dir/$REPOSITORY.db.tar.gz.sig"' in publisher and
        'sudo rm -f -- "$signature_path"' in publisher and
        'sudo ln -s -- "$REPOSITORY.db.tar.gz.sig" "$temporary_signature_link"' in publisher,
        "publisher must safely replace stale signatures and expose Ahriman's archive signature under Pacman's canonical name")
print("Ahriman profile regression test passed: signing and upload triggers are isolated and ordered safely.")
PY
