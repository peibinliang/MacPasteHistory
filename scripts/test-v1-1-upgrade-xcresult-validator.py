#!/usr/bin/env python3
"""Contract tests for the exact focused upgrade XCTest result set."""

import json
import pathlib
import subprocess
import tempfile
import unittest


VALIDATOR = pathlib.Path(__file__).with_name("verify-v1-1-upgrade-xcresult.py")
IDENTIFIERS = [
    "V11UpgradeEvidenceTests/testV105Baseline_whenUpgradedToV110_shouldPreserveDataAndConvergeV5V6V7()",
    "V11UpgradeEvidenceTests/testV105Baseline_whenSearchV2Unavailable_shouldRemainUsableAtV6AndRetryV7()",
    "V11UpgradeEvidenceTests/testV105Baseline_whenV5V6OrV7StageFails_shouldRollbackThatStageAndPreserveBaseline()",
    "V11UpgradeEvidenceTests/testUpgradeEvidence_whenReopened_shouldPreserveSlotsTagsCollectionsRulesAndSearch()",
    "V11CleanupOwnershipEvidenceTests/testUpgradeEvidenceCleanupRace_rejectsReplacementStage()",
]


class FocusedUpgradeXCResultTests(unittest.TestCase):
    def validate(self, identifiers=IDENTIFIERS, *, failed=0, skipped=0, total=None, bundle="MacPasteHistoryTests"):
        cases = [{"nodeType": "Test Case", "nodeIdentifier": identifier, "result": "Passed"}
                 for identifier in identifiers]
        summary = {"failedTests": failed, "skippedTests": skipped,
                   "totalTestCount": len(cases) if total is None else total}
        tests = {"testNodes": [{"nodeType": "Unit test bundle", "name": bundle,
                                "children": cases}]}
        with tempfile.TemporaryDirectory(prefix="macpaste-v11-xcresult-") as temporary:
            directory = pathlib.Path(temporary)
            summary_path = directory / "summary.json"
            tests_path = directory / "tests.json"
            summary_path.write_text(json.dumps(summary), encoding="utf-8")
            tests_path.write_text(json.dumps(tests), encoding="utf-8")
            return subprocess.run(["/usr/bin/python3", str(VALIDATOR),
                                   str(summary_path), str(tests_path)],
                                  capture_output=True, text=True, check=False)

    def test_exact_five_focused_tests_pass(self):
        self.assertEqual(self.validate().returncode, 0)

    def test_missing_cleanup_race_is_rejected(self):
        self.assertNotEqual(self.validate(IDENTIFIERS[:-1]).returncode, 0)

    def test_unrelated_fifth_test_is_rejected(self):
        self.assertNotEqual(self.validate(IDENTIFIERS[:-1] + ["OtherTests/testOther()"]).returncode, 0)

    def test_duplicate_cleanup_race_is_rejected(self):
        self.assertNotEqual(self.validate(IDENTIFIERS + [IDENTIFIERS[-1]]).returncode, 0)

    def test_wrong_bundle_is_rejected(self):
        self.assertNotEqual(self.validate(bundle="UnrelatedTests").returncode, 0)

    def test_failed_or_skipped_summary_is_rejected(self):
        self.assertNotEqual(self.validate(failed=1).returncode, 0)
        self.assertNotEqual(self.validate(skipped=1).returncode, 0)


if __name__ == "__main__":
    unittest.main()
