#!/usr/bin/env python3
"""Produce and independently verify retained FTS release-scale XCTest evidence."""

import hashlib
import json
import math
import os
import pathlib
import re
import stat
import subprocess
import sys
import tempfile


ROOT = pathlib.Path(__file__).resolve().parent.parent
EXTRACTOR = ROOT / "scripts/extract-fts-scale-attachments.py"
FIXTURE_SOURCE = ROOT / "MacPasteHistoryTests/TestSupport/FTSScaleFixture.swift"
TIERS = (("10k", 10000, 100), ("50k", 50000, 250), ("100k", 100000, 500))
PERFORMANCE_TEST = (
    "FTSScalePerformanceTests/"
    "testRequestedScaleTier_meetsCorrectnessCapabilityJournalAndLatencyGates()"
)
FIXTURE_TESTS = (
    "testManifest_isDeterministicAndKeepsOldAndRecentMatchesAtEveryReleaseTier()",
    "testTierSelection_defaultsOffAndRequiresExplicitEnvironmentGateForEveryTier()",
    "testReleaseGateScript_shouldMeasureOptimizedReleaseBuild()",
    "testManifest_filteredExpectationIsSubsetOfIndexedFilterMarkerAndRetainedRows()",
    "testManifest_rankedExpectationsApplyFavoriteContractWithoutCallingSearchRanker()",
)
EXPECTED_TESTS = {PERFORMANCE_TEST} | {"FTSScaleFixtureTests/" + name for name in FIXTURE_TESTS}
COMMAND = "MACPASTE_FTS_TIERS=10k,50k,100k scripts/run-fts-scale-matrix.sh --evidence-dir"
PRODUCER = "scripts/run-fts-scale-matrix.sh"
SEED = "21761844554519349"
ATTACHMENT_KEYS = {
    "tier", "rows", "retainedRows", "seed", "samples", "journalMode", "sqliteVersion",
    "fts5", "trigram", "searchP95Ms", "providerP95Ms", "rankerP95Ms", "limitMs",
    "backfillMs", "rebuildMs", "peakRssBytes", "os", "cpu", "physicalMemoryBytes",
    "candidateCommit", "evidenceRunID", "fixtureSourceSha256", "correctness",
    "cancellation", "migration", "rebuild",
}
TIER_KEYS = {
    "rows", "status", "journalMode", "searchP95Ms", "limitMs", "peakRssBytes",
    "correctness", "cancellation", "migration", "rebuild", "xcresult",
    "xcresultTreeSha256", "attachment", "attachmentSha256", "testCount",
}
COMMON_KEYS = {"schemaVersion", "kind", "candidateCommit", "status"}
TOP_KEYS = COMMON_KEYS | {
    "command", "exitCode", "producer", "evidenceRunID", "results", "resultsSha256",
    "rawOutput", "rawOutputSha256", "fixture", "fixtureSha256", "tiers",
}
RESULT_KEYS = TOP_KEYS - {"status", "exitCode", "results", "resultsSha256"}
FIXTURE_KEYS = {"schemaVersion", "candidateCommit", "source", "sourceSha256", "seed", "tiers"}


class EvidenceError(ValueError):
    pass


def require(condition, message):
    if not condition:
        raise EvidenceError(message)


def exact_keys(value, expected, label):
    require(type(value) is dict and set(value) == expected, f"{label}: missing or unexpected fields")


def reject_duplicate_keys(pairs):
    result = {}
    for key, value in pairs:
        require(key not in result, f"duplicate JSON key: {key}")
        result[key] = value
    return result


def reject_constant(value):
    raise EvidenceError(f"non-finite JSON number: {value}")


def strict_json(data):
    return json.loads(data, object_pairs_hook=reject_duplicate_keys, parse_constant=reject_constant)


def regular(path):
    require(path.is_absolute() and stat.S_ISREG(path.lstat().st_mode), f"not a physical file: {path}")
    return path


def directory(path):
    require(path.is_absolute() and stat.S_ISDIR(path.lstat().st_mode), f"not a physical directory: {path}")
    return path


