#!/usr/bin/env python3
"""Synthetic xcresulttool contract tests for retained scale evidence."""

import hashlib
import importlib.util
import json
import pathlib
import subprocess
import tempfile
import unittest
from unittest import mock


SCRIPT = pathlib.Path(__file__).with_name("fts-scale-evidence.py")
SPEC = importlib.util.spec_from_file_location("fts_scale_evidence", SCRIPT)
PIPELINE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PIPELINE)
COMMIT = "a" * 40
RUN_ID = "release-v1.1-fixture-001"
REAL_RUN = subprocess.run


def attachment(tier, rows, budget):
    return {
        "tier": tier, "rows": rows, "retainedRows": rows - 1,
        "seed": PIPELINE.SEED, "samples": 20, "journalMode": "DELETE",
        "sqliteVersion": "3.46.0", "fts5": True, "trigram": True,
        "searchP95Ms": budget / 2, "providerP95Ms": budget / 3,
        "rankerP95Ms": budget / 6, "limitMs": budget,
        "backfillMs": 10.0, "rebuildMs": 9.0, "peakRssBytes": 1234567,
        "os": "macOS 15", "cpu": 8, "physicalMemoryBytes": 16_000_000_000,
        "candidateCommit": COMMIT, "evidenceRunID": RUN_ID,
        "fixtureSourceSha256": hashlib.sha256(PIPELINE.FIXTURE_SOURCE.read_bytes()).hexdigest(),
        "correctness": "PASS", "cancellation": "PASS", "migration": "PASS", "rebuild": "PASS",
    }


class SyntheticXcresultTool:
    def __init__(self):
        self.committed_fixture = PIPELINE.FIXTURE_SOURCE.read_bytes()
        self.summary_override = {}
        self.case_override = None
        self.attachment_override = {}
        self.mutate_bundle_on_first_export = False
        self.exported_bundles = set()

    def __call__(self, args, **kwargs):
        if len(args) > 1 and args[1] == str(PIPELINE.EXTRACTOR):
            return REAL_RUN(args, **kwargs)
        if args[:2] == ["git", "show"]:
            return subprocess.CompletedProcess(args, 0, self.committed_fixture, b"")
        if args[:3] == ["/usr/bin/xcrun", "xcresulttool", "get"]:
            leaf = args[4]
            if leaf == "summary":
                summary = {"result": "Passed", "totalTestCount": 6, "passedTests": 6,
                           "failedTests": 0, "skippedTests": 0, "expectedFailures": 0}
                summary.update(self.summary_override)
                return subprocess.CompletedProcess(args, 0, json.dumps(summary), "")
            if leaf == "tests":
                cases = [{"nodeType": "Test Case", "nodeIdentifier": identifier, "result": "Passed"}
                         for identifier in sorted(PIPELINE.EXPECTED_TESTS)]
                if self.case_override is not None:
                    cases = self.case_override
                nodes = {"testNodes": [{"children": [{"children": cases}]}]}
                return subprocess.CompletedProcess(args, 0, json.dumps(nodes), "")
        if args[:3] == ["/usr/bin/xcrun", "xcresulttool", "export"]:
            output = pathlib.Path(args[args.index("--output-path") + 1])
            bundle = pathlib.Path(args[args.index("--path") + 1])
            tier = bundle.stem
            if self.mutate_bundle_on_first_export and bundle not in self.exported_bundles:
                (bundle / "ExportCache").write_bytes(b"created by xcresulttool")
                self.exported_bundles.add(bundle)
            payload = self.attachment_override.get(tier) or attachment(
                *next(row for row in PIPELINE.TIERS if row[0] == tier)
            )
            name = f"FTS scale matrix {tier}_1_fixture.txt"
            (output / "attachment.txt").write_text(json.dumps(payload), encoding="utf-8")
            manifest = [{"testIdentifier": PIPELINE.PERFORMANCE_TEST, "attachments": [{
                "isAssociatedWithFailure": False, "suggestedHumanReadableName": name,
                "exportedFileName": "attachment.txt",
            }]}]
            (output / "manifest.json").write_text(json.dumps(manifest), encoding="utf-8")
            return subprocess.CompletedProcess(args, 0, "", "")
        raise AssertionError(f"unexpected subprocess call: {args}")


