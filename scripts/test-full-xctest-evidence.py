#!/usr/bin/env python3
"""Contracts for source-bound complete XCTest release evidence."""

import importlib.util
import pathlib
import unittest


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
            "schemaVersion": 1, "candidateCommit": self.commit,
            "sourceCommit": self.commit, "evidenceRunID": self.run_id,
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
        ):
            with self.subTest(required=required):
                self.assertIn(required, source)

    def test_readiness_delegates_to_source_bound_verifier(self):
        readiness = (ROOT / "scripts/release-readiness-report.sh").read_text()
        block = readiness.split("verify_full_xctest_evidence() {", 1)[1].split("\n}", 1)[0]
        self.assertIn('scripts/full-xctest-evidence.py" verify "$1" "$candidate_commit"', block)


if __name__ == "__main__":
    unittest.main()