def sha256(path):
    digest = hashlib.sha256()
    with regular(path).open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def tree_sha256(path):
    """Hash names, modes and bytes; reject symlinks and non-regular entries."""
    directory(path)
    digest = hashlib.sha256(b"MacPasteHistory FTS xcresult tree v1\0")
    for parent, child_dirs, files in os.walk(path, followlinks=False):
        child_dirs.sort()
        files.sort()
        for name in child_dirs + files:
            child = pathlib.Path(parent) / name
            mode = child.lstat().st_mode
            require(stat.S_ISDIR(mode) or stat.S_ISREG(mode), "xcresult contains a symlink or special file")
            relative = child.relative_to(path).as_posix().encode("utf-8")
            digest.update(len(relative).to_bytes(8, "big"))
            digest.update(relative)
            digest.update(stat.S_IMODE(mode).to_bytes(4, "big"))
            digest.update(b"D" if stat.S_ISDIR(mode) else b"F")
            if stat.S_ISREG(mode):
                digest.update(child.stat().st_size.to_bytes(8, "big"))
                with child.open("rb") as stream:
                    for chunk in iter(lambda: stream.read(1024 * 1024), b""):
                        digest.update(chunk)
    return digest.hexdigest()


def command_json(arguments):
    completed = subprocess.run(arguments, capture_output=True, text=True, check=False)
    require(completed.returncode == 0, f"command failed: {' '.join(map(str, arguments))}: {completed.stderr.strip()}")
    return strict_json(completed.stdout)


def xcresult_json(path, leaf):
    return command_json(["/usr/bin/xcrun", "xcresulttool", "get", "test-results", leaf, "--path", str(path)])


def test_cases(nodes):
    cases = []
    def visit(value):
        if isinstance(value, dict):
            if value.get("nodeType") == "Test Case":
                cases.append(value)
            for child in value.get("children", []):
                visit(child)
        elif isinstance(value, list):
            for child in value:
                visit(child)
    visit(nodes)
    return cases


def verify_xcresult_tests(path):
    summary = xcresult_json(path, "summary")
    require(type(summary) is dict and summary.get("result") == "Passed", "xcresult summary did not pass")
    for key, expected in (("totalTestCount", 6), ("passedTests", 6), ("failedTests", 0),
                          ("skippedTests", 0), ("expectedFailures", 0)):
        require(type(summary.get(key)) is int and summary[key] == expected, f"xcresult {key} mismatch")
    cases = test_cases(xcresult_json(path, "tests").get("testNodes"))
    require(len(cases) == 6, "xcresult must contain exactly six test cases")
    identifiers = [case.get("nodeIdentifier") for case in cases]
    require(set(identifiers) == EXPECTED_TESTS and len(set(identifiers)) == 6,
            "xcresult contains a wrong or duplicate test identifier")
    require(all(case.get("result") == "Passed" for case in cases), "xcresult has non-passing test cases")


def attachment_from_xcresult(path, tier):
    with tempfile.TemporaryDirectory(prefix="fts-scale-extract-") as scratch:
        exported = pathlib.Path(scratch) / "exported"
        exported.mkdir()
        completed = subprocess.run([
            "/usr/bin/xcrun", "xcresulttool", "export", "attachments", "--test-id", PERFORMANCE_TEST,
            "--path", str(path), "--output-path", str(exported),
        ], capture_output=True, text=True, check=False)
        require(completed.returncode == 0, f"xcresult attachment export failed: {completed.stderr.strip()}")
        extracted = pathlib.Path(scratch) / "scale.json"
        completed = subprocess.run([sys.executable, str(EXTRACTOR), str(exported), tier, str(extracted)],
                                   capture_output=True, text=True, check=False)
        require(completed.returncode == 0, f"scale attachment extraction failed: {completed.stderr.strip()}")
        return extracted.read_bytes()


def positive_number(value):
    return type(value) in (int, float) and math.isfinite(value) and value > 0


