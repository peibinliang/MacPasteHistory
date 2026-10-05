#!/usr/bin/env python3
"""Collect and independently verify source-bound V1.1 application build evidence.

This is a local release gate, not a cryptographic attestation against an active
same-UID adversary who can replace all retained evidence and its verifier.
"""

import argparse
import hashlib
import json
import os
import pathlib
import plistlib
import re
import shlex
import shutil
import stat
import subprocess
import sys
import uuid


ROOT = pathlib.Path(__file__).resolve().parent.parent
HEX40 = re.compile(r"[0-9a-f]{40}\Z")
HEX64 = re.compile(r"[0-9a-f]{64}\Z")
RUN_ID = re.compile(r"[A-Za-z0-9._-]{1,128}\Z")
KINDS = {"debug-build": ("Debug", "platform=macOS,arch=arm64", ["arm64"]),
         "universal-release-build": ("Release", "generic/platform=macOS", ["arm64", "x86_64"])}
START_KEYS = {"schemaVersion", "kind", "candidateCommit", "evidenceRunID", "buildKind",
              "sourceRoot", "collectorNonce"}
RECORD_KEYS = {"schemaVersion", "kind", "candidateCommit", "status", "evidenceRunID",
               "configuration", "command", "commandFile", "commandSha256",
               "collectorStartSha256", "exitCode", "xcresult", "xcresultTreeSha256",
               "app", "appTreeSha256", "bundleIdentifier", "version", "build",
               "architectures"}


class EvidenceError(ValueError):
    """Retained build data cannot prove its claimed source and product."""


def require(condition, message):
    if not condition:
        raise EvidenceError(message)


def strict_json(raw):
    def unique_pairs(pairs):
        result = {}
        for key, value in pairs:
            require(key not in result, "duplicate evidence JSON key")
            result[key] = value
        return result
    return json.loads(raw, object_pairs_hook=unique_pairs)


def physical(path, directory=False):
    require(path.is_absolute(), "evidence path must be absolute")
    try:
        mode = path.lstat().st_mode
        require(stat.S_ISDIR(mode) if directory else stat.S_ISREG(mode),
                "evidence path is not a physical file or directory")
        require(not any(parent.is_symlink() for parent in path.parents),
                "evidence parent is symlinked")
    except OSError as error:
        raise EvidenceError("evidence path is missing") from error
    return path


def file_digest(path):
    digest = hashlib.sha256()
    with physical(path).open("rb") as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def tree_digest(path):
    physical(path, directory=True)
    tool = ROOT / "scripts/release-candidate-app-tree-digest.py"
    result = subprocess.run([sys.executable, str(tool), str(path)], capture_output=True, text=True)
    require(result.returncode == 0 and HEX64.fullmatch(result.stdout.strip()) is not None,
            "retained tree digest failed")
    return result.stdout.strip()


def json_bytes(value):
    return (json.dumps(value, sort_keys=True, indent=2, ensure_ascii=False) + "\n").encode("utf-8")


def write_exclusive(path, data):
    physical(path.parent, directory=True)
    descriptor = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
    with os.fdopen(descriptor, "wb") as stream:
        stream.write(data)


def check_checkout(commit):
    require(isinstance(commit, str) and HEX40.fullmatch(commit) is not None,
            "candidate commit is malformed")
    head = subprocess.run(["/usr/bin/git", "-C", str(ROOT), "rev-parse", "HEAD"],
                          capture_output=True, text=True)
    status = subprocess.run(["/usr/bin/git", "-C", str(ROOT), "status", "--porcelain",
                             "--untracked-files=all"], capture_output=True, text=True)
    require(head.returncode == 0 and head.stdout.strip() == commit
            and status.returncode == 0 and not status.stdout,
            "candidate source checkout is not clean HEAD")


def write_collector_start(directory, commit, run_id, kind):
    physical(directory, directory=True)
    require(isinstance(commit, str) and HEX40.fullmatch(commit) is not None,
            "candidate commit is malformed")
    require(isinstance(run_id, str) and RUN_ID.fullmatch(run_id) is not None,
            "build evidence run ID is malformed")
    require(kind in KINDS, "build evidence kind is invalid")
    receipt = {"schemaVersion": 1, "kind": "build-collector-start",
               "candidateCommit": commit, "evidenceRunID": run_id,
               "buildKind": kind, "sourceRoot": str(ROOT),
               "collectorNonce": os.urandom(16).hex()}
    raw = json_bytes(receipt)
    write_exclusive(directory / "collector-start.json", raw)
    return hashlib.sha256(raw).hexdigest()


