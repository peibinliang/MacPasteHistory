#!/usr/bin/env python3
"""Produce and verify retained macOS compatibility evidence."""

import hashlib
import pathlib
import re
import stat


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
