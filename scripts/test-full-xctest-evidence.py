#!/usr/bin/env python3
"""Contracts for source-bound complete XCTest release evidence."""

import importlib.util
import json
import pathlib
import tempfile
import unittest
from unittest import mock


ROOT = pathlib.Path(__file__).resolve().parent.parent
MODULE_PATH = ROOT / "scripts/full-xctest-evidence.py"
SPEC = importlib.util.spec_from_file_location("full_xctest_evidence", MODULE_PATH)
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)


class FullXCTestEvidenceTests(unittest.TestCase):
    def setUp(self):
        self.commit = "a" * 40
        self.run_id = "run-123"
        self.summary = {
            "result": "Passed", "totalTestCount": 742, "passedTests": 740,
            "failedTests": 0, "skippedTests": 2, "expectedFailures": 0,
            "devicesAndConfigurations": [{"device": {
                "platform": "macOS", "architecture": "arm64", "deviceId": "device-1",
            }}],
        }
        self.attachment = {
            "schemaVersion": 2, "candidateCommit": self.commit,
            "sourceCommit": self.commit, "collectorStartSha256": "f" * 64,
            "evidenceRunID": self.run_id,
        }
        self.manifest_row = {
            "testIdentifier": MODULE.TEST_IDENTIFIER,
            "attachments": [{
                "deviceId": "device-1", "isAssociatedWithFailure": False,
                "suggestedHumanReadableName": "Full XCTest source evidence_0_fixture.json",
                "exportedFileName": "fixture.json",
            }],
        }

    def test_matching_source_attachment_passes(self):
        MODULE.validate_source_attachment(
            self.attachment, self.manifest_row, self.summary, self.commit, self.run_id,
        )

    def test_stale_result_cannot_be_relabelled_as_new_candidate(self):
        with self.assertRaises(MODULE.EvidenceError):
            MODULE.validate_source_attachment(
                self.attachment, self.manifest_row, self.summary, "b" * 40, self.run_id,
            )

    def test_run_id_and_embedded_source_must_match(self):
        for key, value in (("evidenceRunID", "other-run"), ("sourceCommit", "b" * 40)):
            changed = dict(self.attachment)
            changed[key] = value
            with self.subTest(key=key), self.assertRaises(MODULE.EvidenceError):
                MODULE.validate_source_attachment(
                    changed, self.manifest_row, self.summary, self.commit, self.run_id,
                )

    def test_attested_collector_start_digest_is_required(self):
        for changed in (
            {key: value for key, value in self.attachment.items() if key != "collectorStartSha256"},
            {**self.attachment, "collectorStartSha256": "not-a-digest"},
            {**self.attachment, "schemaVersion": 1},
        ):
            with self.subTest(attachment=changed), self.assertRaises(MODULE.EvidenceError):
                MODULE.validate_source_attachment(
                    changed, self.manifest_row, self.summary, self.commit, self.run_id,
                )

    def test_wrong_test_or_device_and_failure_attachment_are_rejected(self):
        for mutation in (
            {"testIdentifier": "OtherTests/testOther()"},
            {"attachments": [{**self.manifest_row["attachments"][0], "deviceId": "device-2"}]},
            {"attachments": [{**self.manifest_row["attachments"][0], "isAssociatedWithFailure": True}]},
        ):
            row = {**self.manifest_row, **mutation}
            with self.subTest(mutation=mutation), self.assertRaises(MODULE.EvidenceError):
                MODULE.validate_source_attachment(
                    self.attachment, row, self.summary, self.commit, self.run_id,
                )

    def test_evidence_test_must_pass_once_in_result_tree(self):
        case = {"nodeType": "Test Case", "nodeIdentifier": MODULE.TEST_IDENTIFIER, "result": "Passed"}
        MODULE.validate_evidence_test_tree({"testNodes": [{"children": [case]}]})
        for cases in ([], [case, case], [{**case, "result": "Skipped"}]):
            with self.subTest(cases=cases), self.assertRaises(MODULE.EvidenceError):
                MODULE.validate_evidence_test_tree({"testNodes": [{"children": cases}]})

    def test_xctest_producer_retains_source_attachment(self):
        source = (ROOT / "MacPasteHistoryTests/FullXCTestEvidenceTests.swift").read_text()
        for required in (
            "testFullXCTestEvidence_isBoundToSourceCommitAndRunID",
            "MACPASTE_FULL_XCTEST_CANDIDATE_COMMIT",
            "MACPASTE_FULL_XCTEST_EVIDENCE_RUN_ID",
            "MPCandidateSourceCommit", "MPEvidenceRunID",
            "XCTAttachment", ".keepAlways", "Full XCTest source evidence",
            "MACPASTE_FULL_XCTEST_COLLECTOR_START_SHA256", "MPEvidenceCollectorStartSHA256",
            "collectorStartSha256",
        ):
            with self.subTest(required=required):
                self.assertIn(required, source)

    def test_readiness_delegates_to_source_bound_verifier(self):
        readiness = (ROOT / "scripts/release-readiness-report.sh").read_text()
        block = readiness.split("verify_full_xctest_evidence() {", 1)[1].split("\n}", 1)[0]
        self.assertIn('scripts/full-xctest-evidence.py" verify "$1" "$candidate_commit"', block)

    def test_producer_record_uses_result_summary_and_exported_attachment(self):
        command = (
            "xcodebuild -project MacPasteHistory.xcodeproj -scheme MacPasteHistory "
            "-destination platform=macOS,arch=arm64 "
            f"MACPASTE_EVIDENCE_SOURCE_COMMIT={self.commit} "
            f"MACPASTE_EVIDENCE_RUN_ID={self.run_id} "
            f"MACPASTE_EVIDENCE_COLLECTOR_START_SHA256={'f' * 64} test"
        )
        attachment_bytes = json.dumps(self.attachment).encode()
        record = MODULE.make_record(
            self.commit, self.run_id, command, "/absolute/full-suite.xcresult",
            "f" * 64, self.summary, attachment_bytes,
        )
        self.assertEqual(record["candidateCommit"], self.commit)
        self.assertEqual(record["evidenceRunID"], self.run_id)
        self.assertEqual(record["testCount"], 742)
        self.assertEqual(record["skippedCount"], 2)
        self.assertEqual(record["sourceAttachmentSha256"],
                         __import__("hashlib").sha256(attachment_bytes).hexdigest())
        self.assertEqual(record["collectorStartSha256"], "f" * 64)

    def test_producer_rejects_dirty_or_changed_checkout(self):
        collector = (ROOT / "scripts/collect-full-xctest-evidence.sh").read_text()
        for required in (
            "git -C", "status --porcelain", "rev-parse HEAD",
            "MACPASTE_FULL_XCTEST_CANDIDATE_COMMIT", "MACPASTE_FULL_XCTEST_EVIDENCE_RUN_ID",
            "MACPASTE_EVIDENCE_SOURCE_COMMIT", "MACPASTE_EVIDENCE_RUN_ID",
            "full-xctest-evidence.py", "produce", "verify",
        ):
            with self.subTest(required=required):
                self.assertIn(required, collector)

    def test_collector_start_receipt_must_match_candidate_run_and_command(self):
        receipt = {
            "schemaVersion": 1, "kind": "full-xctest-collector-start",
            "candidateCommit": self.commit, "evidenceRunID": self.run_id,
            "command": "xcodebuild test", "sourceRoot": str(ROOT),
            "collectorNonce": "a" * 32,
        }
        with mock.patch.object(MODULE, "require_clean_source_checkout"):
            MODULE.validate_collector_start(receipt, self.commit, self.run_id,
                                            "xcodebuild test")
        for mutation in (
            {**receipt, "candidateCommit": "b" * 40},
            {**receipt, "evidenceRunID": "other"},
            {**receipt, "command": "xcodebuild -only-testing:One test"},
            {key: value for key, value in receipt.items() if key != "collectorNonce"},
            {**receipt, "collectorNonce": "predictable"},
        ):
            with self.subTest(mutation=mutation), self.assertRaises(MODULE.EvidenceError):
                MODULE.validate_collector_start(mutation, self.commit, self.run_id,
                                                "xcodebuild test")

    def test_standalone_produce_without_collector_start_is_rejected_first(self):
        with tempfile.TemporaryDirectory() as temporary:
            with mock.patch.object(MODULE, "require_clean_source_checkout"):
                with self.assertRaisesRegex(MODULE.EvidenceError, "collector start"):
                    MODULE.produce_record(pathlib.Path(temporary).resolve(), self.commit, self.run_id)

    def test_collector_start_has_unpredictable_per_run_nonce(self):
        with tempfile.TemporaryDirectory() as first, tempfile.TemporaryDirectory() as second:
            with mock.patch.object(MODULE, "require_clean_source_checkout"):
                first_digest = MODULE.write_collector_start(pathlib.Path(first).resolve(),
                                                            self.commit, self.run_id)
                second_digest = MODULE.write_collector_start(pathlib.Path(second).resolve(),
                                                             self.commit, self.run_id)
            self.assertNotEqual(first_digest, second_digest)

    def test_direct_producer_rejects_dirty_or_wrong_checkout_before_result_read(self):
        with mock.patch.object(MODULE, "require_clean_source_checkout", create=True) as guard:
            guard.side_effect = MODULE.EvidenceError("source checkout is not clean candidate")
            with self.assertRaisesRegex(MODULE.EvidenceError, "not clean candidate"):
                MODULE.produce_record(pathlib.Path("/missing-evidence"), self.commit, self.run_id)
            guard.assert_called_once_with(self.commit)

    def test_source_checkout_guard_checks_head_and_tracked_or_untracked_changes(self):
        for head, changes, accepted in (
            (self.commit + "\n", "", True),
            ("b" * 40 + "\n", "", False),
            (self.commit + "\n", " M Sources.swift\n", False),
            (self.commit + "\n", "?? unexpected.swift\n", False),
        ):
            with self.subTest(head=head.strip(), changes=changes):
                with mock.patch.object(MODULE.subprocess, "check_output",
                                       side_effect=[head, changes]) as command:
                    if accepted:
                        MODULE.require_clean_source_checkout(self.commit)
                    else:
                        with self.assertRaises(MODULE.EvidenceError):
                            MODULE.require_clean_source_checkout(self.commit)
                    self.assertIn("--untracked-files=all", command.call_args_list[1].args[0])

    def test_exported_attachment_rejects_empty_manifest_without_crashing(self):
        with mock.patch.object(MODULE, "command_json", return_value=[]):
            with self.assertRaises(MODULE.EvidenceError):
                MODULE.validate_export_manifest([], self.summary, self.commit, self.run_id)


if __name__ == "__main__":
    unittest.main()
