#!/usr/bin/env python3
"""Copy the single retained FTS scale attachment from an xcresult export."""

import json
import os
import pathlib
import re
import shutil
import stat
import sys


TEST_IDENTIFIER = (
    "FTSScalePerformanceTests/"
    "testRequestedScaleTier_meetsCorrectnessCapabilityJournalAndLatencyGates()"
)
TEST_IDENTIFIER_URL = (
    "test://com.apple.xcode/MacPasteHistory/MacPasteHistoryTests/"
    "FTSScalePerformanceTests/testRequestedScaleTier_meetsCorrectnessCapabilityJournalAndLatencyGates"
)
TIERS = frozenset(("10k", "50k", "100k"))


def reject_duplicate_keys(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"duplicate JSON key: {key}")
        result[key] = value
    return result


def physical_regular_file(path):
    return stat.S_ISREG(path.lstat().st_mode)


def attachment_path(source, exported_name):
    if not isinstance(exported_name, str) or not exported_name or "\\" in exported_name:
        raise ValueError("unsafe exported attachment name")
    relative = pathlib.PurePosixPath(exported_name)
    if relative.is_absolute() or any(part in ("", ".", "..") for part in exported_name.split("/")):
        raise ValueError("unsafe exported attachment path")
    path = source.joinpath(*relative.parts)
    current = source
    for part in relative.parts[:-1]:
        current /= part
        if not stat.S_ISDIR(current.lstat().st_mode):
            raise ValueError("exported attachment parent is not a physical directory")
    if not physical_regular_file(path) or path.stat().st_size == 0:
        raise ValueError("exported attachment is not a physical regular file")
    return path


def extract(source, tier, output):
    if tier not in TIERS:
        raise ValueError("tier must be 10k, 50k, or 100k")
    if not source.is_absolute() or not stat.S_ISDIR(source.lstat().st_mode):
        raise ValueError("export source must be a physical absolute directory")
    manifest_path = source / "manifest.json"
    if not physical_regular_file(manifest_path):
        raise ValueError("attachment manifest must be a physical regular file")
    with manifest_path.open(encoding="utf-8") as stream:
        manifest = json.load(stream, object_pairs_hook=reject_duplicate_keys)
    if not isinstance(manifest, list) or len(manifest) != 1 or not isinstance(manifest[0], dict):
        raise ValueError("attachment manifest must contain exactly one test row")
    row = manifest[0]
    if row.get("testIdentifier") != TEST_IDENTIFIER:
        raise ValueError("attachment manifest has the wrong test identifier")
    if "testIdentifierURL" in row and row["testIdentifierURL"] != TEST_IDENTIFIER_URL:
        raise ValueError("attachment manifest has the wrong test identifier URL")
    attachments = row.get("attachments")
    if not isinstance(attachments, list) or len(attachments) != 1:
        raise ValueError("expected exactly one FTS scale attachment")
    attachment = attachments[0]
    if not isinstance(attachment, dict) or attachment.get("isAssociatedWithFailure") is not False:
        raise ValueError("FTS scale attachment is malformed or associated with failure")
    name = attachment.get("suggestedHumanReadableName")
    expected_name = rf"FTS scale matrix {tier}_[0-9]+_[^/\\]+\.txt"
    if not isinstance(name, str) or re.fullmatch(expected_name, name) is None:
        raise ValueError("unexpected FTS scale attachment name")
    source_file = attachment_path(source, attachment.get("exportedFileName"))
    if not output.is_absolute() or not stat.S_ISDIR(output.parent.lstat().st_mode):
        raise ValueError("output must be an absolute path in a physical directory")
    # Exclusive creation prevents overwriting evidence or following an output symlink.
    descriptor = os.open(output, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
    try:
        with os.fdopen(descriptor, "wb") as destination, source_file.open("rb") as origin:
            shutil.copyfileobj(origin, destination)
    except Exception:
        output.unlink(missing_ok=True)
        raise


def main():
    if len(sys.argv) != 4:
        raise SystemExit("usage: extract-fts-scale-attachments.py EXPORTED_DIR TIER OUTPUT_FILE")
    try:
        extract(pathlib.Path(sys.argv[1]), sys.argv[2], pathlib.Path(sys.argv[3]))
    except (OSError, UnicodeError, json.JSONDecodeError, ValueError) as error:
        raise SystemExit(f"FTS scale attachment extraction failed: {error}") from error


if __name__ == "__main__":
    main()