def validate_attachment(data, tier, rows, budget, commit, run_id, fixture_digest):
    attachment = strict_json(data.decode("utf-8"))
    exact_keys(attachment, ATTACHMENT_KEYS, "scale attachment")
    expected = {"tier": tier, "rows": rows, "seed": SEED, "samples": 20,
                "journalMode": "DELETE", "fts5": True, "trigram": True,
                "limitMs": budget, "candidateCommit": commit, "evidenceRunID": run_id,
                "fixtureSourceSha256": fixture_digest}
    for key, value in expected.items():
        require(type(attachment[key]) is type(value) and attachment[key] == value,
                f"scale attachment {key} mismatch")
    require(type(attachment["retainedRows"]) is int and 0 < attachment["retainedRows"] <= rows,
            "retained row count invalid")
    require(all(attachment[key] == "PASS" for key in ("correctness", "cancellation", "migration", "rebuild")),
            "scale semantic gate failed")
    require(all(positive_number(attachment[key]) for key in
                ("peakRssBytes", "cpu", "physicalMemoryBytes")), "scale machine metadata invalid")
    require(all(positive_number(attachment[key]) for key in ("backfillMs", "rebuildMs")),
            "scale migration or rebuild timing invalid")
    for key in ("searchP95Ms", "providerP95Ms", "rankerP95Ms"):
        require(type(attachment[key]) in (int, float) and math.isfinite(attachment[key])
                and 0 <= attachment[key] <= budget, f"scale {key} invalid")
    require(attachment["searchP95Ms"] <= budget, "scale p95 exceeded budget")
    require(all(isinstance(attachment[key], str) and attachment[key] for key in ("sqliteVersion", "os")),
            "scale environment metadata missing")
    return attachment


def fixture_source_digest(commit):
    require(re.fullmatch(r"[0-9a-f]{40}", commit) is not None, "candidate commit must be a full SHA-1")
    retained = subprocess.run(["git", "show", f"{commit}:MacPasteHistoryTests/TestSupport/FTSScaleFixture.swift"],
                              cwd=ROOT, capture_output=True, check=False)
    require(retained.returncode == 0, "candidate commit does not contain fixture source")
    digest = hashlib.sha256(retained.stdout).hexdigest()
    require(sha256(FIXTURE_SOURCE) == digest, "working fixture source differs from candidate commit")
    return digest


def checked_path(value, evidence_dir, name, kind):
    require(type(value) is str and value == name, f"{kind} path mismatch")
    return evidence_dir / name


def read_record(path, keys, label):
    payload = strict_json(regular(path).read_text(encoding="utf-8"))
    exact_keys(payload, keys, label)
    return payload


def validated_tiers(evidence_dir, commit, run_id, fixture_digest, reported=None):
    tiers = []
    for index, (tier, rows, budget) in enumerate(TIERS):
        result = evidence_dir / f"{tier}.xcresult"
        verify_xcresult_tests(result)
        attachment_path = evidence_dir / f"{tier}-attachment.json"
        actual = attachment_from_xcresult(result, tier)
        digest = tree_sha256(result)
        if reported is None:
            require(not attachment_path.exists(), f"attachment already exists: {attachment_path}")
            attachment_path.write_bytes(actual)
        else:
            require(regular(attachment_path).read_bytes() == actual, "retained attachment differs from xcresult")
        attachment = validate_attachment(actual, tier, rows, budget, commit, run_id, fixture_digest)
        record = {
            "rows": rows, "status": "PASS", "journalMode": attachment["journalMode"],
            "searchP95Ms": attachment["searchP95Ms"], "limitMs": budget,
            "peakRssBytes": attachment["peakRssBytes"],
            "correctness": attachment["correctness"], "cancellation": attachment["cancellation"],
            "migration": attachment["migration"], "rebuild": attachment["rebuild"],
            "xcresult": result.name, "xcresultTreeSha256": digest,
            "attachment": attachment_path.name, "attachmentSha256": sha256(attachment_path), "testCount": 6,
        }
        exact_keys(record, TIER_KEYS, "scale tier")
        if reported is not None:
            exact_keys(reported[index], TIER_KEYS, "retained scale tier")
            differing = sorted(key for key in TIER_KEYS if reported[index][key] != record[key])
            require(not differing, f"retained {tier} tier differs from xcresult: {', '.join(differing)}")
        tiers.append(record)
    return tiers


def json_bytes(payload):
    return (json.dumps(payload, indent=2, sort_keys=True, allow_nan=False) + "\n").encode("utf-8")


