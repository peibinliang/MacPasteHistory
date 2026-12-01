#!/usr/bin/env python3
"""Verify a complete XCTest run against its retained source-identity attachment."""

import hashlib
import importlib.util
import json
import os
import pathlib
import re
import shlex
import stat
import subprocess
import sys
import tempfile


ROOT = pathlib.Path(__file__).resolve().parent.parent
TEST_IDENTIFIER = (
    "FullXCTestEvidenceTests/testFullXCTestEvidence_isBoundToSourceCommitAndRunID()"
)
HEX40 = re.compile(r"[0-9a-f]{40}\Z")
HEX64 = re.compile(r"[0-9a-f]{64}\Z")
ATTACHMENT_KEYS = {
    "schemaVersion", "candidateCommit", "sourceCommit", "collectorStartSha256", "evidenceRunID",
}
COLLECTOR_START_KEYS = {
    "schemaVersion", "kind", "candidateCommit", "evidenceRunID", "command", "sourceRoot",
    "collectorNonce",
}
EVIDENCE_KEYS = {
    "schemaVersion", "kind", "candidateCommit", "status", "evidenceRunID", "command",
    "exitCode", "xcresult", "xcresultTreeSha256", "testCount", "failureCount",
    "skippedCount", "sourceAttachmentSha256", "collectorStartSha256",
}


class EvidenceError(ValueError):
    """Retained XCTest evidence does not prove the claimed source and run."""


def require(condition, message):
    if not condition:
        raise EvidenceError(message)


def strict_json(value):
    def unique_pairs(pairs):
        result = {}
        for key, item in pairs:
            require(key not in result, "evidence JSON contains duplicate keys")
            result[key] = item
        return result
    return json.loads(value, object_pairs_hook=unique_pairs)


def physical(path, directory=False):
    require(path.is_absolute(), "evidence path must be absolute")
    try:
        mode = path.lstat().st_mode
        require(stat.S_ISDIR(mode) if directory else stat.S_ISREG(mode), "evidence path is not physical")
        require(not any(parent.is_symlink() for parent in path.parents), "evidence parent is symlinked")
    except OSError as error:
        raise EvidenceError("evidence path is missing") from error
    return path


def command_json(arguments):
    completed = subprocess.run(arguments, capture_output=True, text=True, check=False)
    require(completed.returncode == 0, "xcresulttool rejected the retained result")
    try:
        return strict_json(completed.stdout)
    except (UnicodeError, json.JSONDecodeError) as error:
        raise EvidenceError("xcresulttool returned malformed JSON") from error


def xcresult_json(path, leaf):
    return command_json(["/usr/bin/xcrun", "xcresulttool", "get", "test-results", leaf,
                         "--path", str(path)])


def host_verifier():
    source = ROOT / "scripts/supported-macos-host-evidence.py"
    spec = importlib.util.spec_from_file_location("supported_macos_host_evidence", source)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def validate_source_attachment(attachment, manifest_row, summary, commit, run_id):
    require(type(attachment) is dict and set(attachment) == ATTACHMENT_KEYS,
            "source attachment has missing or unexpected fields")
    require(attachment["schemaVersion"] == 2, "source attachment schema mismatch")
    require(isinstance(commit, str) and HEX40.fullmatch(commit) is not None,
            "candidate commit is malformed")
    require(attachment["candidateCommit"] == commit and attachment["sourceCommit"] == commit,
            "XCTest source commit differs from the candidate")
    require(isinstance(attachment["collectorStartSha256"], str)
            and HEX64.fullmatch(attachment["collectorStartSha256"]) is not None,
            "XCTest collector start digest is invalid")
    require(isinstance(run_id, str) and run_id and attachment["evidenceRunID"] == run_id,
            "XCTest run ID differs from the evidence record")

    require(type(manifest_row) is dict and manifest_row.get("testIdentifier") == TEST_IDENTIFIER,
            "source attachment belongs to the wrong test")
    attachments = manifest_row.get("attachments")
    require(type(attachments) is list and len(attachments) == 1 and type(attachments[0]) is dict,
            "expected exactly one source attachment")
    item = attachments[0]
    require(item.get("isAssociatedWithFailure") is False,
            "source attachment is associated with a test failure")
    require(re.fullmatch(r"Full XCTest source evidence_[0-9]+_[^/\\]+\.json",
                         str(item.get("suggestedHumanReadableName", ""))) is not None,
            "source attachment name is unexpected")
    require(re.fullmatch(r"[A-Za-z0-9._-]+\.json", str(item.get("exportedFileName", ""))) is not None,
            "source attachment file name is unsafe")
    destinations = summary.get("devicesAndConfigurations") if type(summary) is dict else None
    require(type(destinations) is list and len(destinations) == 1 and type(destinations[0]) is dict,
            "complete XCTest must identify one destination")
    device = destinations[0].get("device")
    require(type(device) is dict and isinstance(device.get("deviceId"), str)
            and device["deviceId"] == item.get("deviceId"),
            "source attachment device differs from the result destination")


