#!/usr/bin/env python3
"""Contract tests for attestation derived from a retained XCTest attachment."""

import json
import pathlib
import plistlib
import subprocess
import sys
import tempfile
import unittest


SCRIPT = pathlib.Path(__file__).with_name("v1-1-cleanup-attestation.py")
COMMIT = "0123456789abcdef0123456789abcdef01234567"
RUN = "11111111-2222-3333-4444-555555555555"
TEST_ID = "V11CleanupOwnershipEvidenceTests/testUpgradeEvidenceCleanupRace_rejectsReplacementStage()"


class CleanupAttestationTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="macpaste-cleanup-attestation-", dir="/private/tmp")
        self.addCleanup(self.temporary.cleanup)
        self.root = pathlib.Path(self.temporary.name)
        self.attachment = self.root / "cleanup-race.plist"
        self.xcresult = self.root / "focused-upgrade-tests.xcresult"
        self.xcresult.mkdir()
        (self.xcresult / "Info.plist").write_text("synthetic-xcresult", encoding="utf-8")
        self.attestation = self.root / "cleanup-ownership-attestation.json"
        self.fields = {
            "testIdentifier": TEST_ID,
            "candidateCommit": COMMIT,
            "evidenceRunID": RUN,
            "owner": "V11CleanupOwnershipEvidenceTests",
            "stagePath": "/private/tmp/macpaste-cleanup-test/stage",
            "stageDevice": 42,
            "createdInode": 1234,
            "removedOnlyOwnedPath": True,
            "replacementRejected": True,
            "replacementFixtureSha256": "a" * 64,
        }
        self.write_attachment()

    def write_attachment(self):
        self.attachment.write_bytes(plistlib.dumps(self.fields))

    def run_tool(self, *arguments):
        return subprocess.run(
            [sys.executable, str(SCRIPT), *map(str, arguments)],
            capture_output=True,
            text=True,
            check=False,
        )

    def produce(self):
        return self.run_tool("produce", self.attachment, self.xcresult, self.attestation)

    def verify(self, commit=COMMIT, run=RUN):
        return self.run_tool("verify", self.attachment, self.xcresult, self.attestation, commit, run)

    def test_retained_attachment_produces_and_verifies_canonical_attestation(self):
        produced = self.produce()
        self.assertEqual(produced.returncode, 0, produced.stderr)
        verified = self.verify()
        self.assertEqual(verified.returncode, 0, verified.stderr)
        value = json.loads(self.attestation.read_text(encoding="utf-8"))
        self.assertEqual(value["schemaVersion"], 2)
        self.assertEqual(value["attachment"], self.xcresult.name)
        self.assertEqual(value["stageDevice"], self.fields["stageDevice"])
        self.assertNotIn("producerMarkerSha256", value)

    def test_rehashed_hand_written_attestation_is_rejected(self):
        self.assertEqual(self.produce().returncode, 0)
        value = json.loads(self.attestation.read_text(encoding="utf-8"))
        value["createdInode"] += 1
        self.attestation.write_text(json.dumps(value, sort_keys=True) + "\n", encoding="utf-8")
        self.assertNotEqual(self.verify().returncode, 0)

    def test_wrong_candidate_and_run_are_rejected(self):
        self.assertEqual(self.produce().returncode, 0)
        self.assertNotEqual(self.verify(commit="f" * 40).returncode, 0)
        self.assertNotEqual(self.verify(run="other-run").returncode, 0)

    def test_wrong_test_identifier_and_unexpected_plist_key_are_rejected(self):
        self.fields["testIdentifier"] = "UnrelatedTests/testSomething()"
        self.write_attachment()
        self.assertNotEqual(self.produce().returncode, 0)
        self.fields["testIdentifier"] = TEST_ID
        self.fields["selfReportedPass"] = True
        self.write_attachment()
        self.assertNotEqual(self.produce().returncode, 0)

    def test_invalid_path_and_fixture_digest_are_rejected(self):
        self.fields["stagePath"] = "/Users/example/Desktop/stage"
        self.write_attachment()
        self.assertNotEqual(self.produce().returncode, 0)
        self.fields["stagePath"] = "/private/tmp/macpaste-cleanup-test/stage"
        self.fields["replacementFixtureSha256"] = "not-a-digest"
        self.write_attachment()
        self.assertNotEqual(self.produce().returncode, 0)

    def test_app_container_temporary_path_is_accepted(self):
        self.fields["stagePath"] = "/Users/tester/Library/Containers/com.peibin.MacPasteHistory/Data/tmp/macpaste-cleanup-race/.macpastehistory-v11-evidence.stage"
        self.write_attachment()
        self.assertEqual(self.produce().returncode, 0)
        self.assertEqual(self.verify().returncode, 0)

    def test_xcresult_symlink_is_rejected(self):
        alias = self.root / "alias.xcresult"
        alias.symlink_to(self.xcresult, target_is_directory=True)
        self.assertNotEqual(self.run_tool("produce", self.attachment, alias, self.attestation).returncode, 0)


if __name__ == "__main__":
    unittest.main()
