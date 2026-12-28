#!/usr/bin/env bash
# Regression-test Ahriman's list-reset semantics for reusable pkgpool profiles.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
readonly ROOT_DIR

python3 - "$ROOT_DIR/config/ahriman/pkgpool-build.ini.example" "$ROOT_DIR/config/ahriman/pkgpool-publish.ini.example" <<'PY'
from pathlib import Path
import sys

def build_trigger_list(path: Path) -> list[str]:
    in_build = False
    seen_reset = False
    triggers: list[str] = []
    for number, raw in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        line = raw.strip()
        if not line or line.startswith(("#", ";")):
            continue
        if line.startswith("[") and line.endswith("]"):
            in_build = line[1:-1].strip() == "build"
            continue
        if not in_build or "=" not in line:
            continue
        key, value = (part.strip() for part in line.split("=", 1))
        if key == "triggers":
            if value:
                raise SystemExit(f"{path}:{number}: triggers reset must be empty")
            triggers.clear()
            seen_reset = True
        elif key == "triggers[]":
            if not seen_reset:
                raise SystemExit(f"{path}:{number}: trigger list appends before reset")
            triggers.append(value)
    if not seen_reset:
        raise SystemExit(f"{path}: [build] must explicitly reset inherited triggers")
    return triggers

build = build_trigger_list(Path(sys.argv[1]))
publish = build_trigger_list(Path(sys.argv[2]))
expected_build = [
    "ahriman.core.housekeeping.ArchiveRotationTrigger",
    "ahriman.core.housekeeping.LogsRotationTrigger",
    "ahriman.core.housekeeping.EventsRotationTrigger",
]
expected_publish = ["ahriman.core.upload.UploadTrigger"]
if build != expected_build:
    raise SystemExit(f"build profile trigger list mismatch: {build!r}")
if publish != expected_publish:
    raise SystemExit(f"publish profile trigger list mismatch: {publish!r}")
print("Ahriman profile regression test passed: build and publish triggers are explicitly isolated.")
PY
