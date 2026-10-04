"""Cross-check raw macOS host identity against an XCTest result summary."""

import hashlib
import pathlib
import re
import stat


SW_VERS_PATTERN = re.compile(
    r"ProductName:[ \t]*macOS\n"
    r"ProductVersion:[ \t]*([0-9]+\.[0-9]+(?:\.[0-9]+)?)\n"
    r"BuildVersion:[ \t]*([A-Za-z0-9]+)\n\Z"
)
SHA256_PATTERN = re.compile(r"[0-9a-f]{64}\Z")


class HostEvidenceError(ValueError):
    """Retained host output and XCTest destination do not agree."""


def physical_raw_output(path_string):
    if not isinstance(path_string, str):
        raise HostEvidenceError("raw sw_vers path is not a string")
    path = pathlib.Path(path_string)
    if not path.is_absolute():
        raise HostEvidenceError("raw sw_vers path must be absolute")
    try:
        if not stat.S_ISREG(path.lstat().st_mode):
            raise HostEvidenceError("raw sw_vers output is not a physical regular file")
        if any(parent.is_symlink() for parent in path.parents):
            raise HostEvidenceError("raw sw_vers output has a symlinked parent")
        return path.read_bytes()
    except OSError as error:
        raise HostEvidenceError("raw sw_vers output is unreadable") from error


def verify_host_identity(run, summary):
    """Require the retained host output to match every XCTest destination."""
    expected_digest = run.get("swVersOutputSha256")
    if not isinstance(expected_digest, str) or not SHA256_PATTERN.fullmatch(expected_digest):
        raise HostEvidenceError("raw sw_vers SHA-256 is malformed")
    raw = physical_raw_output(run.get("swVersOutput"))
    if hashlib.sha256(raw).hexdigest() != expected_digest:
        raise HostEvidenceError("raw sw_vers SHA-256 does not match")
    try:
        match = SW_VERS_PATTERN.fullmatch(raw.decode("utf-8"))
    except UnicodeDecodeError as error:
        raise HostEvidenceError("raw sw_vers output is not UTF-8") from error
    if match is None:
        raise HostEvidenceError("raw sw_vers output is malformed")

    product_version, build_version = match.groups()
    if run.get("macOS") != product_version.split(".", 1)[0] or run.get("swVers") != product_version:
        raise HostEvidenceError("claimed macOS version differs from raw sw_vers output")

    destinations = summary.get("devicesAndConfigurations") if isinstance(summary, dict) else None
    if not isinstance(destinations, list) or not destinations:
        raise HostEvidenceError("xcresult has no recorded test destination")
    for destination in destinations:
        device = destination.get("device") if isinstance(destination, dict) else None
        if not isinstance(device, dict) or (
            device.get("platform") != "macOS"
            or device.get("architecture") != "arm64"
            or not isinstance(device.get("deviceId"), str)
            or not device["deviceId"].strip()
            or device.get("osVersion") != product_version
            or device.get("osBuildNumber") != build_version
        ):
            raise HostEvidenceError("xcresult destination does not match raw sw_vers host identity")
