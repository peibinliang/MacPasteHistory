#!/usr/bin/env bash
set -euo pipefail
ROOT="$(mktemp -d /private/tmp/macpastehistory-v11-extractor.XXXXXX)"
trap 'rm -rf "$ROOT"' EXIT
EXTRACTOR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/scripts/extract-v1-1-upgrade-attachments.py"
mkdir "$ROOT/source"
printf x >"$ROOT/outside.plist"

write_manifest() {
    /usr/bin/python3 - "$ROOT/source/manifest.json" "$1" <<'PY'
import json, sys
ids = [
"V11UpgradeEvidenceTests/testV105Baseline_whenUpgradedToV110_shouldPreserveDataAndConvergeV5V6V7()",
"V11UpgradeEvidenceTests/testV105Baseline_whenSearchV2Unavailable_shouldRemainUsableAtV6AndRetryV7()",
"V11UpgradeEvidenceTests/testV105Baseline_whenV5V6OrV7StageFails_shouldRollbackThatStageAndPreserveBaseline()",
"V11UpgradeEvidenceTests/testUpgradeEvidence_whenReopened_shouldPreserveSlotsTagsCollectionsRulesAndSearch()",
"V11CleanupOwnershipEvidenceTests/testUpgradeEvidenceCleanupRace_rejectsReplacementStage()"]
names = ["supported", "unavailable", "rollback", "reopen", "cleanup-race"]
rows=[]
for index, (identifier, name) in enumerate(zip(ids,names)):
    filename = sys.argv[2] if index == 0 else f"safe-{index}.plist"
    suggested = "cleanup-race_0_29F751DF-B9AB-4CA0-9DF6-FFFCF2B13BFD.plist" if name == "cleanup-race" else f"{name}_0_fixture.plist"
    rows.append({"testIdentifier":identifier,"attachments":[{"isAssociatedWithFailure":False,"suggestedHumanReadableName":suggested,"exportedFileName":filename}]})
json.dump(rows, open(sys.argv[1],"w"))
PY
    for n in 1 2 3 4; do printf x >"$ROOT/source/safe-$n.plist"; done
}

failures=()
write_manifest safe-0.plist
printf x >"$ROOT/source/safe-0.plist"
/usr/bin/python3 "$EXTRACTOR" "$ROOT/source" "$ROOT/output" >/dev/null 2>&1 || failures+=("rejected five focused machine attachments")
[[ -f "$ROOT/output/cleanup-race.plist" ]] || failures+=("did not export cleanup-race.plist")
/usr/bin/python3 - "$ROOT/source/manifest.json" <<'PY'
import json, sys
p=sys.argv[1]; rows=json.load(open(p)); rows[-1]["attachments"][0]["suggestedHumanReadableName"]="other_0_29F751DF-B9AB-4CA0-9DF6-FFFCF2B13BFD.plist"
json.dump(rows, open(p,"w"))
PY
rm -rf "$ROOT/output"
if /usr/bin/python3 "$EXTRACTOR" "$ROOT/source" "$ROOT/output" >/dev/null 2>&1; then
    failures+=("accepted renamed cleanup-race attachment")
fi
for malicious in "$ROOT/outside.plist" ../outside.plist; do
    write_manifest "$malicious"
    rm -rf "$ROOT/output"
    if /usr/bin/python3 "$EXTRACTOR" "$ROOT/source" "$ROOT/output" >/dev/null 2>&1; then
        failures+=("accepted escaping path: $malicious")
    fi
done
write_manifest parent/link.plist
mkdir -p "$ROOT/source/parent"
ln -s "$ROOT/outside.plist" "$ROOT/source/parent/link.plist"
rm -rf "$ROOT/output"
if /usr/bin/python3 "$EXTRACTOR" "$ROOT/source" "$ROOT/output" >/dev/null 2>&1; then
    failures+=("accepted parent/symlink escape")
fi
write_manifest safe-0.plist
printf x >"$ROOT/source/safe-0.plist"
/usr/bin/python3 - "$ROOT/source/manifest.json" <<'PY'
import json, sys
p=sys.argv[1]; rows=json.load(open(p)); rows.append(rows[0])
json.dump(rows, open(p,"w"))
PY
rm -rf "$ROOT/output"
if /usr/bin/python3 "$EXTRACTOR" "$ROOT/source" "$ROOT/output" >/dev/null 2>&1; then
    failures+=("accepted duplicate testIdentifier rows")
fi
[[ ${#failures[@]} -eq 0 ]] || { printf 'FAIL: %s\n' "${failures[@]}" >&2; exit 1; }
echo "PASS: V1.1 upgrade attachment extraction containment contract"
