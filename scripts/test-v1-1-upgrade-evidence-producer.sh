#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PRODUCER="$REPO_ROOT/scripts/collect-v1-1-upgrade-evidence.sh"
TEST_ROOT="$(mktemp -d /private/tmp/macpastehistory-v11-upgrade-producer.XXXXXX)"
XCRUN="$TEST_ROOT/fake-xcrun"
XCRESULT="$TEST_ROOT/focused.xcresult"
ATTACHMENTS="$TEST_ROOT/attachments"
OUTPUT="$TEST_ROOT/output"
COMMIT="0123456789abcdef0123456789abcdef01234567"
RUN_ID="11111111-2222-3333-4444-555555555555"
BASELINE_SHA="4b431d63cc6bd6282c00f715a692858977e314944f72379d275db366387fa5cc"

cleanup() { rm -rf "$TEST_ROOT"; }
trap cleanup EXIT

mkdir "$XCRESULT" "$ATTACHMENTS"
: >"$ATTACHMENTS/.upgrade-evidence-test-fixture"
/usr/bin/plutil -create xml1 "$XCRESULT/Info.plist"

write_attachment() {
    local file="$1"
    local test_id="$2"
    /usr/bin/plutil -create xml1 "$ATTACHMENTS/$file"
    /usr/bin/plutil -insert evidenceRunID -string "$RUN_ID" "$ATTACHMENTS/$file"
    /usr/bin/plutil -insert testIdentifier -string "$test_id" "$ATTACHMENTS/$file"
    /usr/bin/plutil -insert candidateCommit -string "$COMMIT" "$ATTACHMENTS/$file"
    /usr/bin/plutil -insert sourceTag -string v1.0.5 "$ATTACHMENTS/$file"
    /usr/bin/plutil -insert sourceCommit -string 6675a9b5d345d8c119de03099f318784383ea4b0 "$ATTACHMENTS/$file"
    /usr/bin/plutil -insert baselineSHA256Before -string "$BASELINE_SHA" "$ATTACHMENTS/$file"
    /usr/bin/plutil -insert baselineSHA256After -string "$BASELINE_SHA" "$ATTACHMENTS/$file"
    /usr/bin/plutil -insert sourceContractSHA256 -string "$BASELINE_SHA" "$ATTACHMENTS/$file"
    /usr/bin/plutil -insert actualBaselineSHA256Before -string "$BASELINE_SHA" "$ATTACHMENTS/$file"
    /usr/bin/plutil -insert actualBaselineSHA256After -string "$BASELINE_SHA" "$ATTACHMENTS/$file"
}

write_attachment supported.plist \
    'V11UpgradeEvidenceTests/testV105Baseline_whenUpgradedToV110_shouldPreserveDataAndConvergeV5V6V7()'
/usr/bin/plutil -insert sourceSchema -integer 4 "$ATTACHMENTS/supported.plist"
/usr/bin/plutil -insert finalSchema -integer 7 "$ATTACHMENTS/supported.plist"
/usr/bin/plutil -insert integrityCheck -string ok "$ATTACHMENTS/supported.plist"
/usr/bin/plutil -insert foreignKeyViolationCount -integer 0 "$ATTACHMENTS/supported.plist"
/usr/bin/plutil -insert historyPreserved -bool true "$ATTACHMENTS/supported.plist"
/usr/bin/plutil -insert settingsPreserved -bool true "$ATTACHMENTS/supported.plist"
/usr/bin/plutil -insert credentialPresencePreserved -bool true "$ATTACHMENTS/supported.plist"
/usr/bin/plutil -insert capability -string supported "$ATTACHMENTS/supported.plist"

write_attachment unavailable.plist \
    'V11UpgradeEvidenceTests/testV105Baseline_whenSearchV2Unavailable_shouldRemainUsableAtV6AndRetryV7()'
