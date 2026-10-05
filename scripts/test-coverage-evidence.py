#!/usr/bin/env python3
"""Unit regressions for source-bound V1.1 differential coverage evidence."""

import importlib.util
import pathlib
import unittest


ROOT = pathlib.Path(__file__).resolve().parent.parent
SOURCE = ROOT / "scripts/coverage-evidence.py"
SPEC = importlib.util.spec_from_file_location("coverage_evidence", SOURCE)
coverage = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(coverage)


class ChangedProductionLineTests(unittest.TestCase):
    def test_new_side_hunks_include_added_lines_and_keep_deletion_only_file(self):
        patch = (
            "@@ -8,2 +8,3 @@\n"
            "-old\n+"
            "+new\n+"
            "+next\n+"
            " context\n"
            "@@ -20,1 +21,0 @@\n"
            "-removed\n"
        )
        self.assertEqual(coverage.changed_new_line_numbers(patch), {8, 9, 10})

    def test_only_production_swift_path_is_eligible(self):
        self.assertTrue(coverage.is_production_swift("MacPasteHistory/Services/A.swift"))
        self.assertFalse(coverage.is_production_swift("MacPasteHistoryTests/A.swift"))
        self.assertFalse(coverage.is_production_swift("scripts/A.swift"))
        self.assertFalse(coverage.is_production_swift("MacPasteHistory/Services/A.txt"))


class XccovLineTests(unittest.TestCase):
    def test_exact_report_path_rejects_ambiguous_and_missing_sources(self):
        source = "/checkout/MacPasteHistory/Services/A.swift"
        report = {"targets": [
            {"files": [{"path": source, "executableLines": 2}]},
        ]}
        self.assertEqual(coverage.report_file_for_path(report, source)["path"], source)
        with self.assertRaises(coverage.EvidenceError):
            coverage.report_file_for_path(report, source + "x")
        report["targets"].append({"files": [{"path": source, "executableLines": 2}]})
        with self.assertRaises(coverage.EvidenceError):
            coverage.report_file_for_path(report, source)

    def test_archive_rejects_duplicate_lines_and_uses_execution_count(self):
        source = "/checkout/MacPasteHistory/Services/A.swift"
        archive = {source: [
            {"line": 1, "isExecutable": False},
            {"line": 2, "isExecutable": True, "executionCount": 0},
            {"line": 3, "isExecutable": True, "executionCount": 1},
        ]}
        self.assertEqual(coverage.archive_line_sets(archive, source), ({2, 3}, {3}))
        archive[source].append({"line": 3, "isExecutable": True, "executionCount": 2})
        with self.assertRaises(coverage.EvidenceError):
            coverage.archive_line_sets(archive, source)

    def test_differential_counts_ignore_changed_nonexecutable_lines(self):
        files = [
            {"path": "MacPasteHistory/Services/A.swift", "changedLines": [1, 2, 3],
             "executableChangedLines": [2, 3], "coveredExecutableChangedLines": [3]},
            {"path": "MacPasteHistory/Services/B.swift", "changedLines": [5],
             "executableChangedLines": [], "coveredExecutableChangedLines": []},
        ]
        self.assertEqual(coverage.coverage_totals(files), (1, 2, 50.0))
        files[0]["coveredExecutableChangedLines"] = [2, 3]
        self.assertEqual(coverage.coverage_totals(files), (2, 2, 100.0))

    def test_xccov_file_summary_can_count_more_regions_than_distinct_source_lines(self):
        # Xcode's report counts regions, while --archive identifies source lines.
        coverage.verify_report_file_counts(
            {"executableLines": 3, "coveredLines": 2}, {2, 3}, {3}
        )


class FullXCTestBindingTests(unittest.TestCase):
    def test_coverage_flag_must_be_exact_enabled_setting(self):
        self.assertTrue(coverage.is_coverage_enabled_command(
            "xcodebuild test -enableCodeCoverage YES -scheme MacPasteHistory"
        ))
        self.assertFalse(coverage.is_coverage_enabled_command(
            "xcodebuild test -enableCodeCoverage NO -scheme MacPasteHistory"
        ))
        self.assertFalse(coverage.is_coverage_enabled_command(
            "xcodebuild test -enableCodeCoverage YES -enableCodeCoverage NO"
        ))


if __name__ == "__main__":
    unittest.main()
