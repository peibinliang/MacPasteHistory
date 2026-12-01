#!/usr/bin/env python3
"""Remove only an upgrade-evidence staging directory with its creation identity.

Descendants are removed relative to opened directory descriptors, so a renamed
stage cannot redirect recursive deletion into a replacement at the old path.
The final empty-root rmdir still uses a pathname; the caller must not claim
protection against a same-user swap in that final kernel-call window.
"""

import os
import pathlib
import re
import stat
import sys


STAGE_PREFIX = ".macpastehistory-v11-evidence."


def fail(message):
    raise SystemExit(f"upgrade staging cleanup rejected: {message}")


def remove_contents(directory_fd):
    for name in os.listdir(directory_fd):
        metadata = os.stat(name, dir_fd=directory_fd, follow_symlinks=False)
        if stat.S_ISDIR(metadata.st_mode):
            child_fd = os.open(
                name,
                os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW,
                dir_fd=directory_fd,
            )
            try:
                remove_contents(child_fd)
            finally:
                os.close(child_fd)
            os.rmdir(name, dir_fd=directory_fd)
        elif stat.S_ISREG(metadata.st_mode) or stat.S_ISLNK(metadata.st_mode):
            os.unlink(name, dir_fd=directory_fd)
        else:
            fail("unsupported staging entry")


def main():
    if len(sys.argv) != 3:
        fail("usage: cleanup-owned-directory.py PATH EXPECTED_DEVICE:INODE")
    path = pathlib.Path(sys.argv[1])
    identity = sys.argv[2]
    if not path.is_absolute() or os.path.normpath(str(path)) != str(path):
        fail("stage path must be absolute and normalized")
    if not path.name.startswith(STAGE_PREFIX) or len(path.name) <= len(STAGE_PREFIX):
        fail("path is not an upgrade evidence staging directory")
    if re.fullmatch(r"[1-9][0-9]*:[1-9][0-9]*", identity) is None:
        fail("invalid creation identity")
    try:
        if path.parent.resolve(strict=True) != path.parent:
            fail("stage parent is not physical")
        directory_fd = os.open(path, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
        try:
            created = os.fstat(directory_fd)
            if identity != f"{created.st_dev}:{created.st_ino}":
                fail("stage identity differs from creation identity")
            remove_contents(directory_fd)
            current = os.stat(path, follow_symlinks=False)
            if identity != f"{current.st_dev}:{current.st_ino}":
                fail("stage path changed before root removal")
            os.rmdir(path)
        finally:
            os.close(directory_fd)
    except OSError as error:
        fail(f"filesystem operation failed ({error.errno})")


if __name__ == "__main__":
    main()
