#!/usr/bin/env python3
import plistlib
import sys

COMMON = {
    "evidenceRunID": str, "testIdentifier": str, "candidateCommit": str,
    "sourceTag": str, "sourceCommit": str, "baselineSHA256Before": str,
    "baselineSHA256After": str, "sourceContractSHA256": str,
    "actualBaselineSHA256Before": str, "actualBaselineSHA256After": str,
}
EXPECTED = {
    "supported": {"capability": str, "sourceSchema": int, "finalSchema": int,
        "integrityCheck": str, "foreignKeyViolationCount": int,
        "historyPreserved": bool, "settingsPreserved": bool,
        "credentialPresencePreserved": bool},
    "unavailable": {"capability": str, "stoppedSchema": int,
        "relationalFallbackUsable": bool, "retryUsedFreshCopy": bool,
        "retryFinalSchema": int},
    "rollback": {**{f"v{v}Rollback": bool for v in (5,6,7)},
        **{f"v{v}RetryUsedFreshCopy": bool for v in (5,6,7)},
        **{f"v{v}RetryFinalSchema": int for v in (5,6,7)}},
    "reopen": {"slotsPreserved": bool, "tagsPreserved": bool,
        "collectionsPreserved": bool, "rulesPreservedAfterReopen": bool,
        "searchPreserved": bool},
}
if len(sys.argv) != 4 or sys.argv[1] not in EXPECTED:
    raise SystemExit("usage: verify-v1-1-upgrade-summary.py KIND ATTACHMENT PRODUCED")
kind = sys.argv[1]
attachment = open(sys.argv[2], "rb").read()
produced = open(sys.argv[3], "rb").read()
if attachment != produced:
    raise SystemExit(f"{kind} summary bytes differ from retained xcresult attachment")
value = plistlib.loads(attachment)
schema = {**COMMON, **EXPECTED[kind]}
if set(value) != set(schema):
    raise SystemExit(f"{kind} summary keys are missing or contain extras")
for key, expected_type in schema.items():
    actual = value[key]
    if expected_type is int and (type(actual) is not int):
        raise SystemExit(f"{kind}.{key} has wrong type")
    if expected_type is bool and type(actual) is not bool:
        raise SystemExit(f"{kind}.{key} has wrong type")
    if expected_type is str and type(actual) is not str:
        raise SystemExit(f"{kind}.{key} has wrong type")