/usr/bin/plutil -insert stoppedSchema -integer 6 "$ATTACHMENTS/unavailable.plist"
/usr/bin/plutil -insert relationalFallbackUsable -bool true "$ATTACHMENTS/unavailable.plist"
/usr/bin/plutil -insert retryUsedFreshCopy -bool true "$ATTACHMENTS/unavailable.plist"
/usr/bin/plutil -insert retryFinalSchema -integer 7 "$ATTACHMENTS/unavailable.plist"
/usr/bin/plutil -insert capability -string unavailable "$ATTACHMENTS/unavailable.plist"

write_attachment rollback.plist \
    'V11UpgradeEvidenceTests/testV105Baseline_whenV5V6OrV7StageFails_shouldRollbackThatStageAndPreserveBaseline()'
for version in 5 6 7; do
    /usr/bin/plutil -insert "v${version}Rollback" -bool true "$ATTACHMENTS/rollback.plist"
    /usr/bin/plutil -insert "v${version}RetryUsedFreshCopy" -bool true "$ATTACHMENTS/rollback.plist"
    /usr/bin/plutil -insert "v${version}RetryFinalSchema" -integer 7 "$ATTACHMENTS/rollback.plist"
done

write_attachment reopen.plist \
    'V11UpgradeEvidenceTests/testUpgradeEvidence_whenReopened_shouldPreserveSlotsTagsCollectionsRulesAndSearch()'
/usr/bin/plutil -insert slotsPreserved -bool true "$ATTACHMENTS/reopen.plist"
/usr/bin/plutil -insert tagsPreserved -bool true "$ATTACHMENTS/reopen.plist"
/usr/bin/plutil -insert collectionsPreserved -bool true "$ATTACHMENTS/reopen.plist"
/usr/bin/plutil -insert rulesPreservedAfterReopen -bool true "$ATTACHMENTS/reopen.plist"
/usr/bin/plutil -insert searchPreserved -bool true "$ATTACHMENTS/reopen.plist"

/usr/bin/plutil -create xml1 "$ATTACHMENTS/cleanup-race.plist"
/usr/bin/plutil -insert testIdentifier -string \
    'V11CleanupOwnershipEvidenceTests/testUpgradeEvidenceCleanupRace_rejectsReplacementStage()' \
    "$ATTACHMENTS/cleanup-race.plist"
/usr/bin/plutil -insert candidateCommit -string "$COMMIT" "$ATTACHMENTS/cleanup-race.plist"
/usr/bin/plutil -insert evidenceRunID -string "$RUN_ID" "$ATTACHMENTS/cleanup-race.plist"
/usr/bin/plutil -insert owner -string V11CleanupOwnershipEvidenceTests "$ATTACHMENTS/cleanup-race.plist"
/usr/bin/plutil -insert stagePath -string /private/tmp/macpaste-cleanup-race-fixture/stage "$ATTACHMENTS/cleanup-race.plist"
/usr/bin/plutil -insert stageDevice -integer 1 "$ATTACHMENTS/cleanup-race.plist"
/usr/bin/plutil -insert createdInode -integer 2 "$ATTACHMENTS/cleanup-race.plist"
/usr/bin/plutil -insert removedOnlyOwnedPath -bool true "$ATTACHMENTS/cleanup-race.plist"
/usr/bin/plutil -insert replacementRejected -bool true "$ATTACHMENTS/cleanup-race.plist"
/usr/bin/plutil -insert replacementFixtureSha256 -string \
    aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa "$ATTACHMENTS/cleanup-race.plist"

cat >"$XCRUN" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ "$*" == *"test-results summary"* ]]; then
    printf '%s\n' '{"failedTests":0,"skippedTests":0,"totalTestCount":5}'
