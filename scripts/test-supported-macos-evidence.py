#!/usr/bin/env python3
"""Synthetic contracts for the supported-macOS evidence producer."""

import hashlib
import importlib.util
import json
import pathlib
import plistlib
import stat
import subprocess
import tempfile
import unittest
import zipfile
from unittest import mock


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
            "sourceCommit": self.commit,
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

    def test_wrong_or_missing_source_commit_fails(self):
        self.attachment["sourceCommit"] = "b" * 40
        with self.assertRaises(MODULE.EvidenceError):
            self.validate()
        del self.attachment["sourceCommit"]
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

    def test_readiness_reverifies_producer_evidence(self):
        readiness = MODULE_PATH.with_name("release-readiness-report.sh").read_text()
        self.assertIn(
            '/usr/bin/python3 "$REPO_ROOT/scripts/supported-macos-evidence.py" verify "$1" "$candidate_commit"',
            readiness,
        )


class SupportedMacOSEvidencePipelineTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="supported-macos-pipeline-")
        self.addCleanup(self.temporary.cleanup)
        self.actual_check_checkout = MODULE.check_checkout
        checkout = mock.patch.object(MODULE, "check_checkout")
        checkout.start()
        self.addCleanup(checkout.stop)
        self.root = pathlib.Path(self.temporary.name).resolve()
        self.commit = "a" * 40
        self.run_dirs = {}
        for major, build in (("14", "23J520"), ("15", "24G210")):
            run_dir = self.root / f"run-{major}"
            run_dir.mkdir()
            raw = (f"ProductName:\tmacOS\nProductVersion:\t{major}.8.7\n"
                   f"BuildVersion:\t{build}\n").encode()
            (run_dir / "sw-vers.txt").write_bytes(raw)
            (run_dir / "tests.xcresult").mkdir()
            (run_dir / "tests.xcresult" / "Info.plist").write_bytes(b"xcresult fixture")
            command = (f"xcodebuild MACPASTE_EVIDENCE_SOURCE_COMMIT={self.commit} "
                       f"MACPASTE_EVIDENCE_RUN_ID=run-id-{major} "
                       "-project MacPasteHistory.xcodeproj -scheme MacPasteHistory "
                       "-destination 'platform=macOS,arch=arm64' "
                       f"-resultBundlePath {run_dir / 'tests.xcresult'} test\n")
            (run_dir / "command.txt").write_text(command)
            for configuration in ("Debug", "Release"):
                stem = configuration.lower()
                (run_dir / f"{stem}.xcresult").mkdir()
                (run_dir / f"{stem}.xcresult" / "Info.plist").write_bytes(
                    f"{configuration} build fixture".encode())
                (run_dir / f"{stem}-command.txt").write_text(
                    "xcodebuild -project MacPasteHistory.xcodeproj -scheme MacPasteHistory "
                    "-destination 'platform=macOS,arch=arm64' "
                    f"-configuration {configuration} "
                    f"-resultBundlePath {run_dir / (stem + '.xcresult')} "
                    f"MACPASTE_EVIDENCE_SOURCE_COMMIT={self.commit} "
                    f"MACPASTE_EVIDENCE_RUN_ID=run-id-{major} build\n")
                self.write_app_archive(run_dir / f"{stem}-app.zip", self.commit,
                                       f"run-id-{major}")
            self.run_dirs[major] = run_dir

    def write_app_archive(self, path, commit, run_id, bundle_id="com.peibin.MacPasteHistory",
                          version="1.1.0", build="9", include_info=True):
        info = {"MPCandidateSourceCommit": commit, "MPEvidenceRunID": run_id,
                "CFBundleIdentifier": bundle_id,
                "CFBundleShortVersionString": version, "CFBundleVersion": build,
                "CFBundlePackageType": "APPL", "CFBundleExecutable": "粘易"}
        with zipfile.ZipFile(path, "w") as archive:
            archive.writestr("MacPasteHistory.app/", b"")
            if include_info:
                archive.writestr("MacPasteHistory.app/Contents/Info.plist", plistlib.dumps(info))
            archive.writestr("MacPasteHistory.app/Contents/MacOS/粘易", b"binary fixture")

    def fake_xcresult(self, arguments, output_path=None):
        result_path = pathlib.Path(arguments[arguments.index("--path") + 1])
        major = result_path.parent.name.split("-")[-1]
        run_id = f"run-id-{major}"
        build = "23J520" if major == "14" else "24G210"
        raw = (result_path.parent / "sw-vers.txt").read_bytes()
        if arguments[:2] == ["get", "build-results"]:
            return {"actionTitle": 'Build "MacPasteHistory"', "status": "succeeded",
                    "errorCount": 0, "errors": [],
                    "destination": {"architecture": "arm64", "platform": "macOS",
                                    "osVersion": f"{major}.8.7", "osBuildNumber": build,
                                    "deviceId": f"device-{major}"}}
        if arguments[:3] == ["get", "test-results", "summary"]:
            return {"result": "Passed", "totalTestCount": 740, "passedTests": 739,
                    "failedTests": 0, "skippedTests": 1, "expectedFailures": 0,
                    "devicesAndConfigurations": [{"device": {"architecture": "arm64",
                        "deviceId": f"device-{major}", "osBuildNumber": build,
                        "osVersion": f"{major}.8.7", "platform": "macOS"}}]}
        if arguments[:3] == ["get", "test-results", "tests"]:
            return {"testNodes": [{"nodeType": "Unit test bundle", "name": "MacPasteHistoryTests",
                     "children": [{"nodeType": "Test Case", "nodeIdentifier": MODULE.TEST_IDENTIFIER,
                                   "result": "Passed"}]}]}
        if arguments[:2] == ["export", "attachments"]:
            output_path.mkdir()
            attachment = {"schemaVersion": 1, "candidateCommit": self.commit,
                          "sourceCommit": self.commit,
                          "evidenceRunID": run_id, "runner": f"macos-{major}",
                          "hostname": f"synthetic-host-{major}", "architecture": "arm64",
                          "swVersOutput": raw.decode(),
                          "swVersOutputSha256": hashlib.sha256(raw).hexdigest()}
            (output_path / "fixture.json").write_text(json.dumps(attachment))
            manifest = [{"testIdentifier": MODULE.TEST_IDENTIFIER, "attachments": [{
                "deviceId": f"device-{major}", "isAssociatedWithFailure": False,
                "suggestedHumanReadableName": "Supported macOS host evidence_0_fixture.json",
                "exportedFileName": "fixture.json"}]}]
            (output_path / "manifest.json").write_text(json.dumps(manifest))
            return None
        raise AssertionError(arguments)

    def produce(self, major):
        run_dir = self.run_dirs[major]
        return MODULE.produce_run(run_dir, self.commit, f"run-id-{major}",
                                  f"macos-{major}", run_dir / "command.txt")

    def inspect(self, major):
        run_dir = self.run_dirs[major]
        return MODULE.inspect_result(run_dir, self.commit, f"run-id-{major}",
                                     f"macos-{major}", run_dir / "command.txt")

    def test_produce_merge_and_verify_reexport_original_attachment(self):
        with mock.patch.object(MODULE, "run_xcresult", side_effect=self.fake_xcresult) as caller:
            for major in ("14", "15"):
                self.produce(major)
            merged_path = self.root / "supported-macos.json"
            MODULE.merge(self.run_dirs["14"], self.run_dirs["15"], merged_path)
            merged = MODULE.verify(merged_path, self.commit)
            self.assertEqual([run["macOS"] for run in merged["runs"]], ["14", "15"])
            self.assertTrue(all(pathlib.Path(run["hostAttachment"]).is_absolute()
                                for run in merged["runs"]))
            self.assertGreaterEqual(caller.call_count, 12)

    def test_cli_produce_merge_and_verify(self):
        with mock.patch.object(MODULE, "run_xcresult", side_effect=self.fake_xcresult):
            for major in ("14", "15"):
                directory = self.run_dirs[major]
                MODULE.main(["produce-run", "--evidence-dir", str(directory),
                             "--candidate-commit", self.commit, "--run-id", f"run-id-{major}",
                             "--runner", f"macos-{major}", "--command-file",
                             str(directory / "command.txt")])
            output = self.root / "supported-macos.json"
            MODULE.main(["merge", "--macos-14", str(self.run_dirs["14"]),
                         "--macos-15", str(self.run_dirs["15"]), "--output", str(output)])
            MODULE.main(["verify", str(output), self.commit])
            self.assertTrue(output.is_file())

    def test_verify_rejects_changed_raw_output_after_merge(self):
        with mock.patch.object(MODULE, "run_xcresult", side_effect=self.fake_xcresult):
            for major in ("14", "15"):
                self.produce(major)
            merged_path = self.root / "supported-macos.json"
            MODULE.merge(self.run_dirs["14"], self.run_dirs["15"], merged_path)
            (self.run_dirs["14"] / "sw-vers.txt").write_bytes(b"changed")
            with self.assertRaises(MODULE.EvidenceError):
                MODULE.verify(merged_path, self.commit)

    def test_produce_rejects_narrowed_suite_and_bad_attachment(self):
        run_dir = self.run_dirs["14"]
        (run_dir / "command.txt").write_text(
            (run_dir / "command.txt").read_text().replace(" test\n", " -only-testing:OneTest test\n"))
        with mock.patch.object(MODULE, "run_xcresult", side_effect=self.fake_xcresult):
            with self.assertRaises(MODULE.EvidenceError):
                self.produce("14")

    def test_produce_requires_source_commit_in_test_command(self):
        run_dir = self.run_dirs["14"]
        command_file = run_dir / "command.txt"
        command_file.write_text(command_file.read_text().replace(self.commit, "b" * 40))
        with mock.patch.object(MODULE, "run_xcresult", side_effect=self.fake_xcresult):
            with self.assertRaises(MODULE.EvidenceError):
                self.inspect("14")

    def test_produce_rejects_missing_or_failed_debug_and_release_builds(self):
        for configuration in ("debug", "release"):
            with self.subTest(configuration=configuration, state="missing"):
                run_dir = self.run_dirs["14"]
                result = run_dir / f"{configuration}.xcresult"
                result.rename(run_dir / f"{configuration}.xcresult-hidden")
                try:
                    with mock.patch.object(MODULE, "run_xcresult", side_effect=self.fake_xcresult):
                        with self.assertRaises(MODULE.EvidenceError):
                            self.inspect("14")
                finally:
                    (run_dir / f"{configuration}.xcresult-hidden").rename(result)
            with self.subTest(configuration=configuration, state="failed"):
                def failed_build(arguments, output_path=None):
                    response = self.fake_xcresult(arguments, output_path)
                    if (arguments[:2] == ["get", "build-results"]
                            and pathlib.Path(arguments[arguments.index("--path") + 1]).name
                            == f"{configuration}.xcresult"):
                        response["status"] = "failed"
                        response["errorCount"] = 1
                        response["errors"] = [{"issueType": "Error", "message": "failed"}]
                    return response
                with mock.patch.object(MODULE, "run_xcresult", side_effect=failed_build):
                    with self.assertRaises(MODULE.EvidenceError):
                        self.inspect("14")

    def test_produce_rejects_build_command_wrong_configuration_destination_or_bundle(self):
        run_dir = self.run_dirs["14"]
        command_file = run_dir / "release-command.txt"
        original = command_file.read_text()
        for old, replacement in (("-configuration Release", "-configuration Debug"),
                                 ("-destination 'platform=macOS,arch=arm64'",
                                  "-destination 'platform=macOS,arch=x86_64'"),
                                 (f"-resultBundlePath {run_dir / 'release.xcresult'}",
                                  f"-resultBundlePath {run_dir / 'debug.xcresult'}")):
            with self.subTest(replacement=replacement):
                command_file.write_text(original.replace(old, replacement))
                with mock.patch.object(MODULE, "run_xcresult", side_effect=self.fake_xcresult):
                    with self.assertRaises(MODULE.EvidenceError):
                        self.inspect("14")
        command_file.write_text(original)

    def test_produce_rejects_build_result_from_other_host(self):
        def wrong_host(arguments, output_path=None):
            response = self.fake_xcresult(arguments, output_path)
            if arguments[:2] == ["get", "build-results"]:
                response["destination"]["deviceId"] = "other-device"
            return response
        with mock.patch.object(MODULE, "run_xcresult", side_effect=wrong_host):
            with self.assertRaises(MODULE.EvidenceError):
                self.inspect("14")

    def test_produce_rejects_missing_or_stale_app_archive(self):
        run_dir = self.run_dirs["14"]
        for stem in ("debug", "release"):
            archive = run_dir / f"{stem}-app.zip"
            with self.subTest(stem=stem, state="missing"):
                archive.rename(run_dir / f"{stem}-app-hidden.zip")
                try:
                    with mock.patch.object(MODULE, "run_xcresult", side_effect=self.fake_xcresult):
                        with self.assertRaises(MODULE.EvidenceError):
                            self.inspect("14")
                finally:
                    (run_dir / f"{stem}-app-hidden.zip").rename(archive)
            with self.subTest(stem=stem, state="stale"):
                self.write_app_archive(archive, "b" * 40, "run-id-14")
                with mock.patch.object(MODULE, "run_xcresult", side_effect=self.fake_xcresult):
                    with self.assertRaises(MODULE.EvidenceError):
                        self.inspect("14")
                self.write_app_archive(archive, self.commit, "run-id-14")

    def test_produce_rejects_wrong_app_bundle_identity(self):
        run_dir = self.run_dirs["14"]
        self.write_app_archive(run_dir / "release-app.zip", self.commit, "run-id-14",
                               bundle_id="other.bundle")
        with mock.patch.object(MODULE, "run_xcresult", side_effect=self.fake_xcresult):
            with self.assertRaises(MODULE.EvidenceError):
                self.inspect("14")

    def test_produce_rejects_missing_plist_or_wrong_version_and_build(self):
        run_dir = self.run_dirs["14"]
        archive = run_dir / "release-app.zip"
        for options in ({"include_info": False}, {"version": "1.0.5"}, {"build": "7"}, {"build": "8"}):
            with self.subTest(options=options):
                self.write_app_archive(archive, self.commit, "run-id-14", **options)
                with mock.patch.object(MODULE, "run_xcresult", side_effect=self.fake_xcresult):
                    with self.assertRaises(MODULE.EvidenceError):
                        self.inspect("14")

    def test_produce_rejects_app_from_different_evidence_run(self):
        run_dir = self.run_dirs["14"]
        self.write_app_archive(run_dir / "debug-app.zip", self.commit, "another-run")
        with mock.patch.object(MODULE, "run_xcresult", side_effect=self.fake_xcresult):
            with self.assertRaises(MODULE.EvidenceError):
                self.inspect("14")

    def test_archive_rejects_traversal_and_case_collisions(self):
        archive_path = self.run_dirs["14"] / "debug-app.zip"
        for extra_name in ("MacPasteHistory.app/../outside.txt",
                           "MacPasteHistory.app/CONTENTS/Info.plist"):
            with self.subTest(extra_name=extra_name):
                self.write_app_archive(archive_path, self.commit, "run-id-14")
                with zipfile.ZipFile(archive_path, "a") as archive:
                    archive.writestr(extra_name, b"malicious")
                with self.assertRaises(MODULE.EvidenceError):
                    MODULE.inspect_app_archive(archive_path, self.commit, "run-id-14")

    def test_produce_rejects_build_command_stale_source_commit(self):
        run_dir = self.run_dirs["14"]
        command_file = run_dir / "debug-command.txt"
        command_file.write_text(command_file.read_text().replace(self.commit, "b" * 40))
        with mock.patch.object(MODULE, "run_xcresult", side_effect=self.fake_xcresult):
            with self.assertRaises(MODULE.EvidenceError):
                self.inspect("14")

    def test_produce_rejects_build_command_from_different_run(self):
        run_dir = self.run_dirs["14"]
        command_file = run_dir / "release-command.txt"
        command_file.write_text(command_file.read_text().replace("run-id-14", "another-run"))
        with mock.patch.object(MODULE, "run_xcresult", side_effect=self.fake_xcresult):
            with self.assertRaises(MODULE.EvidenceError):
                self.inspect("14")

    def test_archive_rejects_escaping_symlink(self):
        archive_path = self.run_dirs["14"] / "debug-app.zip"
        self.write_app_archive(archive_path, self.commit, "run-id-14")
        link = zipfile.ZipInfo("MacPasteHistory.app/Contents/escape")
        link.create_system = 3
        link.external_attr = (stat.S_IFLNK | 0o777) << 16
        with zipfile.ZipFile(archive_path, "a") as archive:
            archive.writestr(link, "../../../outside")
        with self.assertRaises(MODULE.EvidenceError):
            MODULE.inspect_app_archive(archive_path, self.commit, "run-id-14")

    def test_verify_rejects_changed_retained_build_bundle_or_command(self):
        with mock.patch.object(MODULE, "run_xcresult", side_effect=self.fake_xcresult):
            for major in ("14", "15"):
                self.produce(major)
            merged_path = self.root / "supported-macos.json"
            MODULE.merge(self.run_dirs["14"], self.run_dirs["15"], merged_path)
            build_file = self.run_dirs["15"] / "debug.xcresult" / "Info.plist"
            original = build_file.read_bytes()
            build_file.write_bytes(b"changed")
            with self.assertRaises(MODULE.EvidenceError):
                MODULE.verify(merged_path, self.commit)
            build_file.write_bytes(original)
            command_file = self.run_dirs["15"] / "release-command.txt"
            command_file.write_text(command_file.read_text().replace(
                "-configuration Release", "-configuration Debug"))
            with self.assertRaises(MODULE.EvidenceError):
                MODULE.verify(merged_path, self.commit)

    def test_verify_rejects_tampered_retained_app_archive(self):
        with mock.patch.object(MODULE, "run_xcresult", side_effect=self.fake_xcresult):
            for major in ("14", "15"):
                self.produce(major)
            merged_path = self.root / "supported-macos.json"
            MODULE.merge(self.run_dirs["14"], self.run_dirs["15"], merged_path)
            self.write_app_archive(self.run_dirs["15"] / "release-app.zip", "b" * 40,
                                   "run-id-15")
            with self.assertRaises(MODULE.EvidenceError):
                MODULE.verify(merged_path, self.commit)

    def test_merge_rejects_duplicate_run_id(self):
        with mock.patch.object(MODULE, "run_xcresult", side_effect=self.fake_xcresult):
            self.produce("14")
            self.produce("15")
            second = self.run_dirs["15"] / "run-evidence.json"
            data = json.loads(second.read_text())
            data["evidenceRunID"] = "run-id-14"
            second.write_text(json.dumps(data))
            with self.assertRaises(MODULE.EvidenceError):
                MODULE.merge(self.run_dirs["14"], self.run_dirs["15"],
                             self.root / "supported-macos.json")

    def test_verify_rejects_replaced_retained_attachment(self):
        with mock.patch.object(MODULE, "run_xcresult", side_effect=self.fake_xcresult):
            for major in ("14", "15"):
                self.produce(major)
            merged_path = self.root / "supported-macos.json"
            MODULE.merge(self.run_dirs["14"], self.run_dirs["15"], merged_path)
            (self.run_dirs["15"] / "host-attachment.json").write_text("{}")
            with self.assertRaises(MODULE.EvidenceError):
                MODULE.verify(merged_path, self.commit)

    def test_produce_rejects_failed_host_test(self):
        def failed_test(arguments, output_path=None):
            result = self.fake_xcresult(arguments, output_path)
            if arguments[:3] == ["get", "test-results", "tests"]:
                result["testNodes"][0]["children"][0]["result"] = "Failed"
            return result
        with mock.patch.object(MODULE, "run_xcresult", side_effect=failed_test):
            with self.assertRaises(MODULE.EvidenceError):
                self.produce("14")

    def test_produce_rejects_wrong_attachment_run_id(self):
        def wrong_run(arguments, output_path=None):
            result = self.fake_xcresult(arguments, output_path)
            if arguments[:2] == ["export", "attachments"]:
                attachment_path = output_path / "fixture.json"
                attachment = json.loads(attachment_path.read_text())
                attachment["evidenceRunID"] = "another-run"
                attachment_path.write_text(json.dumps(attachment))
            return result
        with mock.patch.object(MODULE, "run_xcresult", side_effect=wrong_run):
            with self.assertRaises(MODULE.EvidenceError):
                self.produce("14")

    def test_produce_rejects_symlinked_raw_file(self):
        run_dir = self.run_dirs["14"]
        target = run_dir / "raw-copy.txt"
        target.write_bytes((run_dir / "sw-vers.txt").read_bytes())
        (run_dir / "sw-vers.txt").unlink()
        (run_dir / "sw-vers.txt").symlink_to(target)
        with mock.patch.object(MODULE, "run_xcresult", side_effect=self.fake_xcresult):
            with self.assertRaises(MODULE.EvidenceError):
                self.produce("14")

    def test_produce_rejects_nonexclusive_output(self):
        run_dir = self.run_dirs["14"]
        (run_dir / "host-attachment.json").write_text("existing")
        with mock.patch.object(MODULE, "run_xcresult", side_effect=self.fake_xcresult):
            with self.assertRaises(FileExistsError):
                self.produce("14")

    def test_checkout_rejects_wrong_head_or_tracked_changes(self):
        with mock.patch.object(MODULE.subprocess, "run", side_effect=[
            subprocess.CompletedProcess([], 0, "b" * 40 + "\n", ""),
        ]):
            with self.assertRaises(MODULE.EvidenceError):
                self.actual_check_checkout(self.commit)
        with mock.patch.object(MODULE.subprocess, "run", side_effect=[
            subprocess.CompletedProcess([], 0, self.commit + "\n", ""),
            subprocess.CompletedProcess([], 0, " M changed.swift\n", ""),
        ]):
            with self.assertRaises(MODULE.EvidenceError):
                self.actual_check_checkout(self.commit)


if __name__ == "__main__":
    unittest.main()
