#!/usr/bin/env python3
"""Synthetic xcresult export contract tests for FTS scale attachment extraction."""

import json
import pathlib
import subprocess
import sys
import tempfile
import unittest


EXTRACTOR = pathlib.Path(__file__).with_name("extract-fts-scale-attachments.py")
TEST_IDENTIFIER = (
    "FTSScalePerformanceTests/"
    "testRequestedScaleTier_meetsCorrectnessCapabilityJournalAndLatencyGates()"
)
TEST_IDENTIFIER_URL = (
    "test://com.apple.xcode/MacPasteHistory/MacPasteHistoryTests/"
    "FTSScalePerformanceTests/testRequestedScaleTier_meetsCorrectnessCapabilityJournalAndLatencyGates"
)


class FTSScaleAttachmentExtractionTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = pathlib.Path(self.temporary.name)
        self.exported = self.root / "exported"
        self.exported.mkdir()
        self.output = self.root / "evidence.txt"
        self.attachment = {
            "isAssociatedWithFailure": False,
            "suggestedHumanReadableName": "FTS scale matrix 10k_0_fixture.txt",
            "exportedFileName": "fixture.txt",
        }
        self.rows = [{
            "testIdentifier": TEST_IDENTIFIER,
            "testIdentifierURL": TEST_IDENTIFIER_URL,
            "attachments": [self.attachment],
        }]
        (self.exported / "fixture.txt").write_text("tier=10k", encoding="utf-8")

    def run_extractor(self, *, manifest=None, tier="10k", exported=None, output=None):
        (self.exported / "manifest.json").write_text(
            json.dumps(self.rows) if manifest is None else manifest, encoding="utf-8"
        )
        return subprocess.run(
            [sys.executable, str(EXTRACTOR), str(exported or self.exported), tier, str(output or self.output)],
            capture_output=True,
            text=True,
            check=False,
        )

    def assert_rejected(self, **kwargs):
        result = self.run_extractor(**kwargs)
        self.assertNotEqual(result.returncode, 0, result.stdout)
        self.assertFalse(self.output.exists())

    def test_valid_export_copies_exact_attachment(self):
        result = self.run_extractor()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.output.read_text(encoding="utf-8"), "tier=10k")

    def test_wrong_or_extra_test_identifier_is_rejected(self):
        self.rows[0]["testIdentifier"] = "OtherTests/testSomething()"
        self.assert_rejected()
        self.rows[0]["testIdentifier"] = TEST_IDENTIFIER
        self.rows.append({"testIdentifier": "OtherTests/testSomething()", "attachments": []})
        self.assert_rejected()

    def test_wrong_test_identifier_url_is_rejected(self):
        self.rows[0]["testIdentifierURL"] = TEST_IDENTIFIER_URL + "Other"
        self.assert_rejected()

    def test_wrong_tier_name_or_duplicate_attachment_is_rejected(self):
        self.attachment["suggestedHumanReadableName"] = "FTS scale matrix 50k_0_fixture.txt"
        self.assert_rejected()
        self.attachment["suggestedHumanReadableName"] = "FTS scale matrix 10k_0_fixture.txt"
        self.rows[0]["attachments"].append(dict(self.attachment))
        self.assert_rejected()

    def test_failure_attachment_or_invalid_tier_is_rejected(self):
        self.attachment["isAssociatedWithFailure"] = True
        self.assert_rejected()
        self.attachment["isAssociatedWithFailure"] = False
        self.assert_rejected(tier="1k")

    def test_path_escape_symlinks_and_missing_file_are_rejected(self):
        outside = self.root / "outside.txt"
        outside.write_text("outside", encoding="utf-8")
        for name in ("../outside.txt", str(outside), "missing.txt"):
            with self.subTest(name=name):
                self.attachment["exportedFileName"] = name
                self.assert_rejected()
        (self.exported / "link.txt").symlink_to(outside)
        self.attachment["exportedFileName"] = "link.txt"
        self.assert_rejected()
        (self.exported / "parent").symlink_to(self.root, target_is_directory=True)
        self.attachment["exportedFileName"] = "parent/outside.txt"
        self.assert_rejected()

    def test_malformed_manifest_and_symlinked_manifest_are_rejected(self):
        self.assert_rejected(manifest="{bad json")
        self.assert_rejected(manifest='[{"testIdentifier":"first","testIdentifier":"second"}]')
        (self.exported / "manifest.json").unlink()
        (self.exported / "manifest.json").symlink_to(self.root / "outside.json")
        result = subprocess.run(
            [sys.executable, str(EXTRACTOR), str(self.exported), "10k", str(self.output)],
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(self.output.exists())

    def test_symlinked_export_root_and_empty_attachment_are_rejected(self):
        linked_root = self.root / "linked-export"
        linked_root.symlink_to(self.exported, target_is_directory=True)
        self.assert_rejected(exported=linked_root)
        (self.exported / "fixture.txt").write_bytes(b"")
        self.assert_rejected()

    def test_existing_output_is_not_overwritten(self):
        self.output.write_text("old", encoding="utf-8")
        result = self.run_extractor()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.output.read_text(encoding="utf-8"), "old")


if __name__ == "__main__":
    unittest.main()
