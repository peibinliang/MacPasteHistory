#!/usr/bin/env python3
"""Keep readiness wired to the independently recomputed coverage verifier."""

import pathlib
import unittest


REPORT = pathlib.Path(__file__).with_name("release-readiness-report.sh")


class CoverageReadinessIntegrationTests(unittest.TestCase):
    def test_coverage_gate_uses_dedicated_verifier(self):
        source = REPORT.read_text(encoding="utf-8")
        function = source.split("verify_coverage_evidence() {", 1)[1].split("\n}", 1)[0]
        self.assertIn('require_physical_absolute_input "$1" file', function)
        self.assertIn('"$REPO_ROOT/scripts/coverage-evidence.py" verify "$1" "$candidate_commit" --expected-base-commit "$RELEASE_BASELINE_COMMIT"', function)
        self.assertNotIn('verify_evidence_contract "coverage"', function)


if __name__ == "__main__":
    unittest.main()