def validate_evidence_test_tree(tree):
    require(type(tree) is dict and type(tree.get("testNodes")) is list,
            "complete XCTest test tree is malformed")
    matching = []
    pending = list(tree["testNodes"])
    while pending:
        node = pending.pop()
        require(type(node) is dict, "complete XCTest test node is malformed")
        if node.get("nodeType") == "Test Case" and node.get("nodeIdentifier") == TEST_IDENTIFIER:
            matching.append(node)
        children = node.get("children", [])
        require(type(children) is list, "complete XCTest test children are malformed")
        pending.extend(children)
    require(len(matching) == 1 and matching[0].get("result") == "Passed",
            "source-evidence XCTest case must pass exactly once")


def validate_export_manifest(manifest, summary, commit, run_id):
    require(type(manifest) is list and len(manifest) == 1 and type(manifest[0]) is dict,
            "source attachment export is not unique")
    row = manifest[0]
    attachments = row.get("attachments")
    require(type(attachments) is list and len(attachments) == 1 and type(attachments[0]) is dict,
            "source attachment export is malformed")
    item = attachments[0]
    require(isinstance(item.get("exportedFileName"), str),
            "source attachment export file name is missing")
    return row, item["exportedFileName"]


def exported_source_attachment(xcresult, summary, commit, run_id):
    with tempfile.TemporaryDirectory(prefix="full-xctest-export-") as temporary:
        exported = pathlib.Path(temporary).resolve() / "exported"
        completed = subprocess.run([
            "/usr/bin/xcrun", "xcresulttool", "export", "attachments", "--path", str(xcresult),
            "--test-id", TEST_IDENTIFIER, "--output-path", str(exported),
        ], capture_output=True, text=True, check=False)
        require(completed.returncode == 0, "xcresult attachment export failed")
        manifest = strict_json(physical(exported / "manifest.json").read_text(encoding="utf-8"))
        row, name = validate_export_manifest(manifest, summary, commit, run_id)
        require(isinstance(name, str) and re.fullmatch(r"[A-Za-z0-9._-]+\.json", name),
                "source attachment export name is unsafe")
        raw = physical(exported / name).read_bytes()
        try:
            attachment = strict_json(raw.decode("utf-8"))
        except (UnicodeError, json.JSONDecodeError) as error:
            raise EvidenceError("source attachment is not strict JSON") from error
        validate_source_attachment(attachment, row, summary, commit, run_id)
        return raw


def make_record(commit, run_id, command, xcresult, tree_digest, summary, attachment_bytes):
    attachment = strict_json(attachment_bytes.decode("utf-8"))
    return {
        "schemaVersion": 1, "kind": "full-xctest", "candidateCommit": commit,
        "status": "PASS", "evidenceRunID": run_id, "command": command,
        "exitCode": 0, "xcresult": xcresult, "xcresultTreeSha256": tree_digest,
        "testCount": summary["totalTestCount"], "failureCount": summary["failedTests"],
        "skippedCount": summary["skippedTests"],
        "sourceAttachmentSha256": hashlib.sha256(attachment_bytes).hexdigest(),
        "collectorStartSha256": attachment["collectorStartSha256"],
    }


def tree_digest(path):
    return subprocess.check_output(
        [str(ROOT / "scripts/release-candidate-app-tree-digest.py"), str(path)], text=True,
    ).strip()