elif [[ "$*" == *"test-results tests"* ]]; then
    printf '%s\n' '{"testNodes":[{"name":"MacPasteHistoryTests","nodeType":"Unit test bundle","children":[{"name":"V11UpgradeEvidenceTests","nodeType":"Test Suite","children":[{"name":"testV105Baseline_whenUpgradedToV110_shouldPreserveDataAndConvergeV5V6V7()","nodeIdentifier":"V11UpgradeEvidenceTests/testV105Baseline_whenUpgradedToV110_shouldPreserveDataAndConvergeV5V6V7()","nodeType":"Test Case","result":"Passed"},{"name":"testV105Baseline_whenSearchV2Unavailable_shouldRemainUsableAtV6AndRetryV7()","nodeIdentifier":"V11UpgradeEvidenceTests/testV105Baseline_whenSearchV2Unavailable_shouldRemainUsableAtV6AndRetryV7()","nodeType":"Test Case","result":"Passed"},{"name":"testV105Baseline_whenV5V6OrV7StageFails_shouldRollbackThatStageAndPreserveBaseline()","nodeIdentifier":"V11UpgradeEvidenceTests/testV105Baseline_whenV5V6OrV7StageFails_shouldRollbackThatStageAndPreserveBaseline()","nodeType":"Test Case","result":"Passed"},{"name":"testUpgradeEvidence_whenReopened_shouldPreserveSlotsTagsCollectionsRulesAndSearch()","nodeIdentifier":"V11UpgradeEvidenceTests/testUpgradeEvidence_whenReopened_shouldPreserveSlotsTagsCollectionsRulesAndSearch()","nodeType":"Test Case","result":"Passed"}]},{"name":"V11CleanupOwnershipEvidenceTests","nodeType":"Test Suite","children":[{"name":"testUpgradeEvidenceCleanupRace_rejectsReplacementStage()","nodeIdentifier":"V11CleanupOwnershipEvidenceTests/testUpgradeEvidenceCleanupRace_rejectsReplacementStage()","nodeType":"Test Case","result":"Passed"}]}]}]}'
else
    exit 64
fi
EOF
chmod +x "$XCRUN"

failures=()
run_producer() {
    MACPASTE_HISTORY_UPGRADE_EVIDENCE_TEST_MODE=1 \
    MACPASTE_HISTORY_XCRUN="$XCRUN" \
    "$PRODUCER" --xcresult "$XCRESULT" --test-evidence-dir "$ATTACHMENTS" \
        --output-dir "$OUTPUT" --candidate-commit "$COMMIT"
}

if [[ ! -x "$PRODUCER" ]]; then
    failures+=("missing producer")
elif ! run_producer >/dev/null 2>&1; then
    failures+=("valid machine-generated attachments were rejected")
else
    [[ -f "$OUTPUT/upgrade-evidence.plist" ]] || failures+=("metadata missing")
    [[ -f "$OUTPUT/.upgrade-evidence-produced" ]] || failures+=("producer provenance marker missing")
    /usr/bin/python3 - "$OUTPUT/.upgrade-evidence-produced" "$COMMIT" "$RUN_ID" <<'PY' || failures+=("producer marker is not a canonical artifact manifest")
import json, re, sys
with open(sys.argv[1], encoding="utf-8") as stream:
    value = json.load(stream)
