#!/usr/bin/env python3
import json
import pathlib
import shutil
import sys

EXPECTED = {
    "V11UpgradeEvidenceTests/testV105Baseline_whenUpgradedToV110_shouldPreserveDataAndConvergeV5V6V7()": "supported",
    "V11UpgradeEvidenceTests/testV105Baseline_whenSearchV2Unavailable_shouldRemainUsableAtV6AndRetryV7()": "unavailable",
    "V11UpgradeEvidenceTests/testV105Baseline_whenV5V6OrV7StageFails_shouldRollbackThatStageAndPreserveBaseline()": "rollback",
    "V11UpgradeEvidenceTests/testUpgradeEvidence_whenReopened_shouldPreserveSlotsTagsCollectionsRulesAndSearch()": "reopen",
}

if len(sys.argv) != 3:
    raise SystemExit("usage: extract-v1-1-upgrade-attachments.py EXPORTED OUTPUT")
source = pathlib.Path(sys.argv[1])
output = pathlib.Path(sys.argv[2])
with (source / "manifest.json").open(encoding="utf-8") as stream:
    manifest = json.load(stream)
rows = {row.get("testIdentifier"): row for row in manifest}
if set(rows) != set(EXPECTED):
    raise SystemExit("attachment manifest must contain exactly the four focused test identifiers")
output.mkdir()
for identifier, name in EXPECTED.items():
    attachments = rows[identifier].get("attachments", [])
    if len(attachments) != 1:
        raise SystemExit(f"expected exactly one machine attachment for {identifier}")
    attachment = attachments[0]
    if attachment.get("isAssociatedWithFailure") is not False:
        raise SystemExit(f"machine attachment is associated with failure: {identifier}")
    suggested = attachment.get("suggestedHumanReadableName", "")
    if not suggested.startswith(name + "_") or not suggested.endswith(".plist"):
        raise SystemExit(f"unexpected machine attachment name: {suggested}")
    exported = attachment.get("exportedFileName", "")
    exported_path = source / exported
    if not exported or exported_path.is_symlink() or not exported_path.is_file():
        raise SystemExit(f"missing physical exported attachment: {exported}")
    shutil.copyfile(exported_path, output / f"{name}.plist")
