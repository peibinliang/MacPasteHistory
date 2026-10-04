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


if __name__ == "__main__":
    unittest.main()
