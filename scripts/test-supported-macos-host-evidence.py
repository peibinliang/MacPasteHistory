#!/usr/bin/env python3
"""Focused host-identity checks for retained supported-macOS XCTest evidence."""

import hashlib
import importlib.util
import pathlib
import tempfile
import unittest


MODULE_PATH = pathlib.Path(__file__).with_name("supported-macos-host-evidence.py")
SPEC = importlib.util.spec_from_file_location("supported_macos_host_evidence", MODULE_PATH)
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)


class SupportedMacOSHostEvidenceTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="supported-macos-host-")
        self.addCleanup(self.temporary.cleanup)
        self.raw_path = pathlib.Path(self.temporary.name).resolve() / "sw-vers.txt"
        self.raw = b"ProductName:\tmacOS\nProductVersion:\t14.8.7\nBuildVersion:\t23J520\n"
        self.raw_path.write_bytes(self.raw)
        self.run = {
            "macOS": "14",
            "swVers": "14.8.7",
            "swVersOutput": str(self.raw_path),
            "swVersOutputSha256": hashlib.sha256(self.raw).hexdigest(),
        }
        self.summary = {
            "devicesAndConfigurations": [{
                "device": {
                    "architecture": "arm64",
                    "deviceId": "synthetic-device-id",
                    "osBuildNumber": "23J520",
                    "osVersion": "14.8.7",
                    "platform": "macOS",
                }
            }]
        }

    def test_matching_raw_host_and_xcresult_pass(self):
        MODULE.verify_host_identity(self.run, self.summary)

    def test_relabelled_newer_xcresult_fails(self):
        self.summary["devicesAndConfigurations"][0]["device"]["osVersion"] = "26.5.2"
        with self.assertRaises(MODULE.HostEvidenceError):
            MODULE.verify_host_identity(self.run, self.summary)

    def test_raw_output_tamper_fails_digest(self):
        self.raw_path.write_bytes(self.raw + b"changed\n")
        with self.assertRaises(MODULE.HostEvidenceError):
            MODULE.verify_host_identity(self.run, self.summary)

    def test_xcresult_build_mismatch_fails(self):
        self.summary["devicesAndConfigurations"][0]["device"]["osBuildNumber"] = "23J999"
        with self.assertRaises(MODULE.HostEvidenceError):
            MODULE.verify_host_identity(self.run, self.summary)

    def test_wrong_architecture_fails(self):
        self.summary["devicesAndConfigurations"][0]["device"]["architecture"] = "x86_64"
        with self.assertRaises(MODULE.HostEvidenceError):
            MODULE.verify_host_identity(self.run, self.summary)

    def test_symlinked_raw_output_fails(self):
        linked = pathlib.Path(self.temporary.name).resolve() / "linked.txt"
        linked.symlink_to(self.raw_path)
        self.run["swVersOutput"] = str(linked)
        with self.assertRaises(MODULE.HostEvidenceError):
            MODULE.verify_host_identity(self.run, self.summary)

    def test_readiness_delegates_to_retained_attachment_verifier(self):
        readiness = MODULE_PATH.with_name("release-readiness-report.sh").read_text()
        evidence_block = readiness.split("verify_supported_macos_evidence() {", 1)[1].split("\n}", 1)[0]
        self.assertIn(
            '/usr/bin/python3 "$REPO_ROOT/scripts/supported-macos-evidence.py" verify "$1" "$candidate_commit"',
            evidence_block,
        )

    def test_complete_suite_accepts_known_full_run(self):
        self.summary.update({
            "result": "Passed", "totalTestCount": 740, "passedTests": 739,
            "failedTests": 0, "skippedTests": 1, "expectedFailures": 0,
        })
        MODULE.verify_complete_suite(self.summary, "xcodebuild -scheme MacPasteHistory test")

    def test_complete_suite_rejects_narrowed_command(self):
        self.summary.update({
            "result": "Passed", "totalTestCount": 740, "passedTests": 739,
            "failedTests": 0, "skippedTests": 1, "expectedFailures": 0,
        })
        for flag in ("-only-testing:MacPasteHistoryTests/OneTest", "-skip-testing:MacPasteHistoryTests/OtherTest"):
            with self.subTest(flag=flag), self.assertRaises(MODULE.HostEvidenceError):
                MODULE.verify_complete_suite(self.summary, f"xcodebuild -scheme MacPasteHistory {flag} test")

    def test_complete_suite_rejects_one_test_result(self):
        self.summary.update({
            "result": "Passed", "totalTestCount": 1, "passedTests": 1,
            "failedTests": 0, "skippedTests": 0, "expectedFailures": 0,
        })
        with self.assertRaises(MODULE.HostEvidenceError):
            MODULE.verify_complete_suite(self.summary, "xcodebuild -scheme MacPasteHistory test")

    def test_complete_suite_rejects_unexpected_skips(self):
        self.summary.update({
            "result": "Passed", "totalTestCount": 740, "passedTests": 738,
            "failedTests": 0, "skippedTests": 2, "expectedFailures": 0,
        })
        with self.assertRaises(MODULE.HostEvidenceError):
            MODULE.verify_complete_suite(self.summary, "xcodebuild -scheme MacPasteHistory test")

    def test_release_full_suite_accepts_exact_destination_and_counts(self):
        self.summary.update({
            "result": "Passed", "totalTestCount": 740, "passedTests": 739,
            "failedTests": 0, "skippedTests": 1, "expectedFailures": 0,
        })
        MODULE.verify_release_full_suite(
            self.summary,
            "xcodebuild -project MacPasteHistory.xcodeproj -scheme MacPasteHistory "
            "-destination 'platform=macOS,arch=arm64' test",
            test_count=740,
            failure_count=0,
            skipped_count=1,
            skipped_test_ids={
                "FTSScalePerformanceTests/testRequestedScaleTier_meetsCorrectnessCapabilityJournalAndLatencyGates()"
            },
        )

    def test_release_full_suite_accepts_two_documented_conditional_skips(self):
        self.summary.update({
            "result": "Passed", "totalTestCount": 741, "passedTests": 739,
            "failedTests": 0, "skippedTests": 2, "expectedFailures": 0,
        })
        command = (
            "xcodebuild -project MacPasteHistory.xcodeproj -scheme MacPasteHistory "
            "-destination platform=macOS,arch=arm64 test"
        )
        MODULE.verify_release_full_suite(
            self.summary, command, 741, 0, 2,
            skipped_test_ids={
                "FTSScalePerformanceTests/testRequestedScaleTier_meetsCorrectnessCapabilityJournalAndLatencyGates()",
                "SupportedMacOSEvidenceTests/testSupportedMacOSEvidence_isBoundToHostAndCandidate()",
            },
        )

    def test_release_full_suite_rejects_unrecognized_or_unproven_skips(self):
        self.summary.update({
            "result": "Passed", "totalTestCount": 741, "passedTests": 739,
            "failedTests": 0, "skippedTests": 2, "expectedFailures": 0,
        })
        command = (
            "xcodebuild -project MacPasteHistory.xcodeproj -scheme MacPasteHistory "
            "-destination platform=macOS,arch=arm64 test"
        )
        for skipped_ids in (None, set(), {"OtherTests/testSkipped()"}):
            with self.subTest(skipped_ids=skipped_ids), self.assertRaises(MODULE.HostEvidenceError):
                MODULE.verify_release_full_suite(
                    self.summary, command, 741, 0, 2, skipped_test_ids=skipped_ids,
                )

    def test_skipped_test_ids_reads_only_skipped_leaf_cases(self):
        tree = {"testNodes": [{"children": [
            {"name": "Suite", "nodeType": "Test Suite", "result": "Skipped", "children": [
                {"nodeType": "Test Case", "result": "Skipped", "nodeIdentifier": "Suite/testA()"}
            ]},
            {"nodeType": "Test Case", "result": "Passed", "nodeIdentifier": "Suite/testB()"},
        ]}]}
        self.assertEqual(MODULE.skipped_test_ids_from_tree(tree), {"Suite/testA()"})

    def test_release_full_suite_rejects_narrowed_or_tiny_run(self):
        self.summary.update({
            "result": "Passed", "totalTestCount": 740, "passedTests": 740,
            "failedTests": 0, "skippedTests": 0, "expectedFailures": 0,
        })
        base = "xcodebuild -project MacPasteHistory.xcodeproj -scheme MacPasteHistory -destination platform=macOS,arch=arm64"
        for suffix in (
            "-only-testing:MacPasteHistoryTests/OneTest test",
            "-skip-testing:MacPasteHistoryTests/OtherTest test",
        ):
            with self.subTest(suffix=suffix), self.assertRaises(MODULE.HostEvidenceError):
                MODULE.verify_release_full_suite(self.summary, f"{base} {suffix}", 740, 0, 0)
        self.summary.update({"totalTestCount": 1, "passedTests": 1})
        with self.assertRaises(MODULE.HostEvidenceError):
            MODULE.verify_release_full_suite(self.summary, f"{base} test", 1, 0, 0)

    def test_release_full_suite_rejects_selected_test_plan(self):
        self.summary.update({
            "result": "Passed", "totalTestCount": 700, "passedTests": 700,
            "failedTests": 0, "skippedTests": 0, "expectedFailures": 0,
        })
        command = (
            "xcodebuild -project MacPasteHistory.xcodeproj -scheme MacPasteHistory "
            "-destination platform=macOS,arch=arm64 -testPlan Partial700 test"
        )
        with self.assertRaises(MODULE.HostEvidenceError):
            MODULE.verify_release_full_suite(self.summary, command, 700, 0, 0)

    def test_release_full_suite_accepts_documented_developer_dir_assignment(self):
        self.summary.update({
            "result": "Passed", "totalTestCount": 740, "passedTests": 739,
            "failedTests": 0, "skippedTests": 1, "expectedFailures": 0,
        })
        command = (
            "DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer "
            "xcodebuild -project MacPasteHistory.xcodeproj -scheme MacPasteHistory "
            "-destination platform=macOS,arch=arm64 test"
        )
        MODULE.verify_release_full_suite(
            self.summary, command, 740, 0, 1,
            skipped_test_ids={
                "FTSScalePerformanceTests/testRequestedScaleTier_meetsCorrectnessCapabilityJournalAndLatencyGates()"
            },
        )

    def test_release_full_suite_rejects_wrong_destination_and_declared_counts(self):
        self.summary.update({
            "result": "Passed", "totalTestCount": 740, "passedTests": 739,
            "failedTests": 0, "skippedTests": 1, "expectedFailures": 0,
        })
        for destination in ("platform=macOS", "platform=macOS,arch=x86_64"):
            command = f"xcodebuild -project MacPasteHistory.xcodeproj -scheme MacPasteHistory -destination {destination} test"
            with self.subTest(destination=destination), self.assertRaises(MODULE.HostEvidenceError):
                MODULE.verify_release_full_suite(self.summary, command, 740, 0, 1)
        correct_command = (
            "xcodebuild -project MacPasteHistory.xcodeproj -scheme MacPasteHistory "
            "-destination platform=macOS,arch=arm64 test"
        )
        for counts in ((739, 0, 1), (740, 1, 1), (740, 0, 0)):
            with self.subTest(counts=counts), self.assertRaises(MODULE.HostEvidenceError):
                MODULE.verify_release_full_suite(self.summary, correct_command, *counts)

    def test_readiness_calls_release_full_suite_verifier(self):
        readiness = MODULE_PATH.with_name("release-readiness-report.sh").read_text()
        evidence_block = readiness.split("verify_evidence_contract() {", 1)[1].split("\n}", 1)[0]
        self.assertIn("import importlib.util", evidence_block)
        self.assertIn("verify_release_full_suite(", evidence_block)
        self.assertIn('"test-results", "tests"', evidence_block)


if __name__ == "__main__":
    unittest.main()
