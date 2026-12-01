#!/usr/bin/env python3
"""Unit regressions for source-bound V1.1 differential coverage evidence."""

import importlib.util
import pathlib
import subprocess
import tempfile
import unittest
from unittest import mock


ROOT = pathlib.Path(__file__).resolve().parent.parent
SOURCE = ROOT / "scripts/coverage-evidence.py"
SPEC = importlib.util.spec_from_file_location("coverage_evidence", SOURCE)
coverage = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(coverage)


class ChangedProductionLineTests(unittest.TestCase):
    def test_new_side_hunks_include_added_lines_and_keep_deletion_only_file(self):
        patch = (
            "@@ -8,2 +8,3 @@\n"
            "-old\n"
            "+new\n"
            "+next\n"
            " context\n"
            "@@ -20,1 +21,0 @@\n"
            "-removed\n"
        )
        self.assertEqual(coverage.changed_new_line_numbers(patch), {8, 9})

    def test_only_production_swift_path_is_eligible(self):
        self.assertTrue(coverage.is_production_swift("MacPasteHistory/Services/A.swift"))
        self.assertFalse(coverage.is_production_swift("MacPasteHistoryTests/A.swift"))
        self.assertFalse(coverage.is_production_swift("scripts/A.swift"))
        self.assertFalse(coverage.is_production_swift("MacPasteHistory/Services/A.txt"))


class XccovLineTests(unittest.TestCase):
    def test_exact_report_path_rejects_ambiguous_and_missing_sources(self):
        source = "/checkout/MacPasteHistory/Services/A.swift"
        report = {"targets": [
            {"buildProductPath": "/build/粘易.app/Contents/MacOS/粘易",
             "files": [{"path": source, "executableLines": 2}]},
        ]}
        self.assertEqual(coverage.report_file_for_path(report, source)["path"], source)
        with self.assertRaises(coverage.EvidenceError):
            coverage.report_file_for_path(report, source + "x")
        report["targets"].append({"buildProductPath": "/other/粘易.app/Contents/MacOS/粘易",
                                  "files": [{"path": source, "executableLines": 2}]})
        with self.assertRaises(coverage.EvidenceError):
            coverage.report_file_for_path(report, source)

    def test_production_source_cannot_be_satisfied_by_test_target_coverage(self):
        source = "/checkout/MacPasteHistory/Services/A.swift"
        report = {"targets": [
            {"buildProductPath": "/build/MacPasteHistoryTests.xctest/Contents/MacOS/MacPasteHistoryTests",
             "files": [{"path": source, "executableLines": 2}]},
        ]}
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

    def test_absent_xccov_archive_requires_exact_no_lines_error(self):
        source = "/checkout/MacPasteHistory/Models/Status.swift"
        error = f'Error: Error Domain=XCCovErrorDomain Code=0 "Failed to find coverage lines for {source}"'
        with mock.patch.object(coverage.subprocess, "run", return_value=subprocess.CompletedProcess(
            [], 1, b"", error.encode("utf-8")
        )):
            self.assertIsNone(coverage.xccov_archive_or_absent(pathlib.Path("/tmp/test.xcresult"), source))
        with mock.patch.object(coverage.subprocess, "run", return_value=subprocess.CompletedProcess(
            [], 1, b"", b"unexpected failure"
        )):
            with self.assertRaises(coverage.EvidenceError):
                coverage.xccov_archive_or_absent(pathlib.Path("/tmp/test.xcresult"), source)

    def test_declaration_only_model_can_be_absent_but_method_cannot(self):
        path = "MacPasteHistory/Models/Status.swift"
        source = "import Foundation\n\nenum Status: String {\n    case ready\n}\n"
        self.assertTrue(coverage.is_declaration_only_model(path, source))
        self.assertFalse(coverage.is_declaration_only_model(path, source.replace(
            "    case ready", "    case ready\n    func run() {}"
        )))
        self.assertFalse(coverage.is_declaration_only_model("MacPasteHistory/Services/Status.swift", source))

    def test_missing_declaration_model_is_kept_with_zero_executable_lines(self):
        path = "MacPasteHistory/Models/Status.swift"
        report = {"targets": [{"buildProductPath": "/build/粘易.app/Contents/MacOS/粘易",
                               "files": []}]}
        source = "import Foundation\nenum Status: String {\n    case ready\n}\n"
        with tempfile.TemporaryDirectory() as temporary:
            directory = pathlib.Path(temporary)
            (directory / "archives").mkdir()
            with mock.patch.object(coverage, "git", return_value=source), mock.patch.object(
                coverage, "xccov_archive_or_absent", return_value=None
            ), mock.patch.object(coverage, "app_target_covers_source"):
                row = coverage.make_file_row(
                    path, {3}, report, pathlib.Path("/tmp/test.xcresult"), directory,
                    write=False, candidate="a" * 40,
                )
            self.assertEqual(row["changedLines"], [3])
            self.assertEqual(row["executableChangedLines"], [])
            self.assertEqual(row["coveredExecutableChangedLines"], [])
            self.assertIsNone(row["archive"])

    def test_absent_model_must_belong_to_application_source_target(self):
        valid = "targets:\n  MacPasteHistory:\n    sources:\n      - path: MacPasteHistory\n  MacPasteHistoryTests:\n"
        with mock.patch.object(coverage, "git", return_value=valid):
            coverage.app_target_covers_source("a" * 40, "MacPasteHistory/Models/Status.swift")
        with mock.patch.object(coverage, "git", return_value="targets:\n  MacPasteHistory:\n    sources: []\n"):
            with self.assertRaises(coverage.EvidenceError):
                coverage.app_target_covers_source("a" * 40, "MacPasteHistory/Models/Status.swift")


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

    def test_verify_enforces_expected_base_commit_when_supplied(self):
        with tempfile.TemporaryDirectory() as temporary:
            evidence_path = pathlib.Path(temporary) / "coverage-evidence.json"
            record = {
                "schemaVersion": 1, "kind": "differential-coverage", "status": "PASS",
                "candidateCommit": "a" * 40, "baseCommit": "b" * 40,
                "evidenceRunID": "run-1", "fullXCTestEvidence": "/tmp/full.json",
                "fullXCTestEvidenceSha256": "c" * 64, "xcresult": "/tmp/full.xcresult",
                "xcresultTreeSha256": "d" * 64, "xccovReport": "/tmp/xccov.json",
                "xccovReportSha256": "e" * 64, "changedLinesReport": "/tmp/changed.json",
                "changedLinesReportSha256": "f" * 64, "coveredExecutableLines": 10,
                "executableLines": 10, "percentage": 100.0,
            }
            evidence_path.write_bytes(coverage.json_bytes(record))
            with mock.patch.object(coverage, "valid_commit"):
                with self.assertRaises(coverage.EvidenceError):
                    coverage.verify(evidence_path, "a" * 40, expected_base="9" * 40)


if __name__ == "__main__":
    unittest.main()
