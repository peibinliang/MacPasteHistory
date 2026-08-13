#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VALIDATOR="$REPO_ROOT/scripts/verify-v1-1-upgrade-xcresult.py"
EXPECTED_SOURCE_TAG="v1.0.5"
EXPECTED_SOURCE_COMMIT="6675a9b5d345d8c119de03099f318784383ea4b0"
EXPECTED_BASELINE_SHA="c481c8aaee513ea08e9bcafa817446256acecc0b03c3abc9d76a58b42e066be0"

usage() {
    echo "Usage: $0 --xcresult ABSOLUTE --output-dir ABSOLUTE --candidate-commit COMMIT [--test-evidence-dir TEST_FIXTURE]" >&2
    exit 64
}

xcresult=""; test_evidence_dir=""; output_dir=""; candidate_commit=""
while [[ "$#" -gt 0 ]]; do
    case "$1" in
        --xcresult) xcresult="${2:-}"; shift 2 ;;
        --test-evidence-dir) test_evidence_dir="${2:-}"; shift 2 ;;
        --output-dir) output_dir="${2:-}"; shift 2 ;;
        --candidate-commit) candidate_commit="${2:-}"; shift 2 ;;
        *) usage ;;
    esac
done

[[ "$candidate_commit" =~ ^[0-9a-f]{40}$ ]] || usage
[[ "$xcresult" == /* ]] || usage
[[ "$output_dir" == /* && ! -e "$output_dir" ]] || usage

XCRUN=/usr/bin/xcrun
source_tree=""
verify_candidate_source() {
    [[ "$test_mode" == "1" ]] && return 0
    [[ "$(/usr/bin/git -C "$REPO_ROOT" rev-parse HEAD)" == "$candidate_commit" \
        && -z "$(/usr/bin/git -C "$REPO_ROOT" status --porcelain)" \
        && "$(/usr/bin/git -C "$REPO_ROOT" rev-parse 'HEAD^{tree}')" == "$source_tree" ]] || {
        echo "Candidate HEAD, source tree, or clean state drifted during collection." >&2
        exit 1
    }
}
test_mode="${MACPASTE_HISTORY_UPGRADE_EVIDENCE_TEST_MODE:-0}"
if [[ "$test_mode" == "1" ]]; then
    [[ -d "$xcresult" && ! -L "$xcresult" ]] || usage
    [[ "$test_evidence_dir" == /* && -d "$test_evidence_dir" && ! -L "$test_evidence_dir" ]] || usage
    [[ -f "$test_evidence_dir/.upgrade-evidence-test-fixture" ]] || {
        echo "Test-mode evidence directory is not marked as a fixture." >&2; exit 1;
    }
    [[ "${MACPASTE_HISTORY_XCRUN:-}" == /* && -x "${MACPASTE_HISTORY_XCRUN}" ]] || usage
    XCRUN="$MACPASTE_HISTORY_XCRUN"
elif [[ -n "${MACPASTE_HISTORY_XCRUN:-}" ]]; then
    echo "Production evidence collection cannot override /usr/bin/xcrun." >&2
    exit 1
else
    [[ ! -e "$xcresult" ]] || {
        echo "Production collector requires an absent xcresult path for its attested run." >&2; exit 1;
    }
    head_commit="$(/usr/bin/git -C "$REPO_ROOT" rev-parse HEAD)"
    source_tree="$(/usr/bin/git -C "$REPO_ROOT" rev-parse 'HEAD^{tree}')"
    [[ "$head_commit" == "$candidate_commit" ]] || {
        echo "Candidate commit is not the checked-out repository commit." >&2; exit 1;
    }
    [[ -z "$(/usr/bin/git -C "$REPO_ROOT" status --porcelain)" ]] || {
        echo "Production evidence collection requires a clean candidate worktree." >&2; exit 1;
    }
    verify_candidate_source
    run_id="$(/usr/bin/uuidgen | /usr/bin/tr '[:upper:]' '[:lower:]')"
    DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
        /usr/bin/xcodebuild -project "$REPO_ROOT/MacPasteHistory.xcodeproj" \
        -scheme MacPasteHistory -destination 'platform=macOS,arch=arm64' \
        -resultBundlePath "$xcresult" \
        -only-testing:MacPasteHistoryTests/V11UpgradeEvidenceTests \
        "INFOPLIST_KEY_MACPASTEUpgradeEvidenceCommit=$candidate_commit" \
        "INFOPLIST_KEY_MACPASTEUpgradeEvidenceRunID=$run_id" test
    verify_candidate_source
fi

work="$(mktemp -d /private/tmp/macpastehistory-v11-producer.XXXXXX)"
cleanup() { rm -rf "$work"; }
trap cleanup EXIT
"$XCRUN" xcresulttool get test-results summary --path "$xcresult" >"$work/summary.json"
"$XCRUN" xcresulttool get test-results tests --path "$xcresult" >"$work/tests.json"
/usr/bin/python3 "$VALIDATOR" "$work/summary.json" "$work/tests.json"
verify_candidate_source

if [[ "$test_mode" != "1" ]]; then
    [[ -z "$test_evidence_dir" ]] || {
        echo "Production collection reads machine attachments from xcresult, not a separate directory." >&2; exit 1;
    }
    "$XCRUN" xcresulttool export attachments --path "$xcresult" --output-path "$work/exported"
    /usr/bin/python3 "$REPO_ROOT/scripts/extract-v1-1-upgrade-attachments.py" \
        "$work/exported" "$work/machine"
    verify_candidate_source
    test_evidence_dir="$work/machine"
fi

attachments=(supported unavailable rollback reopen)
test_ids=(
    'V11UpgradeEvidenceTests/testV105Baseline_whenUpgradedToV110_shouldPreserveDataAndConvergeV5V6V7()'
    'V11UpgradeEvidenceTests/testV105Baseline_whenSearchV2Unavailable_shouldRemainUsableAtV6AndRetryV7()'
    'V11UpgradeEvidenceTests/testV105Baseline_whenV5V6OrV7StageFails_shouldRollbackThatStageAndPreserveBaseline()'
    'V11UpgradeEvidenceTests/testUpgradeEvidence_whenReopened_shouldPreserveSlotsTagsCollectionsRulesAndSearch()'
)
plist_raw() { /usr/bin/plutil -extract "$2" raw -o - -- "$1" 2>/dev/null; }

run_id="${run_id:-}"; baseline=""; actual_baseline=""
for index in 0 1 2 3; do
    file="$test_evidence_dir/${attachments[$index]}.plist"
    [[ -f "$file" && ! -L "$file" ]] || { echo "Missing machine test evidence: $file" >&2; exit 1; }
    [[ "$(plist_raw "$file" testIdentifier || true)" == "${test_ids[$index]}" ]] || { echo "Attachment test identifier mismatch." >&2; exit 1; }
    [[ "$(plist_raw "$file" candidateCommit || true)" == "$candidate_commit" ]] || { echo "Attachment candidate commit mismatch." >&2; exit 1; }
    [[ "$(plist_raw "$file" sourceTag || true)" == "$EXPECTED_SOURCE_TAG" ]] || { echo "Attachment source tag mismatch." >&2; exit 1; }
    [[ "$(plist_raw "$file" sourceCommit || true)" == "$EXPECTED_SOURCE_COMMIT" ]] || { echo "Attachment source commit mismatch." >&2; exit 1; }
    item_run="$(plist_raw "$file" evidenceRunID || true)"
    before="$(plist_raw "$file" baselineSHA256Before || true)"
    after="$(plist_raw "$file" baselineSHA256After || true)"
    actual_before="$(plist_raw "$file" actualBaselineSHA256Before || true)"
    actual_after="$(plist_raw "$file" actualBaselineSHA256After || true)"
    source_contract="$(plist_raw "$file" sourceContractSHA256 || true)"
    [[ -n "$item_run" && "$before" =~ ^[0-9a-f]{64}$ && "$before" == "$after" \
        && "$actual_before" =~ ^[0-9a-f]{64}$ && "$actual_before" == "$actual_after" \
        && "$source_contract" == "$EXPECTED_BASELINE_SHA" ]] || { echo "Invalid machine evidence provenance." >&2; exit 1; }
    [[ -z "$run_id" || "$run_id" == "$item_run" ]] || { echo "Mixed evidence runs are forbidden." >&2; exit 1; }
    [[ -z "$baseline" || "$baseline" == "$before" ]] || { echo "Mixed baseline checksums are forbidden." >&2; exit 1; }
    [[ -z "$actual_baseline" || "$actual_baseline" == "$actual_before" ]] || { echo "Mixed actual baseline checksums are forbidden." >&2; exit 1; }
    run_id="$item_run"; baseline="$before"
    actual_baseline="$actual_before"
done
[[ "$baseline" == "$EXPECTED_BASELINE_SHA" ]] || {
    echo "Machine evidence does not match the committed V1.0.5 baseline checksum." >&2; exit 1;
}
if /usr/bin/grep -REin 'TBD|TODO|PLACEHOLDER|clipboard[_ -]?payload|clipboard[_ -]?content|api[_ -]?key|credential[_ -]?value|private[_ -]?history' "$test_evidence_dir" >/dev/null 2>&1; then
    echo "Machine test evidence contains placeholder or payload-shaped fields." >&2; exit 1
fi

mkdir "$output_dir"
/usr/bin/ditto "$xcresult" "$output_dir/focused-upgrade-tests.xcresult"
printf '%s  v1.0.5-v4-baseline\n' "$baseline" >"$output_dir/baseline.sha256"
/usr/bin/plutil -create xml1 "$output_dir/upgrade-evidence.plist"
meta="$output_dir/upgrade-evidence.plist"
for entry in 'sourceVersion:string:1.0.5' 'sourceBuild:string:7' 'sourceTag:string:v1.0.5' "sourceCommit:string:$EXPECTED_SOURCE_COMMIT" 'candidateVersion:string:1.1.0' 'candidateBuild:string:8' "candidateCommit:string:$candidate_commit" "baselineSHA256Before:string:$baseline" "baselineSHA256After:string:$baseline" 'focusedXCResult:string:focused-upgrade-tests.xcresult' 'evidenceScope:string:Database migration, preferences, and local credential presence only' 'guiOrSparkleClaim:string:Not claimed by database tests'; do
    key="${entry%%:*}"; remainder="${entry#*:}"; type="${remainder%%:*}"; value="${remainder#*:}"
    /usr/bin/plutil -insert "$key" "-$type" "$value" "$meta"
done

/bin/cp "$test_evidence_dir/supported.plist" "$output_dir/supported-capability-summary.plist"
/bin/cp "$test_evidence_dir/unavailable.plist" "$output_dir/unavailable-capability-summary.plist"
/bin/cp "$test_evidence_dir/rollback.plist" "$output_dir/rollback-retry-summary.plist"
/bin/cp "$test_evidence_dir/reopen.plist" "$output_dir/reopen-summary.plist"
/usr/bin/plutil -create xml1 "$output_dir/database-health.plist"
/usr/bin/plutil -insert integrityCheck -string "$(plist_raw "$test_evidence_dir/supported.plist" integrityCheck)" "$output_dir/database-health.plist"
/usr/bin/plutil -insert foreignKeyViolationCount -integer "$(plist_raw "$test_evidence_dir/supported.plist" foreignKeyViolationCount)" "$output_dir/database-health.plist"
if [[ "$test_mode" == "1" ]]; then : >"$output_dir/.upgrade-evidence-test-fixture"; fi
verify_candidate_source
/usr/bin/python3 "$REPO_ROOT/scripts/v1-1-upgrade-manifest.py" \
    "$output_dir" "$candidate_commit" "$run_id" "${source_tree:-test-fixture}" "$output_dir/.upgrade-evidence-produced"
echo "PASS: collected machine-bound V1.1 upgrade evidence"