def produce(evidence_dir, commit, run_id):
    directory(evidence_dir)
    require(isinstance(run_id, str) and re.fullmatch(r"[A-Za-z0-9._-]+", run_id), "invalid evidence run ID")
    require(not any((evidence_dir / name).exists() for name in
                    ("fixture-manifest.json", "scale-results.json", "scale-evidence.json")),
            "evidence output already exists")
    fixture_digest = fixture_source_digest(commit)
    raw = regular(evidence_dir / "raw-output.log")
    tiers = validated_tiers(evidence_dir, commit, run_id, fixture_digest)
    fixture = evidence_dir / "fixture-manifest.json"
    fixture.write_bytes(json_bytes({
        "schemaVersion": 1, "candidateCommit": commit,
        "source": "MacPasteHistoryTests/TestSupport/FTSScaleFixture.swift",
        "sourceSha256": fixture_digest, "seed": SEED,
        "tiers": [row[1] for row in TIERS],
    }))
    results = evidence_dir / "scale-results.json"
    base = {"schemaVersion": 1, "kind": "scale", "candidateCommit": commit,
            "command": COMMAND, "producer": PRODUCER, "evidenceRunID": run_id,
            "rawOutput": raw.name, "rawOutputSha256": sha256(raw),
            "fixture": fixture.name, "fixtureSha256": sha256(fixture), "tiers": tiers}
    results.write_bytes(json_bytes(base))
    evidence = dict(base, status="PASS", exitCode=0, results=results.name, resultsSha256=sha256(results))
    (evidence_dir / "scale-evidence.json").write_bytes(json_bytes(evidence))
    verify(evidence_dir / "scale-evidence.json", commit)


def verify(evidence_path, commit):
    evidence_path = regular(evidence_path)
    evidence_dir = directory(evidence_path.parent)
    payload = read_record(evidence_path, TOP_KEYS, "scale evidence")
    require(payload["schemaVersion"] == 1 and payload["kind"] == "scale" and payload["status"] == "PASS"
            and payload["candidateCommit"] == commit and type(payload["exitCode"]) is int
            and payload["exitCode"] == 0 and payload["command"] == COMMAND and payload["producer"] == PRODUCER,
            "scale evidence identity mismatch")
    run_id = payload["evidenceRunID"]
    require(type(run_id) is str and re.fullmatch(r"[A-Za-z0-9._-]+", run_id), "invalid evidence run ID")
    fixture_digest = fixture_source_digest(commit)
    for key, name in (("rawOutput", "raw-output.log"), ("fixture", "fixture-manifest.json"),
                      ("results", "scale-results.json")):
        path = checked_path(payload[key], evidence_dir, name, key)
        require(sha256(path) == payload[key + "Sha256"], f"{key} digest mismatch")
    manifest = read_record(evidence_dir / "fixture-manifest.json", FIXTURE_KEYS, "fixture manifest")
    require(manifest == {"schemaVersion": 1, "candidateCommit": commit,
                         "source": "MacPasteHistoryTests/TestSupport/FTSScaleFixture.swift",
                         "sourceSha256": fixture_digest, "seed": SEED, "tiers": [row[1] for row in TIERS]},
            "fixture manifest mismatch")
    results = read_record(evidence_dir / "scale-results.json", RESULT_KEYS, "scale results")
    require(results == {key: payload[key] for key in RESULT_KEYS}, "scale results mismatch")
    require(type(payload["tiers"]) is list and len(payload["tiers"]) == 3, "scale tiers missing")
    validated_tiers(evidence_dir, commit, run_id, fixture_digest, payload["tiers"])


def main():
    if len(sys.argv) == 5 and sys.argv[1] == "produce":
        produce(pathlib.Path(sys.argv[2]), sys.argv[3], sys.argv[4])
    elif len(sys.argv) == 4 and sys.argv[1] == "verify":
        verify(pathlib.Path(sys.argv[2]), sys.argv[3])
    else:
        raise EvidenceError("usage: fts-scale-evidence.py produce EVIDENCE_DIR COMMIT RUN_ID | verify EVIDENCE_JSON COMMIT")


if __name__ == "__main__":
    try:
        main()
    except (OSError, UnicodeError, json.JSONDecodeError, EvidenceError) as error:
        print(f"FTS scale evidence failed: {error}", file=sys.stderr)
        raise SystemExit(1) from error
