#!/usr/bin/env python3
"""Compute a deterministic SHA-256 digest for one physical app bundle.

The canonical byte stream is sorted UTF-8 relative path entries below the app
root. Each entry records its type, POSIX mode, path, and either regular-file
bytes or the literal symlink target. Extended attributes and resource forks are
intentionally excluded: they are platform transport metadata, not portable
bundle-tree content. Symlinks must resolve inside the physical app root.
"""

import hashlib
import os
import stat
import sys


def fail(message: str) -> None:
    print(message, file=sys.stderr)
    raise SystemExit(1)


def safe_realpath(root: str, path: str) -> bool:
    try:
        return os.path.commonpath([root, os.path.realpath(path)]) == root
    except ValueError:
        return False


def write_field(digest: "hashlib._Hash", value: bytes) -> None:
    digest.update(len(value).to_bytes(8, "big"))
    digest.update(value)


def main() -> None:
    if len(sys.argv) != 2:
        fail("Usage: release-candidate-app-tree-digest.py <physical-app-bundle>")

    app_path = os.path.abspath(sys.argv[1])
    if os.path.islink(app_path) or not os.path.isdir(app_path):
        fail("App tree digest requires a physical app directory")
    root = os.path.realpath(app_path)
    if root != app_path:
        fail("App tree digest requires a canonical physical app directory")

    entries: list[str] = []
    for directory, subdirectories, filenames in os.walk(root, topdown=True, followlinks=False):
        subdirectories.sort()
        filenames.sort()
        for name in subdirectories + filenames:
            path = os.path.join(directory, name)
            relative = os.path.relpath(path, root)
            if relative == "." or relative.startswith("../") or "\x00" in relative:
                fail("App tree contains an unsafe relative path")
            entries.append(relative)

    digest = hashlib.sha256()
    digest.update(b"MacPasteHistory RC app tree digest v1\0")
    for relative in sorted(entries, key=lambda value: value.encode("utf-8")):
        path = os.path.join(root, relative)
        metadata = os.lstat(path)
        mode = stat.S_IMODE(metadata.st_mode)
        if stat.S_ISLNK(metadata.st_mode):
            entry_type = b"L"
            target = os.readlink(path).encode("utf-8", "surrogateescape")
            if not safe_realpath(root, path) or not os.path.exists(path):
                fail("App tree contains a broken or escaping symbolic link")
            payload = target
        elif stat.S_ISDIR(metadata.st_mode):
            entry_type = b"D"
            payload = b""
        elif stat.S_ISREG(metadata.st_mode):
            entry_type = b"F"
            with open(path, "rb") as source:
                payload = source.read()
        else:
            fail("App tree contains an unsupported filesystem entry")
        write_field(digest, entry_type)
        write_field(digest, format(mode, "04o").encode("ascii"))
        write_field(digest, relative.encode("utf-8", "surrogateescape"))
        write_field(digest, payload)

    print(digest.hexdigest())


if __name__ == "__main__":
    main()
