#!/usr/bin/env python3
import json
import sys

EXPECTED = {
    "V11UpgradeEvidenceTests/testV105Baseline_whenUpgradedToV110_shouldPreserveDataAndConvergeV5V6V7()",
    "V11UpgradeEvidenceTests/testV105Baseline_whenSearchV2Unavailable_shouldRemainUsableAtV6AndRetryV7()",
    "V11UpgradeEvidenceTests/testV105Baseline_whenV5V6OrV7StageFails_shouldRollbackThatStageAndPreserveBaseline()",
    "V11UpgradeEvidenceTests/testUpgradeEvidence_whenReopened_shouldPreserveSlotsTagsCollectionsRulesAndSearch()",
    "V11CleanupOwnershipEvidenceTests/testUpgradeEvidenceCleanupRace_rejectsReplacementStage()",
}

if len(sys.argv) != 3:
    raise SystemExit("usage: verify-v1-1-upgrade-xcresult.py SUMMARY TESTS")

with open(sys.argv[1], encoding="utf-8") as source:
    summary = json.load(source)
with open(sys.argv[2], encoding="utf-8") as source:
    tests = json.load(source)

if summary.get("failedTests") != 0 or summary.get("skippedTests") != 0:
    raise SystemExit("focused xcresult contains failed or skipped tests")
if summary.get("totalTestCount") != len(EXPECTED):
    raise SystemExit("focused xcresult must contain exactly five tests")

found = {}

def visit(value, in_target=False):
    if isinstance(value, dict):
        in_target = in_target or (
            value.get("name") == "MacPasteHistoryTests"
            and value.get("nodeType") == "Unit test bundle"
        )
        if value.get("nodeType") == "Test Case":
            identifier = value.get("nodeIdentifier")
            if not in_target:
                raise SystemExit(f"test is not owned by MacPasteHistoryTests: {identifier}")
            if identifier in found:
                raise SystemExit(f"duplicate focused test identifier: {identifier}")
            found[identifier] = value.get("result")
        for child in value.values():
            visit(child, in_target)
    elif isinstance(value, list):
        for child in value:
            visit(child, in_target)

visit(tests)
if set(found) != EXPECTED:
    missing = sorted(EXPECTED - set(found))
    extra = sorted(set(found) - EXPECTED)
    raise SystemExit(f"focused xcresult identifier mismatch; missing={missing}, extra={extra}")
if any(result != "Passed" for result in found.values()):
    raise SystemExit("all five focused tests must pass")
