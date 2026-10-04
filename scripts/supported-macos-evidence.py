#!/usr/bin/env python3
"""Produce and verify retained macOS compatibility evidence."""

import hashlib
import argparse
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


TEST_IDENTIFIER = (
    "SupportedMacOSEvidenceTests/"
    "testSupportedMacOSEvidence_isBoundToHostAndCandidate()"
)
ATTACHMENT_KEYS = {
    "schemaVersion", "candidateCommit", "evidenceRunID", "runner", "hostname",
    "architecture", "swVersOutput", "swVersOutputSha256",
}


class EvidenceError(ValueError):
    """A retained artifact does not support the claimed macOS run."""


def require(condition, message):
    if not condition:
        raise EvidenceError(message)


def physical_file(path):
    require(path.is_absolute(), "evidence file path must be absolute")
    try:
        require(stat.S_ISREG(path.lstat().st_mode), "evidence file must be physical")
        require(not any(parent.is_symlink() for parent in path.parents), "evidence parent must be physical")
    except OSError as error:
        raise EvidenceError("evidence file is missing or unreadable") from error
    return path


def validate_host_attachment(attachment, manifest_row, summary, raw_path, commit, run_id, runner):
    """Bind the retained host output to the test that created the attachment."""
    require(type(attachment) is dict and set(attachment) == ATTACHMENT_KEYS,
            "host attachment has missing or unexpected fields")
    require(attachment["schemaVersion"] == 1, "host attachment schema version mismatch")
    require(re.fullmatch(r"[0-9a-f]{40}", commit) is not None, "candidate commit is malformed")
    require(attachment["candidateCommit"] == commit, "host attachment candidate commit mismatch")
    require(isinstance(run_id, str) and run_id and attachment["evidenceRunID"] == run_id,
            "host attachment run ID mismatch")
    require(runner in ("macos-14", "macos-15") and attachment["runner"] == runner,
            "host attachment runner mismatch")
    require(isinstance(attachment["hostname"], str) and attachment["hostname"].strip(),
            "host attachment hostname is missing")
    require(attachment["architecture"] == "arm64", "host attachment architecture mismatch")

    raw = physical_file(pathlib.Path(raw_path)).read_bytes()
    require(isinstance(attachment["swVersOutput"], str)
            and attachment["swVersOutput"].encode("utf-8") == raw,
            "host attachment raw sw_vers output mismatch")
    require(attachment["swVersOutputSha256"] == hashlib.sha256(raw).hexdigest(),
            "host attachment raw sw_vers SHA-256 mismatch")

    require(type(manifest_row) is dict and manifest_row.get("testIdentifier") == TEST_IDENTIFIER,
            "attachment manifest test identifier mismatch")
    attached = manifest_row.get("attachments")
    require(type(attached) is list and len(attached) == 1 and type(attached[0]) is dict,
            "expected one retained host attachment")
    item = attached[0]
    require(item.get("isAssociatedWithFailure") is False,
            "host attachment was associated with a test failure")
    require(re.fullmatch(r"Supported macOS host evidence_[0-9]+_[^/\\]+\.json",
                         str(item.get("suggestedHumanReadableName", ""))) is not None,
            "host attachment name mismatch")
    require(isinstance(item.get("exportedFileName"), str)
            and re.fullmatch(r"[A-Za-z0-9._-]+\.json", item["exportedFileName"]) is not None,
            "host attachment exported file name is unsafe")
    destinations = summary.get("devicesAndConfigurations") if type(summary) is dict else None
    require(type(destinations) is list and len(destinations) == 1 and type(destinations[0]) is dict,
            "xcresult must identify one host destination")
    device = destinations[0].get("device")
    require(type(device) is dict and isinstance(device.get("deviceId"), str)
            and device["deviceId"] == item.get("deviceId"),
            "attachment device does not match xcresult destination")


def merge_records(first, second, commit):
    """Combine one macOS 14 and one macOS 15 run without losing identity."""
    require(type(first) is dict and type(second) is dict, "supported-macOS runs must be records")
    runs = sorted((first, second), key=lambda run: run.get("macOS", ""))
    require([run.get("macOS") for run in runs] == ["14", "15"],
            "supported-macOS runs must cover 14 and 15 exactly once")
    require(all(run.get("candidateCommit") == commit for run in runs),
            "supported-macOS run candidate commits differ")
    run_ids = [run.get("evidenceRunID") for run in runs]
    require(all(isinstance(run_id, str) and run_id for run_id in run_ids) and len(set(run_ids)) == 2,
            "supported-macOS runs must have unique nonempty IDs")
    return {"schemaVersion": 1, "kind": "supported-macos", "candidateCommit": commit,
            "status": "PASS", "runs": runs}


