"""Cross-check raw macOS host identity against an XCTest result summary."""

import hashlib
import pathlib
import re
import shlex
import stat


SW_VERS_PATTERN = re.compile(
    r"ProductName:[ \t]*macOS\n"
    r"ProductVersion:[ \t]*([0-9]+\.[0-9]+(?:\.[0-9]+)?)\n"
    r"BuildVersion:[ \t]*([A-Za-z0-9]+)\n\Z"
)
SHA256_PATTERN = re.compile(r"[0-9a-f]{64}\Z")
MINIMUM_COMPLETE_TEST_COUNT = 700
MAXIMUM_EXPECTED_SKIPS = 1  # The opt-in FTS scale case skips during ordinary full-suite runs.
DOCUMENTED_RELEASE_SKIPS = frozenset({
    "FTSScalePerformanceTests/testRequestedScaleTier_meetsCorrectnessCapabilityJournalAndLatencyGates()",
    "SupportedMacOSEvidenceTests/testSupportedMacOSEvidence_isBoundToHostAndCandidate()",
})
NARROWED_TEST_FLAG = re.compile(r"(?:^|\s)-(?:only|skip)-testing(?::|=|\s|$)")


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


def verify_complete_suite(summary, command, maximum_expected_skips=MAXIMUM_EXPECTED_SKIPS):
    """Reject a targeted or too-small XCTest result presented as the full suite."""
    if not isinstance(command, str) or NARROWED_TEST_FLAG.search(command):
        raise HostEvidenceError("supported-macOS XCTest command narrows the test suite")
    if not isinstance(summary, dict) or summary.get("result") != "Passed":
        raise HostEvidenceError("supported-macOS XCTest result did not pass")
    counts = [summary.get(key) for key in (
        "totalTestCount", "passedTests", "failedTests", "skippedTests", "expectedFailures"
    )]
    if any(type(value) is not int or value < 0 for value in counts):
        raise HostEvidenceError("supported-macOS XCTest counts are invalid")
    total, passed, failed, skipped, expected_failures = counts
    if (
        total < MINIMUM_COMPLETE_TEST_COUNT
        or failed != 0
        or expected_failures != 0
        or skipped > maximum_expected_skips
        or passed + failed + skipped != total
    ):
        raise HostEvidenceError("supported-macOS XCTest result is incomplete or has unexpected skips")


def skipped_test_ids_from_tree(test_tree):
    """Read skipped XCTest case identities, excluding skipped suite aggregates."""
    if not isinstance(test_tree, dict) or not isinstance(test_tree.get("testNodes"), list):
        raise HostEvidenceError("complete XCTest test tree is malformed")
    identifiers = []
    pending = list(test_tree["testNodes"])
    while pending:
        node = pending.pop()
        if not isinstance(node, dict):
            raise HostEvidenceError("complete XCTest test tree has a malformed node")
        if node.get("nodeType") == "Test Case" and node.get("result") == "Skipped":
            identifier = node.get("nodeIdentifier")
            if not isinstance(identifier, str) or not identifier:
                raise HostEvidenceError("skipped XCTest case lacks an identity")
            identifiers.append(identifier)
        children = node.get("children", [])
        if not isinstance(children, list):
            raise HostEvidenceError("complete XCTest test tree has malformed children")
        pending.extend(children)
    if len(identifiers) != len(set(identifiers)):
        raise HostEvidenceError("complete XCTest test tree repeats a skipped case")
    return set(identifiers)


def verify_release_full_suite(
    summary, command, test_count, failure_count, skipped_count, skipped_test_ids=None
):
    """Bind the release gate to a complete arm64 XCTest run and its declared counts."""
    verify_complete_suite(summary, command, maximum_expected_skips=len(DOCUMENTED_RELEASE_SKIPS))
    try:
        tokens = shlex.split(command)
    except ValueError as error:
        raise HostEvidenceError("complete XCTest command is malformed") from error
    if any(character in command for character in (";", "|", "&", "<", ">", "`", "\n", "$")):
        raise HostEvidenceError("complete XCTest command contains shell operators")
    if tokens and tokens[0].startswith("DEVELOPER_DIR="):
        developer_dir = tokens.pop(0).partition("=")[2]
        if not pathlib.Path(developer_dir).is_absolute():
            raise HostEvidenceError("complete XCTest command has an invalid developer directory")
    if not tokens or pathlib.Path(tokens[0]).name != "xcodebuild" or tokens[-1] != "test":
        raise HostEvidenceError("complete XCTest command is not a single xcodebuild test invocation")
    if any(token == "-testPlan" or token.startswith("-testPlan=")
           or token.startswith("-only-test-configuration")
           or token.startswith("-skip-test-configuration") for token in tokens):
        raise HostEvidenceError("complete XCTest command selects a partial test plan")

    for flag, expected in (
        ("-project", "MacPasteHistory.xcodeproj"),
        ("-scheme", "MacPasteHistory"),
        ("-destination", "platform=macOS,arch=arm64"),
    ):
        positions = [index for index, token in enumerate(tokens) if token == flag]
        if len(positions) != 1 or positions[0] + 1 >= len(tokens) or tokens[positions[0] + 1] != expected:
            raise HostEvidenceError(f"complete XCTest command has an invalid {flag} argument")

    destinations = summary.get("devicesAndConfigurations")
    if not isinstance(destinations, list) or not destinations:
        raise HostEvidenceError("complete XCTest result has no destination")
    for destination in destinations:
        device = destination.get("device") if isinstance(destination, dict) else None
        if not isinstance(device, dict) or device.get("platform") != "macOS" or device.get("architecture") != "arm64":
            raise HostEvidenceError("complete XCTest result has a non-arm64 macOS destination")

    if (
        type(test_count) is not int or test_count != summary["totalTestCount"]
        or type(failure_count) is not int or failure_count != summary["failedTests"]
        or type(skipped_count) is not int or skipped_count != summary["skippedTests"]
    ):
        raise HostEvidenceError("declared complete XCTest counts differ from the result bundle")
    if (
        not isinstance(skipped_test_ids, set)
        or len(skipped_test_ids) != skipped_count
        or not skipped_test_ids.issubset(DOCUMENTED_RELEASE_SKIPS)
    ):
        raise HostEvidenceError("complete XCTest has unproven or unexpected skipped cases")