def require_clean_source_checkout(commit):
    require(isinstance(commit, str) and HEX40.fullmatch(commit) is not None,
            "candidate commit is malformed")
    try:
        head = subprocess.check_output(
            ["git", "-C", str(ROOT), "rev-parse", "HEAD"], text=True,
        ).strip()
        changes = subprocess.check_output(
            ["git", "-C", str(ROOT), "status", "--porcelain", "--untracked-files=all"],
            text=True,
        )
    except subprocess.CalledProcessError as error:
        raise EvidenceError("source checkout could not be verified") from error
    require(head == commit and not changes, "source checkout is not clean candidate")


def validate_collector_start(receipt, commit, run_id, command):
    require(type(receipt) is dict and set(receipt) == COLLECTOR_START_KEYS,
            "collector start receipt has missing or unexpected fields")
    require(receipt["schemaVersion"] == 1 and receipt["kind"] == "full-xctest-collector-start",
            "collector start receipt identity mismatch")
    require(receipt["candidateCommit"] == commit and receipt["evidenceRunID"] == run_id,
            "collector start candidate or run mismatch")
    require(receipt["sourceRoot"] == str(ROOT) and receipt["command"] == command,
            "collector start source or command mismatch")
    require(isinstance(receipt["collectorNonce"], str)
            and re.fullmatch(r"[0-9a-f]{32}", receipt["collectorNonce"]) is not None,
            "collector start nonce is invalid")


def read_collector_start(directory, commit, run_id):
    try:
        raw = physical(directory / "collector-start.json").read_bytes()
    except EvidenceError as error:
        raise EvidenceError("collector start receipt is missing") from error
    try:
        receipt = strict_json(raw.decode("utf-8"))
    except (UnicodeError, json.JSONDecodeError) as error:
        raise EvidenceError("collector start receipt is malformed") from error
    validate_collector_start(receipt, commit, run_id, "xcodebuild test")
    return hashlib.sha256(raw).hexdigest()