RUN_KEYS = {
    "schemaVersion", "kind", "candidateCommit", "evidenceRunID", "runner",
    "status", "macOS", "commandFile", "commandSha256", "exitCode",
    "xcresult", "xcresultTreeSha256", "hostname", "swVers", "swVersOutput",
    "swVersOutputSha256", "scheme", "destination", "xcresultTarget",
    "hostAttachment", "hostAttachmentSha256", "attachmentDeviceID",
    "builds",
}
MERGED_RUN_KEYS = (RUN_KEYS - {"schemaVersion", "kind", "commandSha256"}) | {"command", "runEvidence"}
HEX40 = re.compile(r"[0-9a-f]{40}\Z")
HEX64 = re.compile(r"[0-9a-f]{64}\Z")
SAFE_RUN_ID = re.compile(r"[A-Za-z0-9._-]{1,128}\Z")


def strict_json(raw):
    def unique_keys(pairs):
        result = {}
        for key, value in pairs:
            require(key not in result, "duplicate JSON key")
            result[key] = value
        return result
    return json.loads(raw, object_pairs_hook=unique_keys)


def physical_directory(path):
    require(path.is_absolute(), "evidence directory path must be absolute")
    try:
        require(stat.S_ISDIR(path.lstat().st_mode), "evidence directory must be physical")
        require(not any(parent.is_symlink() for parent in path.parents), "evidence parent must be physical")
    except OSError as error:
        raise EvidenceError("evidence directory is missing or unreadable") from error
    return path


def relative_file(directory, name):
    require(isinstance(name, str) and re.fullmatch(r"[A-Za-z0-9._-]+", name),
            "evidence path is not a safe relative file name")
    return physical_file(directory / name)


def digest_file(path):
    digest = hashlib.sha256()
    with physical_file(path).open("rb") as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def tree_digest(path):
    physical_directory(path)
    tool = pathlib.Path(__file__).with_name("release-candidate-app-tree-digest.py")
    result = subprocess.run([sys.executable, str(tool), str(path)], capture_output=True, text=True)
    require(result.returncode == 0 and HEX64.fullmatch(result.stdout.strip()) is not None,
            "xcresult tree digest failed")
    return result.stdout.strip()


def run_xcresult(arguments, output_path=None):
    command = ["/usr/bin/xcrun", "xcresulttool", *arguments]
    if output_path is not None:
        command += ["--output-path", str(output_path)]
    result = subprocess.run(command, capture_output=True, text=True)
    require(result.returncode == 0, "xcresulttool could not inspect the retained result")
    if output_path is None:
        try:
            return strict_json(result.stdout)
        except (UnicodeError, json.JSONDecodeError) as error:
            raise EvidenceError("xcresulttool returned malformed JSON") from error
    return None


def host_verifier():
    path = pathlib.Path(__file__).with_name("supported-macos-host-evidence.py")
    specification = importlib.util.spec_from_file_location("supported_macos_host_evidence", path)
    require(specification is not None and specification.loader is not None,
            "host evidence verifier is unavailable")
    module = importlib.util.module_from_spec(specification)
    specification.loader.exec_module(module)
    return module


def validate_command(command, xcresult, summary, commit):
    require(isinstance(command, str) and command.endswith("\n") and command.count("\n") == 1,
            "XCTest command file must contain exactly one command line")
    try:
        tokens = shlex.split(command)
    except ValueError as error:
        raise EvidenceError("XCTest command line is malformed") from error
    require(tokens and pathlib.Path(tokens[0]).name == "xcodebuild" and tokens[-1] == "test",
            "XCTest command must invoke xcodebuild test")
    source_token = f"MACPASTE_EVIDENCE_SOURCE_COMMIT={commit}"
    require(tokens.count(source_token) == 1
            and len([token for token in tokens
                     if token.startswith("MACPASTE_EVIDENCE_SOURCE_COMMIT=")]) == 1,
            "XCTest command source commit is missing or conflicting")
    for option, expected in (("-scheme", "MacPasteHistory"),
                             ("-destination", "platform=macOS,arch=arm64"),
                             ("-resultBundlePath", str(xcresult))):
        positions = [index for index, token in enumerate(tokens) if token == option]
        require(len(positions) == 1 and positions[0] + 1 < len(tokens)
                and tokens[positions[0] + 1] == expected,
                f"XCTest command has an invalid {option} argument")
    verifier = host_verifier()
    try:
        verifier.verify_complete_suite(summary, command)
    except verifier.HostEvidenceError as error:
        raise EvidenceError(str(error)) from error


