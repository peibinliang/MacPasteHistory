#!/usr/bin/env python3
"""Regression cases for mandatory V1.1 manual outcome rows in final mode."""

import pathlib
import subprocess
import tempfile
import unittest


ROOT = pathlib.Path(__file__).resolve().parent.parent
VALIDATOR = ROOT / "scripts/validate-manual-qa-record.sh"
TEMPLATE = ROOT / "docs/release/manual-qa-record.md"


class ManualOutcomeGateTests(unittest.TestCase):
    def setUp(self):
        self.scratch = tempfile.TemporaryDirectory(prefix="v11-manual-outcome-")
        self.addCleanup(self.scratch.cleanup)
        self.record = pathlib.Path(self.scratch.name) / "record.md"
        self.all_pass = TEMPLATE.read_text(encoding="utf-8").replace("⬜ Not run", "✅ Pass")

    def validate(self, section, row, status):
        original = next(
            line for line in self.all_pass.splitlines()
            if line.startswith(f"| {row} |")
        )
        changed = original.replace("| ✅ Pass |", f"| {status} |", 1)
        self.assertNotEqual(original, changed)
        self.record.write_text(self.all_pass.replace(original, changed, 1), encoding="utf-8")
        result = subprocess.run(
            [str(VALIDATOR), "--allow-adhoc", "--require-v11-pass", str(self.record)],
            cwd=ROOT, capture_output=True, text=True, check=False,
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(f"{section} / {row} requires ✅ Pass", result.stdout + result.stderr)

    def test_pinned_slot_failure_is_not_final_pass(self):
        self.validate("Release App Workflow", "Pinned Slots empty state", "❌ Fail")

    def test_application_rule_blocker_is_not_final_pass(self):
        self.validate("V1.1 Application Rules", "Enabled Don't Record", "⚠️ Blocked")

    def test_tag_collection_na_is_not_final_pass(self):
        self.validate("V1.1 Tags And Smart Collections", "Tag entry points", "N/A")

    def test_search_failure_is_not_final_pass(self):
        self.validate("V1.1 FTS5 Search V2", "Old-record indexed recall", "❌ Fail")

    def test_upgrade_network_failure_path_must_pass(self):
        self.validate("V1.0.5 → V1.1.0 Upgrade Evidence", "Network unavailable", "N/A")

    def test_upgrade_signature_failure_path_must_pass(self):
        self.validate("V1.0.5 → V1.1.0 Upgrade Evidence", "Invalid EdDSA signature", "⚠️ Blocked")

    def test_all_pass_has_no_v11_outcome_blocker(self):
        self.record.write_text(self.all_pass, encoding="utf-8")
        result = subprocess.run(
            [str(VALIDATOR), "--allow-adhoc", "--require-v11-pass", str(self.record)],
            cwd=ROOT, capture_output=True, text=True, check=False,
        )
        self.assertNotIn("requires ✅ Pass", result.stdout + result.stderr)

    def test_nonfinal_record_keeps_nonpass_outcome_without_final_blocker(self):
        original = next(
            line for line in self.all_pass.splitlines()
            if line.startswith("| Tag entry points |")
        )
        changed = original.replace("| ✅ Pass |", "| ⚠️ Blocked |", 1)
        self.record.write_text(self.all_pass.replace(original, changed, 1), encoding="utf-8")
        result = subprocess.run(
            [str(VALIDATOR), "--allow-adhoc", str(self.record)],
            cwd=ROOT, capture_output=True, text=True, check=False,
        )
        self.assertIn("# Manual QA Record Validation", result.stdout)
        self.assertNotIn("requires ✅ Pass", result.stdout + result.stderr)
        self.assertNotIn("V1.1 manual feature or upgrade outcomes are not all direct passes", result.stdout)


if __name__ == "__main__":
    unittest.main()