def write_collector_start(directory, commit, run_id):
    require_clean_source_checkout(commit)
    directory = physical(directory, directory=True)
    require(isinstance(run_id, str) and run_id and len(run_id) <= 128,
            "evidence run ID is invalid")
    receipt = {
        "schemaVersion": 1, "kind": "full-xctest-collector-start",
        "candidateCommit": commit, "evidenceRunID": run_id,
        "command": "xcodebuild test", "sourceRoot": str(ROOT),
        "collectorNonce": os.urandom(16).hex(),
    }
    raw = (json.dumps(receipt, sort_keys=True, separators=(",", ":")) + "\n").encode("utf-8")
    output = directory / "collector-start.json"
    descriptor = os.open(output, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
    with os.fdopen(descriptor, "wb") as stream:
        stream.write(raw)
    return hashlib.sha256(raw).hexdigest()


def verify_record(payload, expected_commit):
    require(type(payload) is dict and set(payload) == EVIDENCE_KEYS,
            "full XCTest evidence has missing or unexpected fields")
    require(payload["schemaVersion"] == 1 and payload["kind"] == "full-xctest"
            and payload["status"] == "PASS", "full XCTest evidence identity mismatch")
    require(isinstance(expected_commit, str) and HEX40.fullmatch(expected_commit) is not None
            and payload["candidateCommit"] == expected_commit,
            "full XCTest evidence candidate commit mismatch")
    run_id = payload["evidenceRunID"]
    require(isinstance(run_id, str) and run_id and len(run_id) <= 128,
            "full XCTest evidence run ID is invalid")
    require(payload["exitCode"] == 0, "complete XCTest command did not succeed")
    xcresult = physical(pathlib.Path(payload["xcresult"]), directory=True)
    collector_start_digest = read_collector_start(xcresult.parent, expected_commit, run_id)
    require(payload["collectorStartSha256"] == collector_start_digest,
            "collector start digest differs from evidence record")
    digest = tree_digest(xcresult)
    require(isinstance(payload["xcresultTreeSha256"], str)
            and HEX64.fullmatch(payload["xcresultTreeSha256"]) is not None
            and digest == payload["xcresultTreeSha256"],
            "complete XCTest result tree digest mismatch")
    summary = xcresult_json(xcresult, "summary")
    tree = xcresult_json(xcresult, "tests")
    verifier = host_verifier()
    try:
        verifier.verify_release_full_suite(
            summary, payload["command"], payload["testCount"],
            payload["failureCount"], payload["skippedCount"],
            skipped_test_ids=verifier.skipped_test_ids_from_tree(tree),
        )
    except verifier.HostEvidenceError as error:
        raise EvidenceError(str(error)) from error
    validate_evidence_test_tree(tree)
    try:
        command = shlex.split(payload["command"])
    except (TypeError, ValueError) as error:
        raise EvidenceError("complete XCTest command is malformed") from error
    require(command.count(f"MACPASTE_EVIDENCE_SOURCE_COMMIT={expected_commit}") == 1
            and command.count(f"MACPASTE_EVIDENCE_RUN_ID={run_id}") == 1
            and command.count(f"MACPASTE_EVIDENCE_COLLECTOR_START_SHA256={collector_start_digest}") == 1,
            "complete XCTest command lacks exact source and run build settings")
    raw = exported_source_attachment(xcresult, summary, expected_commit, run_id)
    attachment = strict_json(raw.decode("utf-8"))
    require(attachment["collectorStartSha256"] == collector_start_digest,
            "XCTest attachment does not match collector start receipt")
    require(isinstance(payload["sourceAttachmentSha256"], str)
            and HEX64.fullmatch(payload["sourceAttachmentSha256"]) is not None
            and hashlib.sha256(raw).hexdigest() == payload["sourceAttachmentSha256"],
            "source attachment digest mismatch")


def produce_record(directory, commit, run_id):
    require_clean_source_checkout(commit)
    directory = physical(directory, directory=True)
    require(isinstance(commit, str) and HEX40.fullmatch(commit) is not None,
            "candidate commit is malformed")
    require(isinstance(run_id, str) and run_id and len(run_id) <= 128,
            "evidence run ID is invalid")
    read_collector_start(directory, commit, run_id)
    xcresult = physical(directory / "full-suite.xcresult", directory=True)
    command = physical(directory / "command.txt").read_text(encoding="utf-8").strip()
    summary = xcresult_json(xcresult, "summary")
    tree = xcresult_json(xcresult, "tests")
    validate_evidence_test_tree(tree)
    attachment = exported_source_attachment(xcresult, summary, commit, run_id)
    record = make_record(commit, run_id, command, str(xcresult), tree_digest(xcresult), summary, attachment)
    verify_record(record, commit)
    return record


def main():
    if len(sys.argv) != 4 or sys.argv[1] not in ("start", "produce", "verify"):
        raise SystemExit(
            "usage: full-xctest-evidence.py start|produce EVIDENCE_DIR CANDIDATE_COMMIT:RUN_ID\n"
            "   or: full-xctest-evidence.py verify EVIDENCE_JSON CANDIDATE_COMMIT"
        )
    try:
        if sys.argv[1] in ("start", "produce"):
            commit, separator, run_id = sys.argv[3].partition(":")
            require(separator == ":", "collector requires COMMIT:RUN_ID")
            directory = physical(pathlib.Path(sys.argv[2]), directory=True)
            if sys.argv[1] == "start":
                print(write_collector_start(directory, commit, run_id))
                return
            payload = produce_record(directory, commit, run_id)
            output = directory / "full-xctest-evidence.json"
            descriptor = os.open(output, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
            with os.fdopen(descriptor, "w", encoding="utf-8") as stream:
                json.dump(payload, stream, ensure_ascii=False, indent=2)
                stream.write("\n")
            print(f"PASS: produced source-bound complete XCTest evidence at {output}")
            return
        payload = strict_json(physical(pathlib.Path(sys.argv[2])).read_text(encoding="utf-8"))
        verify_record(payload, sys.argv[3])
    except (EvidenceError, OSError, UnicodeError, json.JSONDecodeError,
            subprocess.CalledProcessError, TypeError, KeyError) as error:
        raise SystemExit(f"Full XCTest evidence rejected: {error}") from error
    print("PASS: complete XCTest evidence is bound to the candidate source and run")


if __name__ == "__main__":
    main()
