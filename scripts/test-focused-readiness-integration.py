#!/usr/bin/env python3
"""Require an explicit, independently verified focused XCTest release gate."""

import pathlib
import subprocess
import unittest


REPORT = pathlib.Path(__file__).with_name("release-readiness-report.sh")


class FocusedReadinessIntegrationTests(unittest.TestCase):
    def test_readiness_exposes_source_bound_focused_xctest_gate(self):
        help_result = subprocess.run(
            [str(REPORT), "--help"], capture_output=True, text=True, check=False,
        )
        self.assertEqual(help_result.returncode, 0, help_result.stderr)
        self.assertIn("--focused-xctest-evidence", help_result.stdout)

        source = REPORT.read_text(encoding="utf-8")
        function = source.split("verify_focused_xctest_evidence() {", 1)[1].split("\n}", 1)[0]
        self.assertIn('require_physical_absolute_input "$1" file', function)
        self.assertIn(
            '"$REPO_ROOT/scripts/focused-xctest-evidence.py" verify "$1" "$candidate_commit"',
            function,
        )
        self.assertIn('add_check_row "Focused XCTest evidence" "PASS"', source)
        self.assertIn('add_failed_gate "Focused XCTest evidence"', source)


if __name__ == "__main__":
    unittest.main()