class FTSScaleEvidenceTests(unittest.TestCase):
    def setUp(self):
        self.scratch = tempfile.TemporaryDirectory(prefix="fts-scale-evidence-test-")
        self.addCleanup(self.scratch.cleanup)
        self.root = pathlib.Path(self.scratch.name)
        self.stage = self.root / "stage"
        self.stage.mkdir()
        for tier, _, _ in PIPELINE.TIERS:
            result = self.stage / f"{tier}.xcresult"
            result.mkdir()
            (result / "Data").write_bytes(b"synthetic xcresulttool bundle")
        (self.stage / "raw-output.log").write_text("** TEST SUCCEEDED **\n", encoding="utf-8")
        self.tool = SyntheticXcresultTool()
        self.patch = mock.patch.object(PIPELINE.subprocess, "run", side_effect=self.tool)
        self.patch.start()
        self.addCleanup(self.patch.stop)

    def produce(self):
        PIPELINE.produce(self.stage, COMMIT, RUN_ID)
        return self.stage / "scale-evidence.json"

    def test_produce_verify_and_directory_relocation(self):
        evidence = self.produce()
        payload = json.loads(evidence.read_text())
        self.assertEqual(payload["tiers"][0]["xcresult"], "10k.xcresult")
        self.assertEqual(payload["fixture"], "fixture-manifest.json")
        relocated = self.root / "retained"
        self.stage.rename(relocated)
        PIPELINE.verify(relocated / "scale-evidence.json", COMMIT)

    def test_digest_is_recorded_after_xcresulttool_first_export(self):
        self.tool.mutate_bundle_on_first_export = True
        self.produce()

    def test_rejects_skipped_test_even_when_summary_says_passed(self):
        self.tool.summary_override["skippedTests"] = 1
        with self.assertRaisesRegex(PIPELINE.EvidenceError, "skippedTests"):
            self.produce()

    def test_rejects_wrong_test_identifier(self):
        self.tool.case_override = [{"nodeType": "Test Case", "nodeIdentifier": "WrongTests/test()",
                                    "result": "Passed"}] * 6
        with self.assertRaisesRegex(PIPELINE.EvidenceError, "wrong or duplicate"):
            self.produce()

    def test_rejects_bad_attachment_metric(self):
        value = attachment(*PIPELINE.TIERS[0])
        value["searchP95Ms"] = 101
        self.tool.attachment_override["10k"] = value
        with self.assertRaisesRegex(PIPELINE.EvidenceError, "searchP95Ms"):
            self.produce()

    def test_rejects_attachment_from_different_run(self):
        value = attachment(*PIPELINE.TIERS[0])
        value["evidenceRunID"] = "some-other-run"
        self.tool.attachment_override["10k"] = value
        with self.assertRaisesRegex(PIPELINE.EvidenceError, "evidenceRunID"):
            self.produce()

    def test_verify_reextracts_attachment_from_xcresult(self):
        evidence = self.produce()
        value = attachment(*PIPELINE.TIERS[0])
        value["searchP95Ms"] = 12.0
        self.tool.attachment_override["10k"] = value
        with self.assertRaisesRegex(PIPELINE.EvidenceError, "retained attachment differs"):
            PIPELINE.verify(evidence, COMMIT)

    def test_verify_rejects_mutated_xcresult(self):
        evidence = self.produce()
        (self.stage / "50k.xcresult" / "Data").write_bytes(b"modified bundle")
        with self.assertRaisesRegex(PIPELINE.EvidenceError, "tier differs"):
            PIPELINE.verify(evidence, COMMIT)

    def test_verify_rejects_rewritten_relative_path(self):
        evidence = self.produce()
        payload = json.loads(evidence.read_text())
        payload["rawOutput"] = "../raw-output.log"
        evidence.write_text(json.dumps(payload), encoding="utf-8")
        with self.assertRaisesRegex(PIPELINE.EvidenceError, "rawOutput path mismatch"):
            PIPELINE.verify(evidence, COMMIT)

    def test_verify_rejects_rewritten_results(self):
        evidence = self.produce()
        with (self.stage / "scale-results.json").open("a", encoding="utf-8") as stream:
            stream.write(" ")
        with self.assertRaisesRegex(PIPELINE.EvidenceError, "results digest mismatch"):
            PIPELINE.verify(evidence, COMMIT)

    def test_verify_rejects_fixture_source_drift(self):
        evidence = self.produce()
        with mock.patch.object(PIPELINE, "FIXTURE_SOURCE", self.stage / "changed.swift"):
            (self.stage / "changed.swift").write_text("changed", encoding="utf-8")
            with self.assertRaisesRegex(PIPELINE.EvidenceError, "working fixture source differs"):
                PIPELINE.verify(evidence, COMMIT)


if __name__ == "__main__":
    unittest.main()