def read_collector_start(directory, commit, run_id, kind):
    raw = physical(directory / "collector-start.json").read_bytes()
    receipt = strict_json(raw.decode("utf-8"))
    require(type(receipt) is dict and set(receipt) == START_KEYS
            and receipt["schemaVersion"] == 1 and receipt["kind"] == "build-collector-start"
            and receipt["candidateCommit"] == commit and receipt["evidenceRunID"] == run_id
            and receipt["buildKind"] == kind and receipt["sourceRoot"] == str(ROOT)
            and isinstance(receipt["collectorNonce"], str)
            and re.fullmatch(r"[0-9a-f]{32}", receipt["collectorNonce"]) is not None,
            "build collector start receipt mismatches source or run")
    return hashlib.sha256(raw).hexdigest()


def build_arguments(directory, commit, run_id, kind, receipt_digest):
    configuration, destination, architectures = KINDS[kind]
    return ["-project", "MacPasteHistory.xcodeproj", "-scheme", "MacPasteHistory",
            "-configuration", configuration, "-destination", destination,
            "-derivedDataPath", str(directory / "DerivedData"),
            "-resultBundlePath", str(directory / "build.xcresult"),
            f"ARCHS={' '.join(architectures)}", "ONLY_ACTIVE_ARCH=NO",
            f"MACPASTE_EVIDENCE_SOURCE_COMMIT={commit}",
            f"MACPASTE_EVIDENCE_RUN_ID={run_id}",
            f"MACPASTE_EVIDENCE_COLLECTOR_START_SHA256={receipt_digest}", "build"]


def build_command(directory, commit, run_id, kind, receipt_digest):
    return shlex.join(["xcodebuild", *build_arguments(directory, commit, run_id, kind, receipt_digest)])


def read_xcresult_build(result_path):
    result = subprocess.run(["/usr/bin/xcrun", "xcresulttool", "get", "build-results",
                             "--path", str(result_path)], capture_output=True, text=True)
    require(result.returncode == 0, "xcresulttool rejected retained build result")
    try:
        return strict_json(result.stdout)
    except (UnicodeError, json.JSONDecodeError) as error:
        raise EvidenceError("xcresulttool returned malformed build JSON") from error


def read_app_architectures(executable):
    result = subprocess.run(["/usr/bin/lipo", "-archs", str(executable)],
                            capture_output=True, text=True)
    require(result.returncode == 0, "lipo could not inspect retained executable")
    return result.stdout.split()


def inspect_app(app, commit, run_id, receipt_digest, kind):
    physical(app, directory=True)
    info_path = physical(app / "Contents" / "Info.plist")
    try:
        with info_path.open("rb") as source:
            info = plistlib.load(source)
    except (OSError, ValueError, TypeError) as error:
        raise EvidenceError("retained app Info.plist is malformed") from error
    require(type(info) is dict and info.get("CFBundleIdentifier") == "com.peibin.MacPasteHistory"
            and info.get("CFBundleShortVersionString") == "1.1.0"
            and str(info.get("CFBundleVersion")) == "8"
            and info.get("CFBundlePackageType") == "APPL"
            and info.get("CFBundleExecutable") == "粘易"
            and info.get("MPCandidateSourceCommit") == commit
            and info.get("MPEvidenceRunID") == run_id
            and info.get("MPEvidenceCollectorStartSHA256") == receipt_digest,
            "retained app identity or embedded source/run marker mismatches collector")
    executable = physical(app / "Contents" / "MacOS" / "粘易")
    expected_architectures = KINDS[kind][2]
    actual_architectures = read_app_architectures(executable)
    require(len(actual_architectures) == len(set(actual_architectures))
            and set(actual_architectures) == set(expected_architectures),
            "retained app executable architectures mismatch build kind")
    return {"app": str(app), "appTreeSha256": tree_digest(app),
            "bundleIdentifier": info["CFBundleIdentifier"],
            "version": info["CFBundleShortVersionString"],
            "build": str(info["CFBundleVersion"]),
            "architectures": sorted(actual_architectures)}


def inspect_build(directory, commit, run_id, kind):
    physical(directory, directory=True)
    require(kind in KINDS, "build evidence kind is invalid")
    receipt_digest = read_collector_start(directory, commit, run_id, kind)
    command_path = physical(directory / "command.txt")
    command_file = command_path.read_text(encoding="utf-8")
    expected_command = build_command(directory, commit, run_id, kind, receipt_digest)
    require(command_file == expected_command + "\n", "retained build command is not exact")
    xcresult = physical(directory / "build.xcresult", directory=True)
    result = read_xcresult_build(xcresult)
    require(type(result) is dict and result.get("actionTitle") == 'Build "MacPasteHistory"'
            and result.get("status") == "succeeded"
            and type(result.get("errorCount")) is int and result["errorCount"] == 0
            and result.get("errors") == [], "retained build result is not successful")
    destination = result.get("destination")
    require(type(destination) is dict and destination.get("platform") == "macOS",
            "retained build result is not for macOS")
    if kind == "debug-build":
        require(destination.get("architecture") == "arm64",
                "Debug result is not for arm64")
    app = inspect_app(directory / "app" / "粘易.app", commit, run_id, receipt_digest, kind)
    return {"schemaVersion": 2, "kind": kind, "candidateCommit": commit,
            "status": "PASS", "evidenceRunID": run_id,
            "configuration": KINDS[kind][0], "command": expected_command,
            "commandFile": str(command_path), "commandSha256": file_digest(command_path),
            "collectorStartSha256": receipt_digest, "exitCode": 0,
            "xcresult": str(xcresult), "xcresultTreeSha256": tree_digest(xcresult), **app}


