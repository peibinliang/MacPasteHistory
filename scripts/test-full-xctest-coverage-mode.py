#!/usr/bin/env python3
"""Check that the source-bound full-suite collector accepts coverage mode."""

import pathlib
import subprocess
import tempfile
import unittest


ROOT = pathlib.Path(__file__).resolve().parent.parent
COLLECTOR = ROOT / "scripts/collect-full-xctest-evidence.sh"


class FullXCTestCoverageModeTests(unittest.TestCase):
    def test_coverage_mode_reaches_output_validation(self):
        with tempfile.TemporaryDirectory(prefix="full-xctest-coverage-mode-") as temporary:
            output = pathlib.Path(temporary) / "missing-parent" / "evidence"
            completed = subprocess.run(
                [str(COLLECTOR), "--evidence-dir", str(output), "--enable-coverage"],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertNotEqual(completed.returncode, 0)
            self.assertIn("Evidence output parent must be a physical directory", completed.stderr)
            self.assertNotIn("Usage:", completed.stderr)


if __name__ == "__main__":
    unittest.main()
