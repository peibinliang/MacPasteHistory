#!/usr/bin/env python3
"""Verify an adjacent SHA-256 file using one canonical byte representation."""

import hashlib
import os
import re
import sys


def fail(message: str) -> None:
    print(message, file=sys.stderr)
    raise SystemExit(1)


if len(sys.argv) != 3:
    fail("Usage: verify-exact-sha256-file.py <artifact> <checksum-file>")

artifact_path = os.path.abspath(sys.argv[1])
checksum_path = os.path.abspath(sys.argv[2])
expected_checksum_path = artifact_path + ".sha256"

if os.path.islink(artifact_path) or not os.path.isfile(artifact_path):
    fail("Artifact must be a physical regular file")
if os.path.islink(checksum_path) or not os.path.isfile(checksum_path):
    fail("Checksum must be a physical regular file")
if checksum_path != expected_checksum_path:
    fail("Checksum must be the adjacent <artifact basename>.sha256 file")

digest = hashlib.sha256()
with open(artifact_path, "rb") as artifact:
    for chunk in iter(lambda: artifact.read(1024 * 1024), b""):
        digest.update(chunk)

hex_digest = digest.hexdigest()
if not re.fullmatch(r"[0-9a-f]{64}", hex_digest):
    fail("Computed digest is not lowercase SHA-256")
expected = f"{hex_digest}  {os.path.basename(artifact_path)}\n".encode("utf-8")
with open(checksum_path, "rb") as checksum:
    actual = checksum.read()
if actual != expected:
    fail("Checksum bytes must be: 64 lowercase hex, two ASCII spaces, exact basename, one LF")

print(hex_digest)