def verify_record(path, expected_commit, expected_kind):
    path = physical(path)
    require(path.name == "build-evidence.json", "build evidence filename is unexpected")
    require(expected_kind in KINDS, "build evidence kind is invalid")
    require(isinstance(expected_commit, str) and HEX40.fullmatch(expected_commit) is not None,
            "expected candidate commit is malformed")
    payload = strict_json(path.read_text(encoding="utf-8"))
    require(type(payload) is dict and set(payload) == RECORD_KEYS,
            "build evidence has missing or unexpected fields")
    require(payload["schemaVersion"] == 2 and payload["kind"] == expected_kind
            and payload["status"] == "PASS" and payload["candidateCommit"] == expected_commit
            and type(payload["exitCode"]) is int and payload["exitCode"] == 0,
            "build evidence identity, candidate, or result mismatch")
    run_id = payload["evidenceRunID"]
    require(isinstance(run_id, str) and RUN_ID.fullmatch(run_id) is not None,
            "build evidence run ID is malformed")
    expected = inspect_build(path.parent, expected_commit, run_id, expected_kind)
    require(payload == expected, "build evidence differs from retained source-bound artifacts")
    return payload


def collect(directory, commit, kind):
    require(kind in KINDS, "build evidence kind is invalid")
    check_checkout(commit)
    require(directory.is_absolute() and not directory.exists() and not directory.is_symlink(),
            "build evidence output must be a new absolute directory")
    parent = physical(directory.parent, directory=True)
    require(not parent.is_relative_to(ROOT), "build evidence output must stay outside source")
    run_id = uuid.uuid4().hex
    directory.mkdir(mode=0o700)
    receipt_digest = write_collector_start(directory, commit, run_id, kind)
    command = build_command(directory, commit, run_id, kind, receipt_digest)
    write_exclusive(directory / "command.txt", (command + "\n").encode("utf-8"))
    environment = os.environ.copy()
    environment["DEVELOPER_DIR"] = environment.get("DEVELOPER_DIR", "/Applications/Xcode.app/Contents/Developer")
    with (directory / "build.log").open("xb") as log:
        result = subprocess.run(["xcodebuild", *build_arguments(directory, commit, run_id, kind,
                                                                 receipt_digest)],
                                cwd=ROOT, env=environment, stdout=log, stderr=subprocess.STDOUT)
    require(result.returncode == 0, "xcodebuild build failed; inspect retained build.log")
    check_checkout(commit)
    configuration = KINDS[kind][0]
    built_app = physical(directory / "DerivedData" / "Build" / "Products" /
                         configuration / "粘易.app", directory=True)
    copied_app = directory / "app" / "粘易.app"
    copied_app.parent.mkdir(mode=0o700)
    shutil.copytree(built_app, copied_app, symlinks=True)
    record = inspect_build(directory, commit, run_id, kind)
    check_checkout(commit)
    output = directory / "build-evidence.json"
    write_exclusive(output, json_bytes(record))
    verify_record(output, commit, kind)
    return output


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="action", required=True)
    collector = commands.add_parser("collect")
    collector.add_argument("--evidence-dir", required=True, type=pathlib.Path)
    collector.add_argument("--candidate-commit", required=True)
    collector.add_argument("--kind", required=True, choices=sorted(KINDS))
    verifier = commands.add_parser("verify")
    verifier.add_argument("evidence_json", type=pathlib.Path)
    verifier.add_argument("candidate_commit")
    verifier.add_argument("kind", choices=sorted(KINDS))
    args = parser.parse_args(argv)
    try:
        if args.action == "collect":
            output = collect(args.evidence_dir, args.candidate_commit, args.kind)
            print(f"PASS: source-bound build evidence at {output}")
        else:
            verify_record(args.evidence_json, args.candidate_commit, args.kind)
            print("PASS: retained build result and app match candidate source and run")
    except (EvidenceError, OSError, ValueError, UnicodeError, json.JSONDecodeError,
            subprocess.CalledProcessError) as error:
        parser.exit(1, f"build evidence rejected: {error}\n")


if __name__ == "__main__":
    main()
