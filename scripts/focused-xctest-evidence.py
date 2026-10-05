#!/usr/bin/env python3
"""Collect and independently verify source-bound V1.1 focused XCTest evidence."""

import hashlib
import importlib.util
import json
import os
import pathlib
import re
import shlex
import subprocess
import sys


ROOT = pathlib.Path(__file__).resolve().parent.parent
FULL_SPEC = importlib.util.spec_from_file_location(
    "full_xctest_evidence", ROOT / "scripts/full-xctest-evidence.py"
)
FULL = importlib.util.module_from_spec(FULL_SPEC)
FULL_SPEC.loader.exec_module(FULL)

EvidenceError = FULL.EvidenceError
require = FULL.require
physical = FULL.physical
strict_json = FULL.strict_json
require_clean_source_checkout = FULL.require_clean_source_checkout
TEST_IDENTIFIER = FULL.TEST_IDENTIFIER
HEX40 = FULL.HEX40
HEX64 = FULL.HEX64

# These are whole test classes, not cherry-picked methods. Keep the cohort stable
# within a release candidate so a green run cannot silently narrow its scope.
FOCUSED_TEST_CLASSES = (
    "MigrationManagerV5Tests", "PinnedSlotRepositoryTests", "PinnedSlotPasteIntegrationTests",
    "PinnedSlotShortcutRuntimeTests", "PinnedSlotsViewModelTests",
    "MigrationManagerV6Tests", "HistoryTagRepositoryTests", "TagSearchParityMatrixTests",
    "SmartCollectionRepositoryTests", "SmartCollectionExecutionViewModelTests",
    "PrivacyServiceTests", "UserDefaultsConfigTests", "ClipboardMonitorTests", "SettingsViewModelTests",
    "MigrationManagerV7Tests", "FTSIndexLifecycleTests", "SearchV2CancellationTests",
    "SearchCandidatePagingTests", "SearchCandidateProviderTests",
    "V11CrossChangeIntegrationTests", "FullXCTestEvidenceTests",
)
SELECTORS = tuple(f"MacPasteHistoryTests/{name}" for name in FOCUSED_TEST_CLASSES)
PINNED_TEST_IDS_PATH = ROOT / "scripts/v1-1-focused-test-ids.json"
PINNED_TEST_IDS_SHA256 = "e23e5cee32595ce4ce09b056d41efda6c0f59ee29a5c65b3ce51816c01515398"
PINNED_SOURCE_COMMIT = "97d2ea7a169c23b8e0061248c7f37d897b5039c7"
START_KEYS = {
    "schemaVersion", "kind", "candidateCommit", "evidenceRunID", "sourceRoot",
    "testClasses", "collectorNonce",
}
EVIDENCE_KEYS = {
    "schemaVersion", "kind", "candidateCommit", "status", "evidenceRunID", "command",
    "exitCode", "xcresult", "xcresultTreeSha256", "testCount", "failureCount",
    "skippedCount", "testClasses", "pinnedTestIDsSha256", "sourceAttachmentSha256",
    "collectorStartSha256",
}


def load_pinned_test_ids():
    raw = physical(PINNED_TEST_IDS_PATH).read_bytes()
    require(hashlib.sha256(raw).hexdigest() == PINNED_TEST_IDS_SHA256,
            "focused XCTest pinned method snapshot digest mismatch")
    try:
        snapshot = strict_json(raw.decode("utf-8"))
    except (UnicodeError, json.JSONDecodeError) as error:
        raise EvidenceError("focused XCTest pinned method snapshot is malformed") from error
    require(type(snapshot) is dict
            and set(snapshot) == {"schemaVersion", "sourceCandidateCommit", "testIdentifiers"}
            and snapshot["schemaVersion"] == 1
            and snapshot["sourceCandidateCommit"] == PINNED_SOURCE_COMMIT,
            "focused XCTest pinned method snapshot identity mismatch")
    identifiers = snapshot["testIdentifiers"]
    require(type(identifiers) is list and len(identifiers) == 212
            and all(isinstance(identifier, str)
                    and re.fullmatch(r"[A-Za-z0-9_]+/test[A-Za-z0-9_]+\(\)", identifier)
                    for identifier in identifiers)
            and identifiers == sorted(set(identifiers)),
            "focused XCTest pinned method snapshot identifiers are malformed")
    require({identifier.partition("/")[0] for identifier in identifiers} == set(FOCUSED_TEST_CLASSES)
            and TEST_IDENTIFIER in identifiers,
            "focused XCTest pinned method snapshot has wrong cohort")
    return tuple(identifiers)