assert value["format"] == 3 and value["candidateCommit"] == sys.argv[2]
assert value["runID"] == sys.argv[3]
assert value["sourceTree"] == "test-fixture"
assert set(value["artifacts"]) == {
    "baseline.sha256", "database-health.plist", "focused-upgrade-tests.xcresult",
    "reopen-summary.plist", "rollback-retry-summary.plist",
    "cleanup-ownership-attestation.json",
    "supported-capability-summary.plist", "unavailable-capability-summary.plist",
    "upgrade-evidence.plist",
}
assert all(re.fullmatch(r"[0-9a-f]{64}", digest) for digest in value["artifacts"].values())
PY
    if rg -q 'plutil -insert (candidateCommit|evidenceRunID).*test_evidence_dir' "$PRODUCER"; then
        failures+=("producer can relabel old xcresult attachments after the run")
    fi
    if ! rg -q 'launchctl setenv MACPASTE_UPGRADE_EVIDENCE_COMMIT' "$PRODUCER" ||
       ! rg -q 'launchctl setenv MACPASTE_UPGRADE_EVIDENCE_RUN_ID' "$PRODUCER" ||
       ! rg -q 'launchctl unsetenv MACPASTE_UPGRADE_EVIDENCE_COMMIT' "$PRODUCER" ||
       ! rg -q 'launchctl unsetenv MACPASTE_UPGRADE_EVIDENCE_RUN_ID' "$PRODUCER"; then
        failures+=("production XCTest host does not receive and clear exact upgrade evidence identity")
    fi
    if rg -q 'INFOPLIST_KEY_MACPASTEUpgradeEvidence(Commit|RunID)' "$PRODUCER"; then
        failures+=("producer still relies on absent generated test-bundle Info.plist keys")
    fi
    for evidence_test in \
        testV105Baseline_whenUpgradedToV110_shouldPreserveDataAndConvergeV5V6V7 \
        testV105Baseline_whenSearchV2Unavailable_shouldRemainUsableAtV6AndRetryV7 \
        testV105Baseline_whenV5V6OrV7StageFails_shouldRollbackThatStageAndPreserveBaseline \
        testUpgradeEvidence_whenReopened_shouldPreserveSlotsTagsCollectionsRulesAndSearch; do
        if ! rg -Fq -- "-only-testing:MacPasteHistoryTests/V11UpgradeEvidenceTests/$evidence_test" "$PRODUCER"; then
            failures+=("collector does not select all four migration machine-evidence tests")
            break
        fi
    done
    if ! rg -Fq -- '-only-testing:MacPasteHistoryTests/V11CleanupOwnershipEvidenceTests/testUpgradeEvidenceCleanupRace_rejectsReplacementStage' "$PRODUCER"; then
        failures+=("collector does not select the cleanup ownership XCTest")
    fi
    if [[ "$(rg -c 'verify_candidate_source' "$PRODUCER" || true)" -lt 4 ]]; then
        failures+=("collector does not recheck exact clean source after run/export/before publish")
    fi
    if ! rg -q 'rename-directory-exclusive.py.*stage.*output_dir' "$PRODUCER"; then
        failures+=("producer does not atomically publish an owned sibling staging directory")
    fi
    if ! rg -Fq 'cleanup-owned-directory.py" "$stage" "$stage_identity"' "$PRODUCER"; then
        failures+=("producer does not use descriptor-relative identity-bound staging cleanup")
    fi
    rm -rf "$OUTPUT"
    stage_swap_hook="$TEST_ROOT/replace-stage-before-cleanup"
    printf '%s\n' '#!/usr/bin/env bash' 'set -euo pipefail' \
        'stage_path="$(find "$MACPASTE_HISTORY_STAGE_PARENT" -maxdepth 1 -type d -name ".macpastehistory-v11-evidence.*" -print -quit)"' \
        '[[ -n "$stage_path" ]]' \
        'mv "$stage_path" "$MACPASTE_HISTORY_HELD_STAGE"' \
        'mkdir "$stage_path"' \
        'printf competitor >"$stage_path/owned-by-competitor"' \
        'exit 27' >"$stage_swap_hook"
    chmod +x "$stage_swap_hook"
    if MACPASTE_HISTORY_UPGRADE_EVIDENCE_TEST_MODE=1 \
        MACPASTE_HISTORY_XCRUN="$XCRUN" \
        MACPASTE_HISTORY_UPGRADE_EVIDENCE_BEFORE_PUBLISH_HOOK="$stage_swap_hook" \
        MACPASTE_HISTORY_STAGE_PARENT="$TEST_ROOT" \
        MACPASTE_HISTORY_HELD_STAGE="$TEST_ROOT/held-stage" \
        "$PRODUCER" --xcresult "$XCRESULT" --test-evidence-dir "$ATTACHMENTS" \
            --output-dir "$OUTPUT" --candidate-commit "$COMMIT" >/dev/null 2>&1; then
        failures+=("replaced stage fixture unexpectedly published")
    fi
    replacement="$(find "$TEST_ROOT" -maxdepth 1 -type d -name '.macpastehistory-v11-evidence.*' -print -quit)"
    if [[ -z "$replacement" || ! -f "$replacement/owned-by-competitor" ]]; then
        failures+=("producer cleanup deleted the replacement stage path")
    else
        rm "$replacement/owned-by-competitor"
        rmdir "$replacement"
    fi
    [[ -d "$TEST_ROOT/held-stage" ]] || failures+=("test did not retain the originally owned stage")

    rm -rf "$OUTPUT"
    after_check_hook="$TEST_ROOT/replace-stage-after-ownership-check"
    printf '%s\n' '#!/usr/bin/env bash' 'set -euo pipefail' \
        'stage_path="$(find "$MACPASTE_HISTORY_STAGE_PARENT" -maxdepth 1 -type d -name ".macpastehistory-v11-evidence.*" -print -quit)"' \
        '[[ -n "$stage_path" ]]' \
        'mv "$stage_path" "$MACPASTE_HISTORY_HELD_STAGE"' \
        'mkdir "$stage_path"' \
        'printf competitor >"$stage_path/owned-by-competitor"' \
        'printf invoked >"$MACPASTE_HISTORY_HOOK_MARKER"' >"$after_check_hook"
    chmod +x "$after_check_hook"
    if MACPASTE_HISTORY_UPGRADE_EVIDENCE_TEST_MODE=1 \
        MACPASTE_HISTORY_XCRUN="$XCRUN" \
        MACPASTE_HISTORY_UPGRADE_EVIDENCE_AFTER_STAGE_CHECK_HOOK="$after_check_hook" \
        MACPASTE_HISTORY_STAGE_PARENT="$TEST_ROOT" \
        MACPASTE_HISTORY_HELD_STAGE="$TEST_ROOT/held-stage-after-check" \
        MACPASTE_HISTORY_HOOK_MARKER="$TEST_ROOT/after-check-hook-invoked" \
        "$PRODUCER" --xcresult "$XCRESULT" --test-evidence-dir "$ATTACHMENTS" \
            --output-dir "$OUTPUT" --candidate-commit "$COMMIT" >/dev/null 2>&1; then
        failures+=("replacement after ownership check was published")
    fi
    [[ -f "$TEST_ROOT/after-check-hook-invoked" ]] || failures+=("post-check replacement hook was not exercised")
    [[ ! -e "$OUTPUT" ]] || failures+=("foreign stage appeared at published output path")
    replacement="$(find "$TEST_ROOT" -maxdepth 1 -type d -name '.macpastehistory-v11-evidence.*' -print -quit)"
    [[ -n "$replacement" && -f "$replacement/owned-by-competitor" ]] || \
        failures+=("post-check replacement stage was not preserved")
    [[ -d "$TEST_ROOT/held-stage-after-check" ]] || failures+=("post-check owned stage was not retained")

    rm -rf "$OUTPUT"
    after_publish_hook="$TEST_ROOT/replace-after-publication"
    printf '%s\n' '#!/usr/bin/env bash' 'set -euo pipefail' \
        'mv "$MACPASTE_HISTORY_PUBLISHED_OUTPUT" "$MACPASTE_HISTORY_HELD_PUBLISHED"' \
        'mkdir "$MACPASTE_HISTORY_PUBLISHED_OUTPUT"' \
        'printf competitor >"$MACPASTE_HISTORY_PUBLISHED_OUTPUT/owned-by-competitor"' \
        'printf invoked >"$MACPASTE_HISTORY_HOOK_MARKER"' >"$after_publish_hook"
    chmod +x "$after_publish_hook"
    if MACPASTE_HISTORY_UPGRADE_EVIDENCE_TEST_MODE=1 \
        MACPASTE_HISTORY_XCRUN="$XCRUN" \
        MACPASTE_HISTORY_UPGRADE_EVIDENCE_AFTER_PUBLISH_HOOK="$after_publish_hook" \
        MACPASTE_HISTORY_PUBLISHED_OUTPUT="$OUTPUT" \
        MACPASTE_HISTORY_HELD_PUBLISHED="$TEST_ROOT/held-published" \
        MACPASTE_HISTORY_HOOK_MARKER="$TEST_ROOT/after-publish-hook-invoked" \
        "$PRODUCER" --xcresult "$XCRESULT" --test-evidence-dir "$ATTACHMENTS" \
            --output-dir "$OUTPUT" --candidate-commit "$COMMIT" >/dev/null 2>&1; then
        failures+=("replacement after publication was accepted")
    fi
    [[ -f "$TEST_ROOT/after-publish-hook-invoked" ]] || failures+=("post-publication replacement hook was not exercised")
    [[ -f "$OUTPUT/owned-by-competitor" ]] || failures+=("post-publication replacement was removed")
    [[ -d "$TEST_ROOT/held-published" ]] || failures+=("original published evidence was not retained by fixture")

    rm -rf "$OUTPUT"
    rehash_hook="$TEST_ROOT/rehash-after-publication"
    printf '%s\n' '#!/usr/bin/env bash' 'set -euo pipefail' \
        'printf forged >"$MACPASTE_HISTORY_PUBLISHED_OUTPUT/baseline.sha256"' \
        '/usr/bin/python3 "$MACPASTE_HISTORY_MANIFEST_SCRIPT" "$MACPASTE_HISTORY_PUBLISHED_OUTPUT" "$MACPASTE_HISTORY_EXPECTED_COMMIT" "$MACPASTE_HISTORY_EXPECTED_RUN_ID" test-fixture "$MACPASTE_HISTORY_PUBLISHED_OUTPUT/.upgrade-evidence-produced"' \
        'printf invoked >"$MACPASTE_HISTORY_HOOK_MARKER"' >"$rehash_hook"
    chmod +x "$rehash_hook"
    if MACPASTE_HISTORY_UPGRADE_EVIDENCE_TEST_MODE=1 \
        MACPASTE_HISTORY_XCRUN="$XCRUN" \
        MACPASTE_HISTORY_UPGRADE_EVIDENCE_AFTER_PUBLISH_HOOK="$rehash_hook" \
        MACPASTE_HISTORY_PUBLISHED_OUTPUT="$OUTPUT" \
        MACPASTE_HISTORY_MANIFEST_SCRIPT="$REPO_ROOT/scripts/v1-1-upgrade-manifest.py" \
        MACPASTE_HISTORY_EXPECTED_COMMIT="$COMMIT" \
        MACPASTE_HISTORY_EXPECTED_RUN_ID="$RUN_ID" \
        MACPASTE_HISTORY_HOOK_MARKER="$TEST_ROOT/after-publish-rehash-invoked" \
        "$PRODUCER" --xcresult "$XCRESULT" --test-evidence-dir "$ATTACHMENTS" \
            --output-dir "$OUTPUT" --candidate-commit "$COMMIT" >/dev/null 2>&1; then
        failures+=("rehashing a mutated published artifact was accepted")
    fi
    [[ -f "$TEST_ROOT/after-publish-rehash-invoked" ]] || failures+=("post-publication rehash hook was not exercised")

    rm -rf "$OUTPUT"
    collision_hook="$TEST_ROOT/create-collision"
    printf '%s\n' '#!/usr/bin/env bash' 'mkdir "$MACPASTE_HISTORY_COLLISION_OUTPUT"' \
        'printf competitor >"$MACPASTE_HISTORY_COLLISION_OUTPUT/owned-by-competitor"' >"$collision_hook"
    chmod +x "$collision_hook"
    if MACPASTE_HISTORY_UPGRADE_EVIDENCE_TEST_MODE=1 \
        MACPASTE_HISTORY_XCRUN="$XCRUN" \
        MACPASTE_HISTORY_UPGRADE_EVIDENCE_BEFORE_PUBLISH_HOOK="$collision_hook" \
        MACPASTE_HISTORY_COLLISION_OUTPUT="$OUTPUT" \
        "$PRODUCER" --xcresult "$XCRESULT" --test-evidence-dir "$ATTACHMENTS" \
            --output-dir "$OUTPUT" --candidate-commit "$COMMIT" >/dev/null 2>&1; then
        failures+=("publication collision after absence check was accepted")
    fi
    if [[ -e "$OUTPUT/owned-by-competitor" && \
          -e "$OUTPUT/.upgrade-evidence-produced" ]]; then
        failures+=("stage was nested into competitor output")
    fi
    [[ -f "$OUTPUT/owned-by-competitor" ]] || failures+=("collision cleanup deleted competitor output")

    /usr/bin/python3 - "$PRODUCER" <<'PY' || failures+=("cleanup trap is installed after xcodebuild can create a partial result")
