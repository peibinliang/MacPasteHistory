#!/usr/bin/env python3
"""Reject build PASS records that cannot prove a candidate-bound Xcode build."""

import json
import pathlib
import plistlib
import subprocess
import sys
import tempfile
import unittest


ROOT = pathlib.Path(__file__).resolve().parent.parent
REPORT = ROOT / "scripts/release-readiness-report.sh"
TREE_DIGEST = ROOT / "scripts/release-candidate-app-tree-digest.py"


class BuildReadinessTests(unittest.TestCase):
    def test_handwritten_build_records_without_result_or_source_identity_fail(self):
        commit = subprocess.check_output(
            ["/usr/bin/git", "-C", str(ROOT), "rev-parse", "HEAD"], text=True
        ).strip()
        with tempfile.TemporaryDirectory(prefix="macpaste-build-readiness-", dir="/private/tmp") as raw:
            directory = pathlib.Path(raw).resolve()
            manifest = directory / "manifest.md"
            manifest.write_text(f"| Git commit | `{commit}` |\n", encoding="utf-8")
            inputs = {}
            for configuration, kind, arches in (
                ("Debug", "debug-build", ["arm64"]),
                ("Release", "universal-release-build", ["arm64", "x86_64"]),
            ):
                app = directory / f"{configuration}.app"
                macos = app / "Contents/MacOS"
                macos.mkdir(parents=True)
                executable = macos / "Synthetic"
                thin_binaries = []
                for arch in arches:
                    thin = directory / f"{configuration}-{arch}"
                    built = subprocess.run(
                        ["/usr/bin/clang", "-x", "c", "-", "-arch", arch, "-o", str(thin)],
                        input="int main(void) { return 0; }\n",
                        text=True,
                        capture_output=True,
                        check=False,
                    )
                    self.assertEqual(built.returncode, 0, built.stderr)
                    thin_binaries.append(str(thin))
                if len(thin_binaries) == 1:
                    pathlib.Path(thin_binaries[0]).replace(executable)
                else:
                    subprocess.run(["/usr/bin/lipo", "-create", *thin_binaries, "-output", str(executable)], check=True)
                info = {
                    "CFBundleExecutable": "Synthetic",
                    "CFBundleIdentifier": "com.peibin.MacPasteHistory",
                    "CFBundleShortVersionString": "1.1.0",
                    "CFBundleVersion": "9",
                }
                (app / "Contents/Info.plist").write_bytes(plistlib.dumps(info))
                digest = subprocess.check_output([str(TREE_DIGEST), str(app)], text=True).strip()
                evidence = directory / f"{configuration}.json"
                evidence.write_text(json.dumps({
                    "schemaVersion": 1,
                    "kind": kind,
                    "candidateCommit": commit,
                    "status": "PASS",
                    "command": f"xcodebuild -configuration {configuration} build",
                    "exitCode": 0,
                    "configuration": configuration,
                    "app": str(app),
                    "appTreeSha256": digest,
                    "bundleIdentifier": "com.peibin.MacPasteHistory",
                    "version": "1.1.0",
                    "build": "9",
                    "architectures": arches,
                }), encoding="utf-8")
                inputs[kind] = evidence
            output = directory / "readiness.json"
            completed = subprocess.run(
                [str(REPORT), "--skip-xcodegen", "--skip-release-smoke",
                 "--skip-install-preflight", "--allow-adhoc", "--json-output", str(output),
                 "--candidate-manifest", str(manifest),
                 "--debug-build-evidence", str(inputs["debug-build"]),
                 "--universal-release-evidence", str(inputs["universal-release-build"])],
                capture_output=True, text=True, check=False,
            )
            self.assertTrue(output.is_file(), completed.stderr)
            checks = {row["name"]: row["status"] for row in json.loads(output.read_text())["checks"]}
            self.assertEqual(checks["Debug arm64 build evidence"], "FAIL")
            self.assertEqual(checks["Universal Release build evidence"], "FAIL")


if __name__ == "__main__":
    unittest.main()
