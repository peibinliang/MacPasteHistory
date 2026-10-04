#!/usr/bin/env python3
"""Regression tests for identity-bound upgrade evidence staging cleanup."""

import os
import pathlib
import subprocess
import sys
import tempfile
import unittest


HELPER = pathlib.Path(__file__).with_name("cleanup-owned-directory.py")


class CleanupOwnedDirectoryTests(unittest.TestCase):
    def setUp(self):
        self.root = tempfile.TemporaryDirectory(prefix="macpaste-upgrade-cleanup-", dir="/private/tmp")
        self.addCleanup(self.root.cleanup)
        self.parent = pathlib.Path(self.root.name)

    @staticmethod
    def identity(path):
        metadata = path.stat()
        return f"{metadata.st_dev}:{metadata.st_ino}"

    def run_cleanup(self, path, identity):
        return subprocess.run(
            [sys.executable, str(HELPER), str(path), identity],
            capture_output=True,
            text=True,
            check=False,
        )

    def test_owned_directory_is_removed_with_nested_contents(self):
        stage = self.parent / ".macpastehistory-v11-evidence.stage"
        nested = stage / "nested"
        nested.mkdir(parents=True)
        (nested / "synthetic-marker").write_text("synthetic", encoding="utf-8")

        result = self.run_cleanup(stage, self.identity(stage))

        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(stage.exists())

    def test_replacement_directory_is_preserved_when_inode_changes(self):
        stage = self.parent / ".macpastehistory-v11-evidence.stage"
        stage.mkdir()
        (stage / "owned-marker").write_text("owned", encoding="utf-8")
        original_identity = self.identity(stage)
        moved = self.parent / ".macpastehistory-v11-evidence.moved-owned-stage"
        stage.rename(moved)
        stage.mkdir()
        replacement_marker = stage / "replacement-marker"
        replacement_marker.write_text("replacement", encoding="utf-8")

        result = self.run_cleanup(stage, original_identity)

        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(replacement_marker.read_text(encoding="utf-8"), "replacement")
        self.assertEqual((moved / "owned-marker").read_text(encoding="utf-8"), "owned")

    def test_symlink_stage_is_rejected_without_touching_target(self):
        target = self.parent / "target"
        target.mkdir()
        (target / "marker").write_text("target", encoding="utf-8")
        stage = self.parent / ".macpastehistory-v11-evidence.stage"
        stage.symlink_to(target, target_is_directory=True)

        result = self.run_cleanup(stage, self.identity(target))

        self.assertNotEqual(result.returncode, 0)
        self.assertEqual((target / "marker").read_text(encoding="utf-8"), "target")

    def test_malformed_identity_is_rejected_without_deletion(self):
        stage = self.parent / ".macpastehistory-v11-evidence.stage"
        stage.mkdir()

        result = self.run_cleanup(stage, "not-an-inode")

        self.assertNotEqual(result.returncode, 0)
        self.assertTrue(stage.is_dir())

    def test_unrelated_directory_name_is_rejected_even_with_matching_identity(self):
        unrelated = self.parent / "unrelated-user-directory"
        unrelated.mkdir()
        (unrelated / "marker").write_text("keep", encoding="utf-8")

        result = self.run_cleanup(unrelated, self.identity(unrelated))

        self.assertNotEqual(result.returncode, 0)
        self.assertEqual((unrelated / "marker").read_text(encoding="utf-8"), "keep")


if __name__ == "__main__":
    unittest.main()