import sys
source=open(sys.argv[1]).read()
assert source.index("trap cleanup EXIT") < source.index("/usr/bin/xcodebuild")
PY

    rm -rf "$OUTPUT"
    /usr/bin/plutil -replace candidateCommit -string fedcba9876543210fedcba9876543210fedcba98 \
        "$ATTACHMENTS/supported.plist"
    if run_producer >/dev/null 2>&1; then failures+=("attachment commit mismatch accepted"); fi

    /usr/bin/plutil -replace candidateCommit -string "$COMMIT" "$ATTACHMENTS/supported.plist"
    rm -rf "$OUTPUT"
    /usr/bin/plutil -replace evidenceRunID -string 99999999-8888-7777-6666-555555555555 \
        "$ATTACHMENTS/reopen.plist"
    if run_producer >/dev/null 2>&1; then failures+=("mixed evidence run accepted"); fi

    /usr/bin/plutil -replace evidenceRunID -string "$RUN_ID" "$ATTACHMENTS/reopen.plist"
    rm -rf "$OUTPUT"
    /usr/bin/plutil -replace testIdentifier -string \
        'UnrelatedTests/testUnrelated()' "$ATTACHMENTS/reopen.plist"
    if run_producer >/dev/null 2>&1; then failures+=("wrong attachment test identifier accepted"); fi

    /usr/bin/plutil -replace testIdentifier -string \
        'V11UpgradeEvidenceTests/testUpgradeEvidence_whenReopened_shouldPreserveSlotsTagsCollectionsRulesAndSearch()' \
        "$ATTACHMENTS/reopen.plist"
    rm -rf "$OUTPUT"
    printf '%s\n' 'clipboard_payload=forbidden' >"$ATTACHMENTS/unsafe.log"
    if run_producer >/dev/null 2>&1; then failures+=("payload-shaped attachment accepted"); fi

    rm "$ATTACHMENTS/unsafe.log"
    /usr/bin/plutil -replace actualBaselineSHA256After -string cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc \
        "$ATTACHMENTS/supported.plist"
    rm -rf "$OUTPUT"
    if run_producer >/dev/null 2>&1; then failures+=("actual fixture digest drift accepted"); fi

    /usr/bin/plutil -replace actualBaselineSHA256After -string "$BASELINE_SHA" \
        "$ATTACHMENTS/supported.plist"
    rm -rf "$OUTPUT"
    /usr/bin/plutil -replace replacementRejected -bool false "$ATTACHMENTS/cleanup-race.plist"
    if run_producer >/dev/null 2>&1; then failures+=("invalid cleanup-race evidence accepted"); fi
    /usr/bin/plutil -replace replacementRejected -bool true "$ATTACHMENTS/cleanup-race.plist"
    for file in supported unavailable rollback reopen; do
        /usr/bin/plutil -replace actualBaselineSHA256Before \
            -string bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb \
            "$ATTACHMENTS/$file.plist"
        /usr/bin/plutil -replace actualBaselineSHA256After \
            -string bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb \
            "$ATTACHMENTS/$file.plist"
    done
    rm -rf "$OUTPUT"
    if run_producer >/dev/null 2>&1; then failures+=("actual fixture digest differs from declared baseline accepted"); fi
fi

if [[ "${#failures[@]}" -gt 0 ]]; then
    printf 'FAIL: %s\n' "${failures[@]}" >&2
    exit 1
fi
echo "PASS: V1.1 upgrade evidence producer contract"