def new_collector_start(commit, run_id, nonce):
    return {
        "schemaVersion": 1, "kind": "focused-xctest-collector-start",
        "candidateCommit": commit, "evidenceRunID": run_id,
        "sourceRoot": str(ROOT), "testClasses": list(FOCUSED_TEST_CLASSES),
        "collectorNonce": nonce,
    }


def validate_collector_start(receipt, commit, run_id):
    require(type(receipt) is dict and set(receipt) == START_KEYS,
            "focused collector start has missing or unexpected fields")
    require(receipt["schemaVersion"] == 1 and receipt["kind"] == "focused-xctest-collector-start",
            "focused collector start kind mismatch")
    require(receipt["candidateCommit"] == commit and receipt["evidenceRunID"] == run_id,
            "focused collector start candidate or run mismatch")
    require(receipt["sourceRoot"] == str(ROOT)
            and receipt["testClasses"] == list(FOCUSED_TEST_CLASSES),
            "focused collector start source or cohort mismatch")
    require(isinstance(receipt["collectorNonce"], str)
            and re.fullmatch(r"[0-9a-f]{32}", receipt["collectorNonce"]) is not None,
            "focused collector start nonce is invalid")


def read_collector_start(directory, commit, run_id):
    raw = physical(directory / "collector-start.json").read_bytes()
    try:
        receipt = strict_json(raw.decode("utf-8"))
    except (UnicodeError, json.JSONDecodeError) as error:
        raise EvidenceError("focused collector start is malformed") from error
    validate_collector_start(receipt, commit, run_id)
    return hashlib.sha256(raw).hexdigest()


