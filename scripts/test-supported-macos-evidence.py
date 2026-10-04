#!/usr/bin/env python3
"""Synthetic contracts for the supported-macOS evidence producer."""

import hashlib
import importlib.util
import pathlib
import tempfile
import unittest


MODULE_PATH = pathlib.Path(__file__).with_name("supported-macos-evidence.py")
SPEC = importlib.util.spec_from_file_location("supported_macos_evidence", MODULE_PATH)
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)


class SupportedMacOSEvidenceTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="supported-macos-producer-")
        self.addCleanup(self.temporary.cleanup)
        self.raw = b"ProductName:\tmacOS\nProductVersion:\t14.8.7\nBuildVersion:\t23J520\n"
        self.raw_path = pathlib.Path(self.temporary.name).resolve() / "sw-vers.txt"
        self.raw_path.write_bytes(self.raw)
        self.commit = "a" * 40
        self.run_id = "run-123-macos-14"
        self.summary = {
            "result": "Passed", "totalTestCount": 740, "passedTests": 739,
            "failedTests": 0, "skippedTests": 1, "expectedFailures": 0,
            "devicesAndConfigurations": [{"device": {
                "architecture": "arm64", "deviceId": "device-14",
                "osBuildNumber": "23J520", "osVersion": "14.8.7", "platform": "macOS",
            }}],
        }
        self.attachment = {
            "schemaVersion": 1,
            "candidateCommit": self.commit,
            "evidenceRunID": self.run_id,
            "runner": "macos-14",
            "hostname": "synthetic-host-14",
            "architecture": "arm64",
            "swVersOutput": self.raw.decode("utf-8"),
            "swVersOutputSha256": hashlib.sha256(self.raw).hexdigest(),
        }
        self.manifest = {
            "testIdentifier": MODULE.TEST_IDENTIFIER,
            "attachments": [{
                "deviceId": "device-14", "isAssociatedWithFailure": False,
                "suggestedHumanReadableName": "Supported macOS host evidence_0_fixture.json",
                "exportedFileName": "fixture.json",
            }],
        }

    def validate(self):
        MODULE.validate_host_attachment(
            self.attachment, self.manifest, self.summary, self.raw_path,
            self.commit, self.run_id, "macos-14",
        )

    def test_matching_retained_attachment_passes(self):
        self.validate()

    def test_changed_raw_output_fails(self):
        self.raw_path.write_bytes(self.raw + b"extra\n")
        with self.assertRaises(MODULE.EvidenceError):
            self.validate()

    def test_wrong_candidate_commit_fails(self):
        self.attachment["candidateCommit"] = "b" * 40
        with self.assertRaises(MODULE.EvidenceError):
            self.validate()

    def test_wrong_run_id_fails(self):
        self.attachment["evidenceRunID"] = "another-run"
        with self.assertRaises(MODULE.EvidenceError):
            self.validate()

    def test_other_device_attachment_fails(self):
        self.manifest["attachments"][0]["deviceId"] = "other-device"
        with self.assertRaises(MODULE.EvidenceError):
            self.validate()

    def test_failed_test_attachment_fails(self):
        self.manifest["attachments"][0]["isAssociatedWithFailure"] = True
        with self.assertRaises(MODULE.EvidenceError):
            self.validate()

    def test_merge_orders_14_then_15_and_rejects_duplicate_run(self):
        run14 = {"macOS": "14", "candidateCommit": self.commit, "evidenceRunID": "run-14"}
        run15 = {"macOS": "15", "candidateCommit": self.commit, "evidenceRunID": "run-15"}
        merged = MODULE.merge_records(run15, run14, self.commit)
        self.assertEqual([run["macOS"] for run in merged["runs"]], ["14", "15"])
        self.assertEqual(merged["kind"], "supported-macos")
        run15["evidenceRunID"] = "run-14"
        with self.assertRaises(MODULE.EvidenceError):
            MODULE.merge_records(run14, run15, self.commit)

    def test_xctest_source_retains_host_attachment(self):
        source = MODULE_PATH.parent.parent / "MacPasteHistoryTests" / "SupportedMacOSEvidenceTests.swift"
        content = source.read_text()
        for required in (
            "testSupportedMacOSEvidence_isBoundToHostAndCandidate",
            "MACPASTE_SUPPORTED_MACOS_CANDIDATE_COMMIT",
            "MACPASTE_SUPPORTED_MACOS_EVIDENCE_RUN_ID",
            "MACPASTE_SUPPORTED_MACOS_SW_VERS_OUTPUT",
            "XCTAttachment", ".keepAlways", "Supported macOS host evidence",
        ):
            with self.subTest(required=required):
                self.assertIn(required, content)


if __name__ == "__main__":
    unittest.main()