def inspect_build(directory, configuration, test_summary):
    stem = configuration.lower()
    xcresult = physical_directory(directory / f"{stem}.xcresult")
    command_path = physical_file(directory / f"{stem}-command.txt")
    command = command_path.read_text(encoding="utf-8")
    require(command.endswith("\n") and command.count("\n") == 1,
            f"{configuration} command file must contain one newline-terminated command")
    try:
        tokens = shlex.split(command)
    except ValueError as error:
        raise EvidenceError(f"{configuration} build command is malformed") from error
    require(tokens and pathlib.Path(tokens[0]).name == "xcodebuild" and tokens[-1] == "build",
            f"{configuration} command must invoke xcodebuild build")
    for option, expected in (("-project", "MacPasteHistory.xcodeproj"),
                             ("-scheme", "MacPasteHistory"),
                             ("-destination", "platform=macOS,arch=arm64"),
                             ("-configuration", configuration),
                             ("-resultBundlePath", str(xcresult))):
        positions = [index for index, token in enumerate(tokens) if token == option]
        require(len(positions) == 1 and positions[0] + 1 < len(tokens)
                and tokens[positions[0] + 1] == expected,
                f"{configuration} build command has invalid {option}")
    result = run_xcresult(["get", "build-results", "--path", str(xcresult)])
    require(type(result) is dict and result.get("actionTitle") == 'Build "MacPasteHistory"'
            and result.get("status") == "succeeded"
            and type(result.get("errorCount")) is int and result["errorCount"] == 0
            and result.get("errors") == [],
            f"{configuration} build result is missing or failed")
    test_destinations = test_summary.get("devicesAndConfigurations", [])
    require(type(test_destinations) is list and len(test_destinations) == 1
            and type(test_destinations[0]) is dict,
            "XCTest destination is missing")
    test_device = test_destinations[0].get("device")
    build_device = result.get("destination")
    require(type(test_device) is dict and type(build_device) is dict
            and all(build_device.get(key) == test_device.get(key)
                    for key in ("architecture", "platform", "osVersion", "osBuildNumber", "deviceId"))
            and build_device.get("architecture") == "arm64"
            and build_device.get("platform") == "macOS",
            f"{configuration} build destination differs from XCTest host")
    return {"configuration": configuration, "commandFile": command_path.name,
            "commandSha256": digest_file(command_path), "xcresult": xcresult.name,
            "xcresultTreeSha256": tree_digest(xcresult),
            "scheme": "MacPasteHistory", "destination": "platform=macOS,arch=arm64",
            "exitCode": 0, "actionTitle": result["actionTitle"], "status": result["status"],
            "destinationDeviceID": build_device["deviceId"]}


def validate_test_tree(tests):
    found = []

    def visit(value, owner=False):
        if isinstance(value, dict):
            owner = owner or (value.get("nodeType") == "Unit test bundle"
                              and value.get("name") == "MacPasteHistoryTests")
            if value.get("nodeType") == "Test Case" and value.get("nodeIdentifier") == TEST_IDENTIFIER:
                found.append((owner, value.get("result")))
            for child in value.values():
                visit(child, owner)
        elif isinstance(value, list):
            for child in value:
                visit(child, owner)

    visit(tests)
    require(found == [(True, "Passed")], "host evidence XCTest was not uniquely passed")