def write_collector_start(directory, commit, run_id):
    require_clean_source_checkout(commit)
    directory = physical(directory, directory=True)
    require(isinstance(run_id, str) and run_id and len(run_id) <= 128,
            "focused XCTest run ID is invalid")
    receipt = new_collector_start(commit, run_id, os.urandom(16).hex())
    validate_collector_start(receipt, commit, run_id)
    raw = (json.dumps(receipt, sort_keys=True, separators=(",", ":")) + "\n").encode("utf-8")
    descriptor = os.open(directory / "collector-start.json",
                         os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
    with os.fdopen(descriptor, "wb") as stream:
        stream.write(raw)
    return hashlib.sha256(raw).hexdigest()


def validate_focus_command(command, commit, run_id, collector_digest, xcresult):
    try:
        arguments = shlex.split(command)
    except (TypeError, ValueError) as error:
        raise EvidenceError("focused XCTest command is malformed") from error
    require(arguments and arguments[0].startswith("DEVELOPER_DIR="),
            "focused XCTest command lacks an explicit developer directory")
    developer_path = arguments[0].partition("=")[2]
    require(re.fullmatch(r"/[A-Za-z0-9._/ +\-]+", developer_path) is not None,
            "focused XCTest developer directory is unsafe")
    expected = [
        arguments[0], "xcodebuild",
        "-project", "MacPasteHistory.xcodeproj",
        "-scheme", "MacPasteHistory",
        "-destination", "platform=macOS,arch=arm64",
        "-derivedDataPath", str(xcresult.parent / "DerivedData"),
        "-resultBundlePath", str(xcresult),
        f"MACPASTE_EVIDENCE_SOURCE_COMMIT={commit}",
        f"MACPASTE_EVIDENCE_RUN_ID={run_id}",
        f"MACPASTE_EVIDENCE_COLLECTOR_START_SHA256={collector_digest}",
        *(f"-only-testing:{selector}" for selector in SELECTORS),
        "test",
    ]
    require(arguments == expected,
            "focused XCTest command differs from the exact source-bound test cohort")


def _test_cases(tree):
    require(type(tree) is dict and type(tree.get("testNodes")) is list,
            "focused XCTest result tree is malformed")
    pending = list(tree["testNodes"])
    cases = []
    while pending:
        node = pending.pop()
        require(type(node) is dict, "focused XCTest test node is malformed")
        if node.get("nodeType") == "Test Case":
            cases.append(node)
        children = node.get("children", [])
        require(type(children) is list, "focused XCTest test children are malformed")
        pending.extend(children)
    return cases


def validate_focused_result(summary, tree):
    require(type(summary) is dict and summary.get("result") == "Passed",
            "focused XCTest summary did not pass")
    cases = _test_cases(tree)
    require(cases and type(summary.get("totalTestCount")) is int
            and summary["totalTestCount"] == len(cases)
            and summary.get("passedTests") == len(cases)
            and summary.get("failedTests") == 0
            and summary.get("skippedTests") == 0
            and summary.get("expectedFailures") == 0,
            "focused XCTest summary has failures, skips, or count drift")
    destinations = summary.get("devicesAndConfigurations")
    require(type(destinations) is list and len(destinations) == 1
            and type(destinations[0]) is dict and type(destinations[0].get("device")) is dict,
            "focused XCTest destination is missing")
    device = destinations[0]["device"]
    require(device.get("platform") == "macOS" and device.get("architecture") == "arm64",
            "focused XCTest destination is not macOS arm64")
    identifiers = [case.get("nodeIdentifier") for case in cases]
    require(all(isinstance(identifier, str) and identifier for identifier in identifiers)
            and len(set(identifiers)) == len(identifiers),
            "focused XCTest tree has missing or duplicate case identifiers")
    require(all(case.get("result") == "Passed" for case in cases),
            "focused XCTest tree has a non-passing case")
    names = {identifier.partition("/")[0] for identifier in identifiers}
    require(names == set(FOCUSED_TEST_CLASSES),
            "focused XCTest result omits a selected class or includes an unselected class")
    require(set(identifiers).issuperset(load_pinned_test_ids()),
            "focused XCTest result is missing a pinned method")
    require(identifiers.count(TEST_IDENTIFIER) == 1,
            "focused XCTest source sentinel did not pass exactly once")


def make_record(commit, run_id, command, xcresult, result_digest, summary, attachment_bytes):
    attachment = strict_json(attachment_bytes.decode("utf-8"))
    return {
        "schemaVersion": 1, "kind": "focused-xctest", "candidateCommit": commit,
        "status": "PASS", "evidenceRunID": run_id, "command": command,
        "exitCode": 0, "xcresult": str(xcresult), "xcresultTreeSha256": result_digest,
        "testCount": summary["totalTestCount"], "failureCount": summary["failedTests"],
        "skippedCount": summary["skippedTests"], "testClasses": list(FOCUSED_TEST_CLASSES),
        "pinnedTestIDsSha256": PINNED_TEST_IDS_SHA256,
        "sourceAttachmentSha256": hashlib.sha256(attachment_bytes).hexdigest(),
        "collectorStartSha256": attachment["collectorStartSha256"],
    }


def verify_record(payload, expected_commit):
    require(type(payload) is dict and set(payload) == EVIDENCE_KEYS,
            "focused XCTest evidence has missing or unexpected fields")
    require(payload["schemaVersion"] == 1 and payload["kind"] == "focused-xctest"
            and payload["status"] == "PASS", "focused XCTest evidence identity mismatch")
    require(isinstance(expected_commit, str) and HEX40.fullmatch(expected_commit) is not None
            and payload["candidateCommit"] == expected_commit,
            "focused XCTest candidate commit mismatch")
    run_id = payload["evidenceRunID"]
    require(isinstance(run_id, str) and run_id and len(run_id) <= 128,
            "focused XCTest run ID is invalid")
    require(payload["exitCode"] == 0 and payload["testClasses"] == list(FOCUSED_TEST_CLASSES),
            "focused XCTest command failed or cohort drifted")
    require(payload["pinnedTestIDsSha256"] == PINNED_TEST_IDS_SHA256,
            "focused XCTest pinned method snapshot differs from evidence")
    load_pinned_test_ids()
    xcresult = physical(pathlib.Path(payload["xcresult"]), directory=True)
    collector_digest = read_collector_start(xcresult.parent, expected_commit, run_id)
    require(payload["collectorStartSha256"] == collector_digest,
            "focused collector start digest mismatch")
    result_digest = FULL.tree_digest(xcresult)
    require(isinstance(payload["xcresultTreeSha256"], str)
            and HEX64.fullmatch(payload["xcresultTreeSha256"]) is not None
            and payload["xcresultTreeSha256"] == result_digest,
            "focused XCTest result tree digest mismatch")
    summary = FULL.xcresult_json(xcresult, "summary")
    tree = FULL.xcresult_json(xcresult, "tests")
    validate_focused_result(summary, tree)
    require(payload["testCount"] == summary["totalTestCount"]
            and payload["failureCount"] == 0 and payload["skippedCount"] == 0,
            "focused XCTest evidence counts differ from result")
    validate_focus_command(payload["command"], expected_commit, run_id,
                           collector_digest, xcresult)
    raw = FULL.exported_source_attachment(xcresult, summary, expected_commit, run_id)
    attachment = strict_json(raw.decode("utf-8"))
    require(attachment["collectorStartSha256"] == collector_digest,
            "focused XCTest source attachment does not match collector start")
    require(isinstance(payload["sourceAttachmentSha256"], str)
            and HEX64.fullmatch(payload["sourceAttachmentSha256"]) is not None
            and payload["sourceAttachmentSha256"] == hashlib.sha256(raw).hexdigest(),
            "focused XCTest source attachment digest mismatch")


def produce_record(directory, commit, run_id):
    require_clean_source_checkout(commit)
    directory = physical(directory, directory=True)
    collector_digest = read_collector_start(directory, commit, run_id)
    xcresult = physical(directory / "focused-suite.xcresult", directory=True)
    command = physical(directory / "command.txt").read_text(encoding="utf-8").strip()
    validate_focus_command(command, commit, run_id, collector_digest, xcresult)
    summary = FULL.xcresult_json(xcresult, "summary")
    tree = FULL.xcresult_json(xcresult, "tests")
    validate_focused_result(summary, tree)
    raw = FULL.exported_source_attachment(xcresult, summary, commit, run_id)
    record = make_record(commit, run_id, command, xcresult, FULL.tree_digest(xcresult),
                         summary, raw)
    verify_record(record, commit)
    return record


def main():
    if len(sys.argv) == 2 and sys.argv[1] == "selectors":
        print("\n".join(SELECTORS))
        return
    if len(sys.argv) != 4 or sys.argv[1] not in ("start", "produce", "verify", "validate-command"):
        raise SystemExit(
            "usage: focused-xctest-evidence.py selectors\n"
            "   or: focused-xctest-evidence.py start|produce EVIDENCE_DIR COMMIT:RUN_ID\n"
            "   or: focused-xctest-evidence.py validate-command COMMAND_FILE COMMIT:RUN_ID\n"
            "   or: focused-xctest-evidence.py verify EVIDENCE_JSON CANDIDATE_COMMIT"
        )
    try:
        if sys.argv[1] == "validate-command":
            commit, separator, run_id = sys.argv[3].partition(":")
            require(separator == ":", "focused collector requires COMMIT:RUN_ID")
            require_clean_source_checkout(commit)
            command_file = physical(pathlib.Path(sys.argv[2]))
            collector_digest = read_collector_start(command_file.parent, commit, run_id)
            validate_focus_command(command_file.read_text(encoding="utf-8").strip(),
                                   commit, run_id, collector_digest,
                                   command_file.parent / "focused-suite.xcresult")
            print("PASS: focused XCTest command has the exact pinned cohort")
            return
        if sys.argv[1] in ("start", "produce"):
            commit, separator, run_id = sys.argv[3].partition(":")
            require(separator == ":", "focused collector requires COMMIT:RUN_ID")
            directory = physical(pathlib.Path(sys.argv[2]), directory=True)
            if sys.argv[1] == "start":
                print(write_collector_start(directory, commit, run_id))
                return
            payload = produce_record(directory, commit, run_id)
            output = directory / "focused-xctest-evidence.json"
            descriptor = os.open(output, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
            with os.fdopen(descriptor, "w", encoding="utf-8") as stream:
                json.dump(payload, stream, ensure_ascii=False, indent=2)
                stream.write("\n")
            print(f"PASS: produced source-bound focused XCTest evidence at {output}")
            return
        payload = strict_json(physical(pathlib.Path(sys.argv[2])).read_text(encoding="utf-8"))
        verify_record(payload, sys.argv[3])
    except (EvidenceError, OSError, UnicodeError, json.JSONDecodeError,
            subprocess.CalledProcessError, TypeError, KeyError, IndexError) as error:
        raise SystemExit(f"Focused XCTest evidence rejected: {error}") from error
    print("PASS: focused XCTest evidence is bound to the candidate source and run")


if __name__ == "__main__":
    main()
