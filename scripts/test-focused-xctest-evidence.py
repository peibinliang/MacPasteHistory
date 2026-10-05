#!/usr/bin/env python3
"""Contracts for source-bound V1.1 focused XCTest evidence."""

import hashlib
import importlib.util
import json
import pathlib
import tempfile
import unittest
from unittest import mock


ROOT = pathlib.Path(__file__).resolve().parent.parent
MODULE_PATH = ROOT / "scripts/focused-xctest-evidence.py"
SPEC = importlib.util.spec_from_file_location("focused_xctest_evidence", MODULE_PATH)
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)


class FocusedXCTestEvidenceTests(unittest.TestCase):
    def setUp(self):
        self.commit = "a" * 40
        self.run_id = "focus-run-123"
        self.digest = "f" * 64
        self.selected = MODULE.FOCUSED_TEST_CLASSES
        self.identifiers = MODULE.load_pinned_test_ids()
        self.summary = {
            "result": "Passed", "totalTestCount": len(self.identifiers),
            "passedTests": len(self.identifiers), "failedTests": 0,
            "skippedTests": 0, "expectedFailures": 0,
            "devicesAndConfigurations": [{"device": {
                "platform": "macOS", "architecture": "arm64", "deviceId": "device-1",
            }}],
        }
        self.tree = {"testNodes": [{"nodeType": "Test Suite", "children": [
            {"nodeType": "Test Case", "nodeIdentifier": identifier, "result": "Passed"}
            for identifier in self.identifiers
        ]}]}

    def command(self, selectors=None, extra=()):
        selectors = self.selected if selectors is None else selectors
        arguments = [
            "DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer", "xcodebuild",
            "-project", "MacPasteHistory.xcodeproj", "-scheme", "MacPasteHistory",
            "-destination", "platform=macOS,arch=arm64",
            "-derivedDataPath", "/evidence/DerivedData",
            "-resultBundlePath", "/evidence/focused-suite.xcresult",
            f"MACPASTE_EVIDENCE_SOURCE_COMMIT={self.commit}",
            f"MACPASTE_EVIDENCE_RUN_ID={self.run_id}",
            f"MACPASTE_EVIDENCE_COLLECTOR_START_SHA256={self.digest}",
            *(f"-only-testing:MacPasteHistoryTests/{name}" for name in selectors),
            *extra, "test",
        ]
        return " ".join(arguments)

    def test_pinned_cohort_covers_four_features_cross_change_and_source_sentinel(self):
        selected = set(self.selected)
        self.assertEqual(len(selected), len(self.selected))
        self.assertEqual(len(self.identifiers), 212)
        self.assertEqual(len(set(self.identifiers)), 212)
        for name in (
            "MigrationManagerV5Tests", "PinnedSlotPasteIntegrationTests",
            "MigrationManagerV6Tests", "HistoryTagRepositoryTests", "SmartCollectionRepositoryTests",
            "PrivacyServiceTests", "UserDefaultsConfigTests", "ClipboardMonitorTests",
            "MigrationManagerV7Tests", "FTSIndexLifecycleTests", "SearchV2CancellationTests",
            "V11CrossChangeIntegrationTests", "FullXCTestEvidenceTests",
        ):
            with self.subTest(name=name):
                self.assertIn(name, selected)
                self.assertTrue((ROOT / "MacPasteHistoryTests" / f"{name}.swift").is_file())

    def test_exact_cohort_and_source_build_settings_are_required(self):
        MODULE.validate_focus_command(self.command(), self.commit, self.run_id, self.digest,
                                      pathlib.Path("/evidence/focused-suite.xcresult"))
        mutations = (
            self.command(self.selected[:-1]),
            self.command(self.selected + (self.selected[0],)),
            self.command(self.selected, ("-only-testing:MacPasteHistoryTests/UnapprovedTests",)),
            self.command(self.selected, ("-skip-testing:MacPasteHistoryTests/PrivacyServiceTests",)),
            self.command(self.selected, ("-skip-testing", "MacPasteHistoryTests/PrivacyServiceTests")),
            self.command(self.selected, ("-parallel-testing-enabled", "NO")),
            self.command(self.selected, ("FOO=bar",)),
            self.command(self.selected, (";", "true")),
            self.command().replace(f"MACPASTE_EVIDENCE_RUN_ID={self.run_id}", "MACPASTE_EVIDENCE_RUN_ID=other"),
            self.command().replace(f"MACPASTE_EVIDENCE_RUN_ID={self.run_id}",
                                   f"MACPASTE_EVIDENCE_RUN_ID={self.run_id} MACPASTE_EVIDENCE_RUN_ID=other"),
            self.command().replace("focused-suite.xcresult", "other.xcresult"),
        )
        for command in mutations:
            with self.subTest(command=command), self.assertRaises(MODULE.EvidenceError):
                MODULE.validate_focus_command(command, self.commit, self.run_id, self.digest,
                                              pathlib.Path("/evidence/focused-suite.xcresult"))

    def test_tree_requires_every_class_once_or_more_and_no_unselected_case(self):
        MODULE.validate_focused_result(self.summary, self.tree)
        children = self.tree["testNodes"][0]["children"]
        for changed in (
            {"testNodes": [{"nodeType": "Test Suite", "children": children[:-1]}]},
            {"testNodes": [{"nodeType": "Test Suite", "children": children + [{
                "nodeType": "Test Case", "nodeIdentifier": "UnapprovedTests/testExtra()", "result": "Passed",
            }]}]},
            {"testNodes": [{"nodeType": "Test Suite", "children": children[:-1] + [{
                **children[-1], "result": "Skipped",
            }]}]},
        ):
            with self.subTest(changed=changed), self.assertRaises(MODULE.EvidenceError):
                MODULE.validate_focused_result(self.summary, changed)

    def test_summary_rejects_failure_skip_expected_failure_and_count_drift(self):
        for change in (
            {"result": "Failed"}, {"failedTests": 1}, {"skippedTests": 1},
            {"expectedFailures": 1}, {"passedTests": len(self.identifiers) - 1},
            {"totalTestCount": len(self.identifiers) + 1},
        ):
            with self.subTest(change=change), self.assertRaises(MODULE.EvidenceError):
                MODULE.validate_focused_result({**self.summary, **change}, self.tree)

    def test_missing_one_method_is_rejected_even_when_all_classes_still_exist(self):
        children = self.tree["testNodes"][0]["children"][1:]
        self.assertIn(self.identifiers[0].split("/")[0],
                      {node["nodeIdentifier"].split("/")[0] for node in children})
        reduced_tree = {"testNodes": [{"nodeType": "Test Suite", "children": children}]}
        reduced_summary = {**self.summary, "totalTestCount": len(children), "passedTests": len(children)}
        with self.assertRaisesRegex(MODULE.EvidenceError, "pinned method"):
            MODULE.validate_focused_result(reduced_summary, reduced_tree)

    def test_pinned_snapshot_tampering_is_rejected(self):
        original = MODULE.PINNED_TEST_IDS_PATH.read_bytes()
        with tempfile.TemporaryDirectory() as temporary:
            snapshot = pathlib.Path(temporary).resolve() / "pinned.json"
            snapshot.write_bytes(original.replace(self.identifiers[0].encode(),
                                                  b"ClipboardMonitorTests/testTampered()", 1))
            with mock.patch.object(MODULE, "PINNED_TEST_IDS_PATH", snapshot):
                with self.assertRaisesRegex(MODULE.EvidenceError, "snapshot digest"):
                    MODULE.load_pinned_test_ids()

    def test_collector_start_receipt_binds_kind_candidate_run_and_cohort(self):
        receipt = MODULE.new_collector_start(self.commit, self.run_id, "b" * 32)
        MODULE.validate_collector_start(receipt, self.commit, self.run_id)
        for change in (
            {"kind": "full-xctest-collector-start"}, {"candidateCommit": "b" * 40},
            {"evidenceRunID": "other"}, {"testClasses": list(self.selected[:-1])},
            {"collectorNonce": "predictable"},
        ):
            with self.subTest(change=change), self.assertRaises(MODULE.EvidenceError):
                MODULE.validate_collector_start({**receipt, **change}, self.commit, self.run_id)

    def test_record_is_not_equivalent_to_full_xctest_evidence(self):
        attachment = {"collectorStartSha256": self.digest}
        raw = json.dumps(attachment).encode()
        record = MODULE.make_record(self.commit, self.run_id, self.command(),
                                    pathlib.Path("/evidence/focused-suite.xcresult"),
                                    "b" * 64, self.summary, raw)
        self.assertEqual(record["kind"], "focused-xctest")
        self.assertEqual(record["testClasses"], list(self.selected))
        self.assertEqual(record["sourceAttachmentSha256"], hashlib.sha256(raw).hexdigest())
        self.assertEqual(record["failureCount"], 0)
        self.assertEqual(record["skippedCount"], 0)

    def test_collector_start_is_random_and_produce_checks_clean_checkout_first(self):
        with tempfile.TemporaryDirectory() as first, tempfile.TemporaryDirectory() as second:
            with mock.patch.object(MODULE, "require_clean_source_checkout"):
                first_digest = MODULE.write_collector_start(pathlib.Path(first).resolve(),
                                                            self.commit, self.run_id)
                second_digest = MODULE.write_collector_start(pathlib.Path(second).resolve(),
                                                             self.commit, self.run_id)
            self.assertNotEqual(first_digest, second_digest)
        with mock.patch.object(MODULE, "require_clean_source_checkout",
                               side_effect=MODULE.EvidenceError("dirty source")) as guard:
            with self.assertRaisesRegex(MODULE.EvidenceError, "dirty source"):
                MODULE.produce_record(pathlib.Path("/missing"), self.commit, self.run_id)
            guard.assert_called_once_with(self.commit)

    def test_collector_script_uses_exact_selectors_and_source_attestation(self):
        source = (ROOT / "scripts/collect-focused-xctest-evidence.sh").read_text()
        for required in (
            "status --porcelain", "rev-parse HEAD", "-only-testing:",
            "SELECTOR_COUNT", "validate-command",
            "MACPASTE_FULL_XCTEST_CANDIDATE_COMMIT", "MACPASTE_FULL_XCTEST_EVIDENCE_RUN_ID",
            "MACPASTE_FULL_XCTEST_COLLECTOR_START_SHA256", "MACPASTE_EVIDENCE_SOURCE_COMMIT",
            "focused-xctest-evidence.py", " produce ", " verify ",
        ):
            with self.subTest(required=required):
                self.assertIn(required, source)


if __name__ == "__main__":
    unittest.main()
