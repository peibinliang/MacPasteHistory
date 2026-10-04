#!/usr/bin/env python3
import ctypes
import ctypes.util
import errno
import os
import pathlib
import sys

if len(sys.argv) not in (3, 4):
    raise SystemExit("usage: rename-directory-exclusive.py SOURCE DESTINATION [EXPECTED_DEVICE:INODE]")
source = pathlib.Path(sys.argv[1])
destination = pathlib.Path(sys.argv[2])
if not source.is_absolute() or not destination.is_absolute():
    raise SystemExit("paths must be absolute")
source_parent = source.parent.resolve(strict=True)
destination_parent = destination.parent.resolve(strict=True)
if source_parent != destination_parent or source.parent != source_parent or destination.parent != destination_parent:
    raise SystemExit("source and destination must share one physical parent")
if source.is_symlink() or not source.is_dir() or destination.exists() or destination.is_symlink():
    raise SystemExit("source must be a physical directory and destination absent")
if os.stat(source_parent).st_dev != os.stat(source).st_dev:
    raise SystemExit("source must be on destination filesystem")
if len(sys.argv) == 4:
    expected_identity = sys.argv[3]
    source_identity = os.stat(source, follow_symlinks=False)
    if expected_identity != f"{source_identity.st_dev}:{source_identity.st_ino}":
        raise SystemExit("source ownership changed before exclusive publication")

libc = ctypes.CDLL(ctypes.util.find_library("c"), use_errno=True)
renameatx_np = libc.renameatx_np
renameatx_np.argtypes = [ctypes.c_int, ctypes.c_char_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_uint]
renameatx_np.restype = ctypes.c_int
AT_FDCWD = -2
RENAME_EXCL = 0x00000004
result = renameatx_np(AT_FDCWD, os.fsencode(source), AT_FDCWD, os.fsencode(destination), RENAME_EXCL)
if result != 0:
    error = ctypes.get_errno()
    if error in (errno.EEXIST, errno.ENOTEMPTY):
        raise SystemExit("destination appeared during exclusive publication")
    raise OSError(error, os.strerror(error))
