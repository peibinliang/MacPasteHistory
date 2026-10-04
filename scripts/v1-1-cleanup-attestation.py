#!/usr/bin/env python3
"""Derive and verify V1.1 cleanup ownership evidence from an XCTest attachment."""

import json
import os
import pathlib
import plistlib
import re
import subprocess
import sys


TEST_ID = "V11CleanupOwnershipEvidenceTests/testUpgradeEvidenceCleanupRace_rejectsReplacementStage()"
OWNER = "V11CleanupOwnershipEvidenceTests"
SOURCE_KEYS = {
    "testIdentifier", "candidateCommit", "evidenceRunID", "owner", "stagePath",
    "stageDevice", "createdInode", "removedOnlyOwnedPath", "replacementRejected",
    "replacementFixtureSha256",
}
TREE_DIGEST = pathlib.Path(__file__).with_name("release-candidate-app-tree-digest.py")


def fail(message):
    raise SystemExit(f"cleanup attestation rejected: {message}")


def physical_file(path):
    if not path.is_absolute() or path.is_symlink() or not path.is_file():
        fail("attachment or attestation must be a physical absolute file")


def physical_xcresult(path):
    if not path.is_absolute() or path.is_symlink() or not path.is_dir() or path.name != "focused-upgrade-tests.xcresult":
        fail("focused xcresult must be a physical absolute directory")


def valid_stage_path(value):
    if not isinstance(value, str):
        return False
    sandbox_tmp = re.fullmatch(
        r"/Users/[^/]+/Library/Containers/com\.peibin\.MacPasteHistory/Data/tmp/.+",
        value,
    ) is not None
    if not value.startswith(("/private/tmp/", "/private/var/folders/")) and not sandbox_tmp:
        return False
    return os.path.normpath(value) == value and "/../" not in value and not value.endswith("/..")


def read_source(path):
    physical_file(path)
    try:
        value = plistlib.loads(path.read_bytes())
    except (OSError, ValueError, TypeError, plistlib.InvalidFileException):
        fail("cleanup attachment is not a valid plist")
    if not isinstance(value, dict) or set(value) != SOURCE_KEYS:
        fail("cleanup attachment has missing or unexpected fields")
    if (value["testIdentifier"] != TEST_ID
            or value["owner"] != OWNER
            or not isinstance(value["candidateCommit"], str)
            or re.fullmatch(r"[0-9a-f]{40}", value["candidateCommit"]) is None
            or not isinstance(value["evidenceRunID"], str)
            or not value["evidenceRunID"]
            or not valid_stage_path(value["stagePath"])
            or type(value["stageDevice"]) is not int or value["stageDevice"] <= 0
            or type(value["createdInode"]) is not int or value["createdInode"] <= 0
            or value["removedOnlyOwnedPath"] is not True
            or value["replacementRejected"] is not True
            or not isinstance(value["replacementFixtureSha256"], str)
            or re.fullmatch(r"[0-9a-f]{64}", value["replacementFixtureSha256"]) is None):
        fail("cleanup attachment contains invalid ownership evidence")
    return value


def expected_payload(attachment, xcresult):
    source = read_source(attachment)
    physical_xcresult(xcresult)
    digest = subprocess.run(
        [sys.executable, str(TREE_DIGEST), str(xcresult)],
        capture_output=True,
        text=True,
        check=False,
    )
    tree_sha = digest.stdout.strip()
    if digest.returncode != 0 or re.fullmatch(r"[0-9a-f]{64}", tree_sha) is None:
        fail("focused xcresult tree is invalid")
    return {
        **source,
        "schemaVersion": 2,
        "status": "PASS",
        "attachment": xcresult.name,
        "attachmentTreeSha256": tree_sha,
    }


def canonical_bytes(value):
    return (json.dumps(value, sort_keys=True, separators=(",", ":")) + "\n").encode("utf-8")


def main():
    if len(sys.argv) not in (5, 7) or sys.argv[1] not in ("produce", "verify"):
        fail("usage: v1-1-cleanup-attestation.py produce ATTACHMENT XCRESULT OUTPUT | verify ATTACHMENT XCRESULT OUTPUT COMMIT RUN_ID")
    mode = sys.argv[1]
    if (mode == "produce" and len(sys.argv) != 5) or (mode == "verify" and len(sys.argv) != 7):
        fail("wrong argument count")
    attachment = pathlib.Path(sys.argv[2])
    xcresult = pathlib.Path(sys.argv[3])
    output = pathlib.Path(sys.argv[4])
    value = expected_payload(attachment, xcresult)
    if not output.is_absolute() or output.is_symlink() or output.name != "cleanup-ownership-attestation.json":
        fail("attestation output must be a physical absolute path with its canonical name")
    canonical = canonical_bytes(value)
    if mode == "produce":
        if output.exists():
            fail("attestation output already exists")
        output.write_bytes(canonical)
        return
    physical_file(output)
    if value["candidateCommit"] != sys.argv[5] or value["evidenceRunID"] != sys.argv[6]:
        fail("candidate commit or evidence run differs from attachment")
    if output.read_bytes() != canonical:
        fail("retained attestation differs from re-exported XCTest attachment")


if __name__ == "__main__":
    main()