def inspect_result(directory, commit, run_id, runner, command_path):
    require(HEX40.fullmatch(commit) is not None, "candidate commit is malformed")
    require(SAFE_RUN_ID.fullmatch(run_id) is not None, "run ID is malformed")
    require(runner in ("macos-14", "macos-15"), "runner must be macos-14 or macos-15")
    directory = physical_directory(directory)
    raw_path = physical_file(directory / "sw-vers.txt")
    xcresult = physical_directory(directory / "tests.xcresult")
    command_path = physical_file(command_path)
    require(command_path.parent == directory, "command file must belong to evidence directory")
    require(command_path.name == "command.txt", "command file must be command.txt")
    command = command_path.read_text(encoding="utf-8")
    summary = run_xcresult(["get", "test-results", "summary", "--path", str(xcresult)])
    tests = run_xcresult(["get", "test-results", "tests", "--path", str(xcresult)])
    validate_command(command, xcresult, summary, commit)
    validate_test_tree(tests)
    builds = {configuration: inspect_build(directory, configuration, summary)
              for configuration in ("Debug", "Release")}
    with tempfile.TemporaryDirectory(prefix="supported-macos-export-") as temporary:
        exported = pathlib.Path(temporary).resolve() / "exported"
        run_xcresult(["export", "attachments", "--path", str(xcresult),
                      "--test-id", TEST_IDENTIFIER], exported)
        manifest = strict_json(physical_file(exported / "manifest.json").read_text(encoding="utf-8"))
        require(type(manifest) is list and len(manifest) == 1, "host attachment export is not unique")
        row = manifest[0]
        item = row.get("attachments", [{}])[0] if type(row) is dict and type(row.get("attachments")) is list and row["attachments"] else {}
        name = item.get("exportedFileName") if type(item) is dict else None
        attachment_path = relative_file(exported, name)
        attachment_bytes = attachment_path.read_bytes()
        attachment = strict_json(attachment_bytes.decode("utf-8"))
        validate_host_attachment(attachment, row, summary, raw_path, commit, run_id, runner)
    raw = raw_path.read_bytes()
    verifier = host_verifier()
    try:
        match = verifier.SW_VERS_PATTERN.fullmatch(raw.decode("utf-8"))
        require(match is not None, "raw sw_vers output is malformed")
        verifier.verify_host_identity({"macOS": runner.removeprefix("macos-"),
                                       "swVers": match.group(1), "swVersOutput": str(raw_path),
                                       "swVersOutputSha256": hashlib.sha256(raw).hexdigest()}, summary)
    except verifier.HostEvidenceError as error:
        raise EvidenceError(str(error)) from error
    record = {"schemaVersion": 1, "kind": "supported-macos-run", "candidateCommit": commit,
              "evidenceRunID": run_id, "runner": runner, "status": "PASS",
              "macOS": runner.removeprefix("macos-"), "commandFile": "command.txt",
              "commandSha256": digest_file(command_path), "exitCode": 0,
              "xcresult": "tests.xcresult", "xcresultTreeSha256": tree_digest(xcresult),
              "hostname": attachment["hostname"], "swVers": match.group(1),
              "swVersOutput": "sw-vers.txt", "swVersOutputSha256": hashlib.sha256(raw).hexdigest(),
              "scheme": "MacPasteHistory", "destination": "platform=macOS,arch=arm64",
              "xcresultTarget": "tests.xcresult", "hostAttachment": "host-attachment.json",
              "hostAttachmentSha256": hashlib.sha256(attachment_bytes).hexdigest(),
              "attachmentDeviceID": row["attachments"][0]["deviceId"], "builds": builds}
    return record, attachment_bytes, command


def write_exclusive(path, data):
    require(path.is_absolute(), "output path must be absolute")
    physical_directory(path.parent)
    descriptor = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
    with os.fdopen(descriptor, "wb") as destination:
        destination.write(data)


def json_bytes(value):
    return (json.dumps(value, indent=2, sort_keys=True, ensure_ascii=False) + "\n").encode("utf-8")


def check_checkout(commit):
    repository = pathlib.Path(__file__).resolve().parent.parent
    head = subprocess.run(["/usr/bin/git", "-C", str(repository), "rev-parse", "HEAD"],
                          capture_output=True, text=True)
    require(head.returncode == 0 and head.stdout.strip() == commit,
            "candidate commit is not the checked-out source")
    checkout = subprocess.run(["/usr/bin/git", "-C", str(repository), "status", "--porcelain"],
                              capture_output=True, text=True)
    require(checkout.returncode == 0 and not checkout.stdout.strip(),
            "candidate checkout has local changes")


def produce_run(directory, commit, run_id, runner, command_path):
    check_checkout(commit)
    record, attachment, _ = inspect_result(directory, commit, run_id, runner, command_path)
    check_checkout(commit)
    attachment_path = directory / "host-attachment.json"
    write_exclusive(attachment_path, attachment)
    try:
        write_exclusive(directory / "run-evidence.json", json_bytes(record))
    except Exception:
        attachment_path.unlink()
        raise
    return record


