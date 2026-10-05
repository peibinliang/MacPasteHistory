#!/usr/bin/env python3
"""Regression tests for independently verified V1.1 build evidence."""

import importlib.util
import json
import pathlib
import plistlib
import shutil
import tempfile
import unittest
from unittest import mock


SOURCE = pathlib.Path(__file__).with_name("build-evidence.py")
SPEC = importlib.util.spec_from_file_location("build_evidence", SOURCE)
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)
COMMIT = "a" * 40
RUN_ID = "fixture-run-01"


class BuildEvidenceTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="build-evidence-test-")
        self.addCleanup(self.temporary.cleanup)
        self.directory = pathlib.Path(self.temporary.name).resolve() / "evidence"
        self.directory.mkdir()
        self.result = self.directory / "build.xcresult"
        self.result.mkdir()
        (self.result / "Info.plist").write_bytes(b"retained result fixture")
        self.app = self.directory / "app" / "粘易.app"
        (self.app / "Contents" / "MacOS").mkdir(parents=True)
        info = {"CFBundleIdentifier": "com.peibin.MacPasteHistory",
                "CFBundleShortVersionString": "1.1.0", "CFBundleVersion": "8",
                "CFBundlePackageType": "APPL", "CFBundleExecutable": "粘易",
                "MPCandidateSourceCommit": COMMIT, "MPEvidenceRunID": RUN_ID}
        (self.app / "Contents" / "Info.plist").write_bytes(plistlib.dumps(info))
        (self.app / "Contents" / "MacOS" / "粘易").write_bytes(b"binary fixture")

    def fixture(self, kind="debug-build"):
        receipt_digest = MODULE.write_collector_start(self.directory, COMMIT, RUN_ID, kind)
        info_path = self.app / "Contents" / "Info.plist"
        info = plistlib.loads(info_path.read_bytes())
        info["MPEvidenceCollectorStartSHA256"] = receipt_digest
        info_path.write_bytes(plistlib.dumps(info))
        command = MODULE.build_command(self.directory, COMMIT, RUN_ID, kind, receipt_digest)
        (self.directory / "command.txt").write_text(command + "\n", encoding="utf-8")
        self.patch_inspection(kind)
        record = MODULE.inspect_build(self.directory, COMMIT, RUN_ID, kind)
        (self.directory / "build-evidence.json").write_text(json.dumps(record), encoding="utf-8")
        return record

    def patch_inspection(self, kind):
        self.addCleanup(mock.patch.stopall)
        mock.patch.object(MODULE, "read_xcresult_build", return_value={
            "actionTitle": 'Build "MacPasteHistory"', "status": "succeeded",
            "errorCount": 0, "errors": [], "destination": {"platform": "macOS",
                "architecture": "arm64" if kind == "debug-build" else "x86_64"},
        }).start()
        mock.patch.object(MODULE, "read_app_architectures", return_value=(
            ["arm64"] if kind == "debug-build" else ["arm64", "x86_64"])).start()

    def test_debug_build_verifies_retained_result_app_and_source(self):
        self.fixture()
        MODULE.verify_record(self.directory / "build-evidence.json", COMMIT, "debug-build")

    def test_universal_release_build_verifies_both_architectures(self):
        self.fixture("universal-release-build")
        MODULE.verify_record(self.directory / "build-evidence.json", COMMIT,
                             "universal-release-build")

    def test_old_hand_written_generic_json_is_rejected(self):
        self.fixture()
        old = {"schemaVersion": 1, "kind": "debug-build", "candidateCommit": COMMIT,
               "status": "PASS", "configuration": "Debug", "exitCode": 0,
               "app": str(self.app), "architectures": ["arm64"]}
        (self.directory / "build-evidence.json").write_text(json.dumps(old))
        with self.assertRaises(MODULE.EvidenceError):
            MODULE.verify_record(self.directory / "build-evidence.json", COMMIT, "debug-build")

    def test_mismatched_candidate_or_kind_is_rejected(self):
        self.fixture()
        path = self.directory / "build-evidence.json"
        with self.assertRaises(MODULE.EvidenceError):
            MODULE.verify_record(path, "c" * 40, "debug-build")
        with self.assertRaises(MODULE.EvidenceError):
            MODULE.verify_record(path, COMMIT, "universal-release-build")

    def test_altered_app_or_result_tree_is_rejected(self):
        self.fixture()
        path = self.directory / "build-evidence.json"
        (self.app / "Contents" / "MacOS" / "粘易").write_bytes(b"tampered binary")
        with self.assertRaises(MODULE.EvidenceError):
            MODULE.verify_record(path, COMMIT, "debug-build")
        (self.app / "Contents" / "MacOS" / "粘易").write_bytes(b"binary fixture")
        (self.result / "Info.plist").write_bytes(b"tampered result")
        with self.assertRaises(MODULE.EvidenceError):
            MODULE.verify_record(path, COMMIT, "debug-build")

    def test_recomputed_json_does_not_hide_wrong_embedded_run(self):
        self.fixture()
        path = self.directory / "build-evidence.json"
        info_path = self.app / "Contents" / "Info.plist"
        info = plistlib.loads(info_path.read_bytes())
        info["MPEvidenceRunID"] = "forged-run"
        info_path.write_bytes(plistlib.dumps(info))
        record = json.loads(path.read_text())
        record["appTreeSha256"] = MODULE.tree_digest(self.app)
        path.write_text(json.dumps(record))
        with self.assertRaises(MODULE.EvidenceError):
            MODULE.verify_record(path, COMMIT, "debug-build")

    def test_failed_xcresult_is_rejected(self):
        self.fixture()
        path = self.directory / "build-evidence.json"
        MODULE.read_xcresult_build.return_value["status"] = "failed"
        with self.assertRaises(MODULE.EvidenceError):
            MODULE.verify_record(path, COMMIT, "debug-build")

    def test_missing_or_mismatched_command_is_rejected(self):
        self.fixture()
        path = self.directory / "build-evidence.json"
        command_path = self.directory / "command.txt"
        command_path.write_text(command_path.read_text().replace("-configuration Debug", "-configuration Release"))
        with self.assertRaises(MODULE.EvidenceError):
            MODULE.verify_record(path, COMMIT, "debug-build")

    def test_mismatched_architecture_is_rejected(self):
        self.fixture("universal-release-build")
        MODULE.read_app_architectures.return_value = ["arm64"]
        with self.assertRaises(MODULE.EvidenceError):
            MODULE.verify_record(self.directory / "build-evidence.json", COMMIT,
                                 "universal-release-build")

    def test_missing_collector_start_receipt_is_rejected(self):
        self.fixture()
        (self.directory / "collector-start.json").unlink()
        with self.assertRaises(MODULE.EvidenceError):
            MODULE.verify_record(self.directory / "build-evidence.json", COMMIT, "debug-build")

    def test_collect_runs_build_and_retains_source_bound_app(self):
        self.patch_inspection("debug-build")
        output = self.directory.parent / "collected"
        original_run = MODULE.subprocess.run
        observed_commands = []

        def fake_run(arguments, **kwargs):
            if arguments and arguments[0] == "xcodebuild":
                observed_commands.append(arguments)
                receipt = json.loads((output / "collector-start.json").read_text())
                built = output / "DerivedData" / "Build" / "Products" / "Debug" / "粘易.app"
                shutil.copytree(self.app, built)
                info_path = built / "Contents" / "Info.plist"
                info = plistlib.loads(info_path.read_bytes())
                info["MPEvidenceRunID"] = receipt["evidenceRunID"]
                info["MPEvidenceCollectorStartSHA256"] = MODULE.file_digest(
                    output / "collector-start.json")
                info_path.write_bytes(plistlib.dumps(info))
                (output / "build.xcresult").mkdir()
                (output / "build.xcresult" / "Info.plist").write_bytes(b"real build fixture")
                return mock.Mock(returncode=0)
            return original_run(arguments, **kwargs)

        with mock.patch.object(MODULE, "check_checkout") as checkout, \
             mock.patch.object(MODULE.subprocess, "run", side_effect=fake_run):
            record_path = MODULE.collect(output, COMMIT, "debug-build")
            MODULE.verify_record(record_path, COMMIT, "debug-build")
        self.assertEqual(len(observed_commands), 1)
        self.assertIn("ARCHS=arm64", observed_commands[0])
        self.assertEqual(checkout.call_count, 3)


if __name__ == "__main__":
    unittest.main()
