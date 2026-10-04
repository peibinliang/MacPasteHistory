#!/usr/bin/env python3
import json
import pathlib
import re
import shutil
import sys

EXPECTED = {
    "V11UpgradeEvidenceTests/testV105Baseline_whenUpgradedToV110_shouldPreserveDataAndConvergeV5V6V7()": "supported",
    "V11UpgradeEvidenceTests/testV105Baseline_whenSearchV2Unavailable_shouldRemainUsableAtV6AndRetryV7()": "unavailable",
    "V11UpgradeEvidenceTests/testV105Baseline_whenV5V6OrV7StageFails_shouldRollbackThatStageAndPreserveBaseline()": "rollback",
    "V11UpgradeEvidenceTests/testUpgradeEvidence_whenReopened_shouldPreserveSlotsTagsCollectionsRulesAndSearch()": "reopen",
    "V11CleanupOwnershipEvidenceTests/testUpgradeEvidenceCleanupRace_rejectsReplacementStage()": "cleanup-race",
}

if len(sys.argv) != 3:
    raise SystemExit("usage: extract-v1-1-upgrade-attachments.py EXPORTED OUTPUT")
source = pathlib.Path(sys.argv[1])
output = pathlib.Path(sys.argv[2])
if not source.is_absolute() or source.is_symlink() or not source.is_dir():
    raise SystemExit("export source must be a physical absolute directory")
source = source.resolve(strict=True)
manifest_path = source / "manifest.json"
if manifest_path.is_symlink() or not manifest_path.is_file():
    raise SystemExit("attachment manifest must be a physical file")
with manifest_path.open(encoding="utf-8") as stream:
    manifest = json.load(stream)
if not isinstance(manifest, list) or len(manifest) != len(EXPECTED):
    raise SystemExit("attachment manifest must contain exactly five rows")
identifiers = [row.get("testIdentifier") for row in manifest if isinstance(row, dict)]
if len(identifiers) != len(EXPECTED) or len(set(identifiers)) != len(EXPECTED):
    raise SystemExit("attachment manifest contains duplicate or malformed identifiers")
rows = {row.get("testIdentifier"): row for row in manifest}
if set(rows) != set(EXPECTED):
    raise SystemExit("attachment manifest must contain exactly the five focused test identifiers")
output.mkdir()
for identifier, name in EXPECTED.items():
    attachments = rows[identifier].get("attachments", [])
    if len(attachments) != 1:
        raise SystemExit(f"expected exactly one machine attachment for {identifier}")
    attachment = attachments[0]
    if attachment.get("isAssociatedWithFailure") is not False:
        raise SystemExit(f"machine attachment is associated with failure: {identifier}")
    suggested = attachment.get("suggestedHumanReadableName", "")
    valid_name = (re.fullmatch(r"cleanup-race_0_[0-9A-Fa-f]{8}(?:-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}\.plist", suggested) is not None if name == "cleanup-race" else
                  suggested.startswith(name + "_") and suggested.endswith(".plist"))
    if not valid_name:
        raise SystemExit(f"unexpected machine attachment name: {suggested}")
    exported = attachment.get("exportedFileName", "")
    relative = pathlib.PurePosixPath(exported)
    if not exported or relative.is_absolute() or ".." in relative.parts:
        raise SystemExit(f"unsafe exported attachment path: {exported}")
    exported_path = source.joinpath(*relative.parts)
    resolved = exported_path.resolve(strict=True)
    try:
        resolved.relative_to(source)
    except ValueError:
        raise SystemExit(f"exported attachment escapes source: {exported}")
    if exported_path.is_symlink() or not resolved.is_file():
        raise SystemExit(f"missing physical exported attachment: {exported}")
    current = exported_path.parent
    while current != source:
        if current.is_symlink() or not current.is_dir():
            raise SystemExit(f"unsafe exported attachment parent: {exported}")
        current = current.parent
    shutil.copyfile(resolved, output / f"{name}.plist")