def verify_run(directory):
    directory = physical_directory(directory)
    record_path = physical_file(directory / "run-evidence.json")
    record = strict_json(record_path.read_text(encoding="utf-8"))
    require(type(record) is dict and set(record) == RUN_KEYS,
            "run evidence has missing or unexpected fields")
    require(record["schemaVersion"] == 1 and record["kind"] == "supported-macos-run"
            and record["status"] == "PASS" and type(record["exitCode"]) is int
            and record["exitCode"] == 0, "run evidence identity or result mismatch")
    expected, attachment, command = inspect_result(
        directory, record["candidateCommit"], record["evidenceRunID"],
        record["runner"], relative_file(directory, record["commandFile"]))
    require(record == expected, "run evidence does not match retained files")
    require(relative_file(directory, record["hostAttachment"]).read_bytes() == attachment,
            "retained host attachment differs from xcresult export")
    merged = {key: value for key, value in record.items()
              if key not in ("schemaVersion", "kind", "commandSha256")}
    for key in ("commandFile", "xcresult", "xcresultTarget", "swVersOutput", "hostAttachment"):
        merged[key] = str(directory / record[key])
    merged["builds"] = {}
    for configuration in ("Debug", "Release"):
        build = dict(record["builds"][configuration])
        build["commandFile"] = str(directory / build["commandFile"])
        build["xcresult"] = str(directory / build["xcresult"])
        merged["builds"][configuration] = build
    merged["command"] = command.strip()
    merged["runEvidence"] = str(record_path)
    require(set(merged) == MERGED_RUN_KEYS, "merged run schema mismatch")
    return merged


def merge(macos14, macos15, output):
    first, second = verify_run(macos14), verify_run(macos15)
    require(first["runner"] == "macos-14" and second["runner"] == "macos-15",
            "run directories are not ordered macos-14 and macos-15")
    require(first["candidateCommit"] == second["candidateCommit"],
            "supported-macOS run candidate commits differ")
    merged = merge_records(first, second, first["candidateCommit"])
    write_exclusive(output, json_bytes(merged))
    return merged


def verify(evidence_path, commit):
    evidence_path = physical_file(evidence_path)
    stored = strict_json(evidence_path.read_text(encoding="utf-8"))
    require(type(stored) is dict and set(stored) == {"schemaVersion", "kind", "candidateCommit", "status", "runs"},
            "supported-macOS evidence has missing or unexpected fields")
    require(stored["candidateCommit"] == commit and HEX40.fullmatch(commit) is not None,
            "supported-macOS evidence candidate commit mismatch")
    require(type(stored["runs"]) is list and len(stored["runs"]) == 2,
            "supported-macOS evidence requires two runs")
    runs = []
    for run in stored["runs"]:
        require(type(run) is dict and set(run) == MERGED_RUN_KEYS,
                "merged run has missing or unexpected fields")
        run_path = physical_file(pathlib.Path(run["runEvidence"]))
        runs.append(verify_run(run_path.parent))
    require(stored == merge_records(runs[0], runs[1], commit),
            "supported-macOS evidence differs from re-exported xcresult data")
    return stored


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    subcommands = parser.add_subparsers(dest="command", required=True)
    produce = subcommands.add_parser("produce-run")
    produce.add_argument("--evidence-dir", type=pathlib.Path, required=True)
    produce.add_argument("--candidate-commit", required=True)
    produce.add_argument("--run-id", required=True)
    produce.add_argument("--runner", required=True)
    produce.add_argument("--command-file", type=pathlib.Path, required=True)
    combine = subcommands.add_parser("merge")
    combine.add_argument("--macos-14", type=pathlib.Path, required=True)
    combine.add_argument("--macos-15", type=pathlib.Path, required=True)
    combine.add_argument("--output", type=pathlib.Path, required=True)
    check = subcommands.add_parser("verify")
    check.add_argument("evidence_json", type=pathlib.Path)
    check.add_argument("commit")
    args = parser.parse_args(argv)
    try:
        if args.command == "produce-run":
            produce_run(args.evidence_dir, args.candidate_commit, args.run_id,
                        args.runner, args.command_file)
        elif args.command == "merge":
            merge(args.macos_14, args.macos_15, args.output)
        else:
            verify(args.evidence_json, args.commit)
    except (EvidenceError, OSError, UnicodeError, json.JSONDecodeError, TypeError) as error:
        parser.exit(1, f"supported-macOS evidence failed: {error}\n")


if __name__ == "__main__":
    main()
