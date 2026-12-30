#!/usr/bin/env python3
"""Validate untrusted candidate.json metadata before a privileged publisher consumes it."""
import argparse
import json
import re
import sys
from pathlib import Path

PACKAGE_BASE = re.compile(r"^[A-Za-z0-9@._+-]{1,255}$")
GIT_SHA = re.compile(r"^[0-9a-f]{40}$")
DECIMAL = re.compile(r"^[0-9]+$")


def fail(message: str) -> None:
    raise SystemExit(f"invalid candidate metadata: {message}")


def package_list(value: object, field: str) -> list[str]:
    if not isinstance(value, str):
        fail(f"{field} must be a string")
    items = value.split()
    if len(items) != len(set(items)):
        fail(f"{field} contains duplicate package bases")
    for item in items:
        if item in {".", ".."} or (item != "all" and not PACKAGE_BASE.fullmatch(item)):
            fail(f"{field} contains an invalid package base: {item!r}")
    if "all" in items and items != ["all"]:
        fail(f"{field}: 'all' must be the only selected package base")
    return items


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("metadata", type=Path)
    parser.add_argument("--run-id", required=True)
    parser.add_argument("--head-sha", required=True)
    args = parser.parse_args()

    if args.metadata.is_symlink() or not args.metadata.is_file() or args.metadata.stat().st_size > 65536:
        fail("candidate.json must be a regular file no larger than 64 KiB")
    try:
        data = json.loads(args.metadata.read_text(encoding="utf-8"))
    except (OSError, UnicodeError, json.JSONDecodeError) as error:
        fail(f"cannot read candidate.json: {error}")
    if not isinstance(data, dict):
        fail("root value must be a JSON object")
    expected_keys = {"schema_version", "kind", "package_bases", "resolved_package_bases", "removed_package_bases",
                     "source_commit", "head_sha", "run_id", "run_attempt"}
    if set(data) != expected_keys:
        fail("candidate metadata contains missing or unexpected fields")
    if data.get("schema_version") != 1 or data.get("kind") != "candidate":
        fail("unsupported candidate metadata schema or kind")

    for field, expected in (
        ("run_id", args.run_id),
        ("head_sha", args.head_sha),
    ):
        if not isinstance(data.get(field), str) or data[field] != expected:
            fail(f"{field} does not match the triggering workflow")
    run_attempt = data.get("run_attempt")
    if (not isinstance(run_attempt, str) or not DECIMAL.fullmatch(run_attempt)
            or int(run_attempt) <= 0):
        fail("run_attempt must be a positive decimal integer")
    if not DECIMAL.fullmatch(args.run_id) or int(args.run_id) <= 0:
        fail("workflow run ID must be a positive decimal integer")
    if not GIT_SHA.fullmatch(args.head_sha):
        fail("triggering head SHA is invalid")

    source_commit = data.get("source_commit")
    if not isinstance(source_commit, str) or not GIT_SHA.fullmatch(source_commit):
        fail("source_commit must be a full lowercase Git SHA")

    selected = package_list(data.get("package_bases"), "package_bases")
    resolved = package_list(data.get("resolved_package_bases"), "resolved_package_bases")
    removed = package_list(data.get("removed_package_bases"), "removed_package_bases")
    if "all" in resolved:
        fail("resolved_package_bases must contain the expanded package list, not 'all'")
    if selected == ["all"]:
        if not resolved and not removed:
            fail("an 'all' selection resolved to no package updates or retirements")
    elif set(resolved) != set(selected):
        fail("resolved_package_bases does not match the requested package_bases")
    if "all" in removed:
        fail("removed_package_bases cannot contain 'all'")
    overlap = sorted(set(resolved) & set(removed))
    if overlap:
        fail(f"package bases cannot be both selected and removed: {', '.join(overlap)}")
    if not selected and not removed:
        fail("candidate metadata contains no package updates or retirements")

    # GitHub Actions output values are now constrained to safe package tokens
    # and hexadecimal/numeric identifiers; no multiline or command injection.
    print(f"package_bases={' '.join(selected)}")
    print(f"resolved_package_bases={' '.join(resolved)}")
    print(f"removed_package_bases={' '.join(removed)}")
    print(f"source_commit={source_commit}")
    print(f"workflow_run_attempt={run_attempt}")


if __name__ == "__main__":
    main()
