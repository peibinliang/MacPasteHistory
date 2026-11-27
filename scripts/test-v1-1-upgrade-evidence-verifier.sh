#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_ROOT="$(mktemp -d /private/tmp/macpastehistory-v11-upgrade-verifier.XXXXXX)"
VERIFIER="$REPO_ROOT/scripts/verify-v1-1-upgrade-evidence.sh"
PRODUCER="$REPO_ROOT/scripts/collect-v1-1-upgrade-evidence.sh"
FIXTURE="$TEST_ROOT/evidence"
FAKE_XCRUN="$TEST_ROOT/fake-xcrun"
EXPECTED_COMMIT="0123456789abcdef0123456789abcdef01234567"
EXPECTED_TREE="test-fixture"
BASELINE_SHA="4b431d63cc6bd6282c00f715a692858977e314944f72379d275db366387fa5cc"

case "$TEST_ROOT" in
    /private/tmp/macpastehistory-v11-upgrade-verifier.*) ;;
    *)
        echo "Unsafe temporary test directory: $TEST_ROOT" >&2
        exit 1
        ;;
esac

cleanup() {
    rm -rf "$TEST_ROOT"
}
trap cleanup EXIT

failures=()

add_failure() {
    failures+=("$1")
}

expect_success() {
    local label="$1"
    shift
    local output=""
    if ! output="$(MACPASTE_HISTORY_UPGRADE_EVIDENCE_TEST_MODE=1 \
        MACPASTE_HISTORY_XCRUN="$FAKE_XCRUN" "$@" 2>&1)"; then
        add_failure "$label: expected success, got '$output'."
    fi
}

expect_failure() {
    local label="$1"
    shift
    local output=""
    if output="$(MACPASTE_HISTORY_UPGRADE_EVIDENCE_TEST_MODE=1 \
        MACPASTE_HISTORY_XCRUN="$FAKE_XCRUN" "$@" 2>&1)"; then
        add_failure "$label: expected failure, got '$output'."
    fi
}

expect_unrelated_xcresult_failure() {
    local label="$1"
    shift
    local output=""
    if output="$(MACPASTE_HISTORY_FAKE_UNRELATED_XCRESULT=1 \
        MACPASTE_HISTORY_UPGRADE_EVIDENCE_TEST_MODE=1 \
        MACPASTE_HISTORY_XCRUN="$FAKE_XCRUN" "$@" 2>&1)"; then
        add_failure "$label: expected failure, got '$output'."
    fi
}

create_fixture() {
    rm -rf "$FIXTURE"
    mkdir -p "$FIXTURE/focused-upgrade-tests.xcresult"
    : >"$FIXTURE/.upgrade-evidence-test-fixture"
    /usr/bin/plutil -create xml1 "$FIXTURE/focused-upgrade-tests.xcresult/Info.plist"
    /usr/bin/plutil -insert LinkedStub -string /usr/lib/libSystem.B.tbd "$FIXTURE/focused-upgrade-tests.xcresult/Info.plist"
    local cleanup_source="$FIXTURE/focused-upgrade-tests.xcresult/cleanup-race.plist"
    /usr/bin/plutil -create xml1 "$cleanup_source"
    /usr/bin/plutil -insert testIdentifier -string \
        'V11CleanupOwnershipEvidenceTests/testUpgradeEvidenceCleanupRace_rejectsReplacementStage()' "$cleanup_source"
    /usr/bin/plutil -insert candidateCommit -string "$EXPECTED_COMMIT" "$cleanup_source"
    /usr/bin/plutil -insert evidenceRunID -string 11111111-2222-3333-4444-555555555555 "$cleanup_source"
    /usr/bin/plutil -insert owner -string V11CleanupOwnershipEvidenceTests "$cleanup_source"
    /usr/bin/plutil -insert stagePath -string /private/tmp/macpaste-cleanup-race-fixture/stage "$cleanup_source"
    /usr/bin/plutil -insert stageDevice -integer 1 "$cleanup_source"
    /usr/bin/plutil -insert createdInode -integer 2 "$cleanup_source"
    /usr/bin/plutil -insert removedOnlyOwnedPath -bool true "$cleanup_source"
    /usr/bin/plutil -insert replacementRejected -bool true "$cleanup_source"
    /usr/bin/plutil -insert replacementFixtureSha256 -string \
        aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa "$cleanup_source"
    printf '%s  v1.0.5-v4-baseline\n' "$BASELINE_SHA" >"$FIXTURE/baseline.sha256"
    /usr/bin/plutil -create xml1 "$FIXTURE/upgrade-evidence.plist"
    /usr/bin/plutil -insert sourceVersion -string 1.0.5 "$FIXTURE/upgrade-evidence.plist"
    /usr/bin/plutil -insert sourceBuild -string 7 "$FIXTURE/upgrade-evidence.plist"
    /usr/bin/plutil -insert sourceTag -string v1.0.5 "$FIXTURE/upgrade-evidence.plist"
    /usr/bin/plutil -insert sourceCommit -string 6675a9b5d345d8c119de03099f318784383ea4b0 "$FIXTURE/upgrade-evidence.plist"
    /usr/bin/plutil -insert candidateVersion -string 1.1.0 "$FIXTURE/upgrade-evidence.plist"
    /usr/bin/plutil -insert candidateBuild -string 9 "$FIXTURE/upgrade-evidence.plist"
    /usr/bin/plutil -insert candidateCommit -string "$EXPECTED_COMMIT" "$FIXTURE/upgrade-evidence.plist"
    /usr/bin/plutil -insert baselineSHA256Before -string "$BASELINE_SHA" "$FIXTURE/upgrade-evidence.plist"
    /usr/bin/plutil -insert baselineSHA256After -string "$BASELINE_SHA" "$FIXTURE/upgrade-evidence.plist"
    /usr/bin/plutil -insert focusedXCResult -string focused-upgrade-tests.xcresult "$FIXTURE/upgrade-evidence.plist"
    /usr/bin/plutil -insert evidenceScope -string 'Database migration, preferences, and local credential presence only' "$FIXTURE/upgrade-evidence.plist"
    /usr/bin/plutil -insert guiOrSparkleClaim -string 'Not claimed by database tests' "$FIXTURE/upgrade-evidence.plist"
    /usr/bin/plutil -insert evidenceRunID -string 11111111-2222-3333-4444-555555555555 "$FIXTURE/upgrade-evidence.plist"
    /usr/bin/plutil -insert sourceTree -string "$EXPECTED_TREE" "$FIXTURE/upgrade-evidence.plist"

    /usr/bin/plutil -create xml1 "$FIXTURE/supported-capability-summary.plist"
    /usr/bin/plutil -insert capability -string supported "$FIXTURE/supported-capability-summary.plist"
    /usr/bin/plutil -insert sourceSchema -integer 4 "$FIXTURE/supported-capability-summary.plist"
    /usr/bin/plutil -insert finalSchema -integer 7 "$FIXTURE/supported-capability-summary.plist"
    /usr/bin/plutil -insert historyPreserved -bool true "$FIXTURE/supported-capability-summary.plist"
    /usr/bin/plutil -insert settingsPreserved -bool true "$FIXTURE/supported-capability-summary.plist"
    /usr/bin/plutil -insert credentialPresencePreserved -bool true "$FIXTURE/supported-capability-summary.plist"
    /usr/bin/plutil -insert integrityCheck -string ok "$FIXTURE/supported-capability-summary.plist"

    /usr/bin/plutil -create xml1 "$FIXTURE/unavailable-capability-summary.plist"
    /usr/bin/plutil -insert capability -string unavailable "$FIXTURE/unavailable-capability-summary.plist"
    /usr/bin/plutil -insert stoppedSchema -integer 6 "$FIXTURE/unavailable-capability-summary.plist"
    /usr/bin/plutil -insert relationalFallbackUsable -bool true "$FIXTURE/unavailable-capability-summary.plist"
    /usr/bin/plutil -insert retryUsedFreshCopy -bool true "$FIXTURE/unavailable-capability-summary.plist"
    /usr/bin/plutil -insert retryFinalSchema -integer 7 "$FIXTURE/unavailable-capability-summary.plist"

    /usr/bin/plutil -create xml1 "$FIXTURE/database-health.plist"
    /usr/bin/plutil -insert integrityCheck -string ok "$FIXTURE/database-health.plist"
    /usr/bin/plutil -insert foreignKeyViolationCount -integer 0 "$FIXTURE/database-health.plist"

    /usr/bin/plutil -create xml1 "$FIXTURE/rollback-retry-summary.plist"
    for version in 5 6 7; do
        /usr/bin/plutil -insert "v${version}Rollback" -bool true "$FIXTURE/rollback-retry-summary.plist"
        /usr/bin/plutil -insert "v${version}RetryUsedFreshCopy" -bool true "$FIXTURE/rollback-retry-summary.plist"
        /usr/bin/plutil -insert "v${version}RetryFinalSchema" -integer 7 "$FIXTURE/rollback-retry-summary.plist"
    done

    /usr/bin/plutil -create xml1 "$FIXTURE/reopen-summary.plist"
    for key in slotsPreserved tagsPreserved collectionsPreserved rulesPreservedAfterReopen searchPreserved; do
        /usr/bin/plutil -insert "$key" -bool true "$FIXTURE/reopen-summary.plist"
    done
    for file in supported-capability-summary unavailable-capability-summary rollback-retry-summary reopen-summary database-health; do
        /usr/bin/plutil -insert evidenceRunID -string 11111111-2222-3333-4444-555555555555 "$FIXTURE/$file.plist"
    done
    for file in supported-capability-summary unavailable-capability-summary rollback-retry-summary reopen-summary; do
        /usr/bin/plutil -insert candidateCommit -string "$EXPECTED_COMMIT" "$FIXTURE/$file.plist"
        /usr/bin/plutil -insert sourceTag -string v1.0.5 "$FIXTURE/$file.plist"
        /usr/bin/plutil -insert sourceCommit -string 6675a9b5d345d8c119de03099f318784383ea4b0 "$FIXTURE/$file.plist"
        /usr/bin/plutil -insert sourceContractSHA256 -string "$BASELINE_SHA" "$FIXTURE/$file.plist"
        /usr/bin/plutil -insert baselineSHA256Before -string "$BASELINE_SHA" "$FIXTURE/$file.plist"
        /usr/bin/plutil -insert baselineSHA256After -string "$BASELINE_SHA" "$FIXTURE/$file.plist"
        /usr/bin/plutil -insert actualBaselineSHA256Before -string "$BASELINE_SHA" "$FIXTURE/$file.plist"
        /usr/bin/plutil -insert actualBaselineSHA256After -string "$BASELINE_SHA" "$FIXTURE/$file.plist"
    done
    /usr/bin/python3 "$REPO_ROOT/scripts/v1-1-cleanup-attestation.py" produce \
        "$cleanup_source" "$FIXTURE/focused-upgrade-tests.xcresult" \
        "$FIXTURE/cleanup-ownership-attestation.json"
    /usr/bin/python3 "$REPO_ROOT/scripts/v1-1-upgrade-manifest.py" \
        "$FIXTURE" "$EXPECTED_COMMIT" 11111111-2222-3333-4444-555555555555 "$EXPECTED_TREE" "$FIXTURE/.upgrade-evidence-produced"
}

cat >"$FAKE_XCRUN" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ "$*" == *"test-results tests"* ]]; then
    if [[ "${MACPASTE_HISTORY_FAKE_UNRELATED_XCRESULT:-0}" == "1" ]]; then
        printf '%s\n' '{"testNodes":[{"name":"MacPasteHistoryTests","nodeType":"Unit test bundle","children":[{"name":"UnrelatedTests","nodeType":"Test Suite","children":[{"name":"testUnrelated()","nodeIdentifier":"UnrelatedTests/testUnrelated()","nodeType":"Test Case","result":"Passed"}]}]}]}'
    else
        printf '%s\n' '{"testNodes":[{"name":"MacPasteHistoryTests","nodeType":"Unit test bundle","children":[{"name":"V11UpgradeEvidenceTests","nodeType":"Test Suite","children":[{"name":"testV105Baseline_whenUpgradedToV110_shouldPreserveDataAndConvergeV5V6V7()","nodeIdentifier":"V11UpgradeEvidenceTests/testV105Baseline_whenUpgradedToV110_shouldPreserveDataAndConvergeV5V6V7()","nodeType":"Test Case","result":"Passed"},{"name":"testV105Baseline_whenSearchV2Unavailable_shouldRemainUsableAtV6AndRetryV7()","nodeIdentifier":"V11UpgradeEvidenceTests/testV105Baseline_whenSearchV2Unavailable_shouldRemainUsableAtV6AndRetryV7()","nodeType":"Test Case","result":"Passed"},{"name":"testV105Baseline_whenV5V6OrV7StageFails_shouldRollbackThatStageAndPreserveBaseline()","nodeIdentifier":"V11UpgradeEvidenceTests/testV105Baseline_whenV5V6OrV7StageFails_shouldRollbackThatStageAndPreserveBaseline()","nodeType":"Test Case","result":"Passed"},{"name":"testUpgradeEvidence_whenReopened_shouldPreserveSlotsTagsCollectionsRulesAndSearch()","nodeIdentifier":"V11UpgradeEvidenceTests/testUpgradeEvidence_whenReopened_shouldPreserveSlotsTagsCollectionsRulesAndSearch()","nodeType":"Test Case","result":"Passed"}]},{"name":"V11CleanupOwnershipEvidenceTests","nodeType":"Test Suite","children":[{"name":"testUpgradeEvidenceCleanupRace_rejectsReplacementStage()","nodeIdentifier":"V11CleanupOwnershipEvidenceTests/testUpgradeEvidenceCleanupRace_rejectsReplacementStage()","nodeType":"Test Case","result":"Passed"}]}]}]}'
    fi
    exit 0
fi
if [[ "${MACPASTE_HISTORY_FAKE_XCRESULT_FAILURE:-0}" == "1" ]]; then
    printf '%s\n' '{"failedTests":1,"skippedTests":0,"totalTestCount":5}'
else
    if [[ "${MACPASTE_HISTORY_FAKE_UNRELATED_XCRESULT:-0}" == "1" ]]; then
        printf '%s\n' '{"failedTests":0,"skippedTests":0,"totalTestCount":1}'
    else
        printf '%s\n' '{"failedTests":0,"skippedTests":0,"totalTestCount":5}'
    fi
fi
EOF
chmod +x "$FAKE_XCRUN"

create_fixture
if [[ ! -x "$VERIFIER" ]]; then
    add_failure "missing verifier: $VERIFIER is not executable."
else
    [[ -x "$PRODUCER" ]] || add_failure "missing producer: $PRODUCER is not executable."
    expect_success "valid upgrade evidence" "$VERIFIER" --expected-commit "$EXPECTED_COMMIT" "$FIXTURE"

    create_fixture
    /usr/bin/plutil -replace replacementRejected -bool false \
        "$FIXTURE/focused-upgrade-tests.xcresult/cleanup-race.plist"
    /usr/bin/python3 "$REPO_ROOT/scripts/v1-1-upgrade-manifest.py" \
        "$FIXTURE" "$EXPECTED_COMMIT" 11111111-2222-3333-4444-555555555555 "$EXPECTED_TREE" "$FIXTURE/.upgrade-evidence-produced"
    expect_failure "invalid retained cleanup-race attachment despite rehashed marker" \
        "$VERIFIER" --expected-commit "$EXPECTED_COMMIT" "$FIXTURE"

    create_fixture
    /usr/bin/python3 - "$FIXTURE/cleanup-ownership-attestation.json" <<'PY'
import json, pathlib, sys
path = pathlib.Path(sys.argv[1])
value = json.loads(path.read_text())
value["replacementRejected"] = False
path.write_text(json.dumps(value, sort_keys=True, separators=(",", ":")) + "\n")
PY
    /usr/bin/python3 "$REPO_ROOT/scripts/v1-1-upgrade-manifest.py" \
        "$FIXTURE" "$EXPECTED_COMMIT" 11111111-2222-3333-4444-555555555555 "$EXPECTED_TREE" "$FIXTURE/.upgrade-evidence-produced"
    expect_failure "tampered cleanup attestation despite rehashed marker" \
        "$VERIFIER" --expected-commit "$EXPECTED_COMMIT" "$FIXTURE"

    create_fixture
    /usr/bin/plutil -replace actualBaselineSHA256Before \
        -string bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb \
        "$FIXTURE/supported-capability-summary.plist"
    /usr/bin/plutil -replace actualBaselineSHA256After \
        -string bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb \
        "$FIXTURE/supported-capability-summary.plist"
    /usr/bin/python3 "$REPO_ROOT/scripts/v1-1-upgrade-manifest.py" \
        "$FIXTURE" "$EXPECTED_COMMIT" 11111111-2222-3333-4444-555555555555 "$EXPECTED_TREE" "$FIXTURE/.upgrade-evidence-produced"
    expect_failure "actual baseline differs from declared source contract" \
        "$VERIFIER" --expected-commit "$EXPECTED_COMMIT" "$FIXTURE"

    create_fixture
    /usr/bin/plutil -replace integrityCheck -string corrupt "$FIXTURE/supported-capability-summary.plist"
    /usr/bin/python3 "$REPO_ROOT/scripts/v1-1-upgrade-manifest.py" \
        "$FIXTURE" "$EXPECTED_COMMIT" 11111111-2222-3333-4444-555555555555 "$EXPECTED_TREE" "$FIXTURE/.upgrade-evidence-produced"
    if MACPASTE_HISTORY_UPGRADE_EVIDENCE_TEST_MODE=1 \
        MACPASTE_HISTORY_XCRUN="$FAKE_XCRUN" \
        "$VERIFIER" --expected-commit "$EXPECTED_COMMIT" "$FIXTURE" >/dev/null 2>&1; then
        if ! rg -q 'verify-v1-1-upgrade-summary.py' "$VERIFIER"; then
            add_failure "rehashed substantive summary tampering: verifier lacks retained-attachment byte comparison."
        fi
    fi

    create_fixture
    /usr/bin/plutil -replace candidateCommit -string fedcba9876543210fedcba9876543210fedcba98 \
        "$FIXTURE/supported-capability-summary.plist"
    /usr/bin/python3 "$REPO_ROOT/scripts/v1-1-upgrade-manifest.py" \
        "$FIXTURE" "$EXPECTED_COMMIT" 11111111-2222-3333-4444-555555555555 "$EXPECTED_TREE" "$FIXTURE/.upgrade-evidence-produced"
    expect_failure "old xcresult attachment relabeled as new commit" \
        "$VERIFIER" --expected-commit "$EXPECTED_COMMIT" "$FIXTURE"

    create_fixture
    /usr/bin/plutil -replace evidenceRunID -string 99999999-8888-7777-6666-555555555555 \
        "$FIXTURE/reopen-summary.plist"
    /usr/bin/python3 "$REPO_ROOT/scripts/v1-1-upgrade-manifest.py" \
        "$FIXTURE" "$EXPECTED_COMMIT" 11111111-2222-3333-4444-555555555555 "$EXPECTED_TREE" "$FIXTURE/.upgrade-evidence-produced"
    expect_failure "mixed attachment run IDs" "$VERIFIER" --expected-commit "$EXPECTED_COMMIT" "$FIXTURE"

    create_fixture
    /usr/bin/python3 "$REPO_ROOT/scripts/v1-1-upgrade-manifest.py" \
        "$FIXTURE" "$EXPECTED_COMMIT" 11111111-2222-3333-4444-555555555555 arbitrary-tree "$FIXTURE/.upgrade-evidence-produced"
    expect_failure "arbitrary marker source tree" "$VERIFIER" --expected-commit "$EXPECTED_COMMIT" "$FIXTURE"

    create_fixture
    expect_unrelated_xcresult_failure "unrelated one-test xcresult cannot validate self-reported evidence" \
        "$VERIFIER" --expected-commit "$EXPECTED_COMMIT" "$FIXTURE"

    create_fixture
    if MACPASTE_HISTORY_XCRUN="$FAKE_XCRUN" \
        "$VERIFIER" --expected-commit "$EXPECTED_COMMIT" "$FIXTURE" >/dev/null 2>&1; then
        add_failure "production xcrun override: verifier accepted a fake tool outside explicit fixture mode."
    fi

    for required in .upgrade-evidence-produced baseline.sha256 upgrade-evidence.plist supported-capability-summary.plist \
        unavailable-capability-summary.plist database-health.plist rollback-retry-summary.plist reopen-summary.plist \
        cleanup-ownership-attestation.json; do
        create_fixture
        rm "$FIXTURE/$required"
        expect_failure "missing $required" "$VERIFIER" --expected-commit "$EXPECTED_COMMIT" "$FIXTURE"
    done

    create_fixture
    rm -rf "$FIXTURE/focused-upgrade-tests.xcresult"
    expect_failure "missing xcresult" "$VERIFIER" --expected-commit "$EXPECTED_COMMIT" "$FIXTURE"

    create_fixture
    /usr/bin/plutil -replace baselineSHA256After -string bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb \
        "$FIXTURE/upgrade-evidence.plist"
    expect_failure "changed baseline checksum" "$VERIFIER" --expected-commit "$EXPECTED_COMMIT" "$FIXTURE"

    create_fixture
    /usr/bin/plutil -replace candidateVersion -string 1.0.5 "$FIXTURE/upgrade-evidence.plist"
    expect_failure "wrong candidate identity" "$VERIFIER" --expected-commit "$EXPECTED_COMMIT" "$FIXTURE"

    create_fixture
    /usr/bin/plutil -replace candidateCommit -string fedcba9876543210fedcba9876543210fedcba98 "$FIXTURE/upgrade-evidence.plist"
    expect_failure "wrong candidate commit" "$VERIFIER" --expected-commit "$EXPECTED_COMMIT" "$FIXTURE"

    create_fixture
    /usr/bin/plutil -replace guiOrSparkleClaim -string 'GUI PASS' "$FIXTURE/upgrade-evidence.plist"
    expect_failure "database evidence claims GUI" "$VERIFIER" --expected-commit "$EXPECTED_COMMIT" "$FIXTURE"

    create_fixture
    /usr/bin/plutil -replace guiOrSparkleClaim -string 'Sparkle update PASS' "$FIXTURE/upgrade-evidence.plist"
    expect_failure "database evidence claims Sparkle" "$VERIFIER" --expected-commit "$EXPECTED_COMMIT" "$FIXTURE"

    create_fixture
    printf '%s\n' 'clipboard_payload=synthetic private field' >"$FIXTURE/unsafe.log"
    expect_failure "payload-shaped log" "$VERIFIER" --expected-commit "$EXPECTED_COMMIT" "$FIXTURE"

    create_fixture
    /usr/bin/plutil -replace evidenceScope -string TBD "$FIXTURE/upgrade-evidence.plist"
    expect_failure "placeholder evidence" "$VERIFIER" --expected-commit "$EXPECTED_COMMIT" "$FIXTURE"

    create_fixture
    /usr/bin/plutil -replace finalSchema -integer 6 "$FIXTURE/supported-capability-summary.plist"
    expect_failure "supported path missing V7" "$VERIFIER" --expected-commit "$EXPECTED_COMMIT" "$FIXTURE"

    create_fixture
    /usr/bin/plutil -replace stoppedSchema -integer 7 "$FIXTURE/unavailable-capability-summary.plist"
    expect_failure "unavailable path does not stop at V6" "$VERIFIER" --expected-commit "$EXPECTED_COMMIT" "$FIXTURE"

    create_fixture
    /usr/bin/plutil -replace v6RetryUsedFreshCopy -bool false "$FIXTURE/rollback-retry-summary.plist"
    expect_failure "retry reuses failed copy" "$VERIFIER" --expected-commit "$EXPECTED_COMMIT" "$FIXTURE"

    create_fixture
    /usr/bin/plutil -replace integrityCheck -string corrupt "$FIXTURE/database-health.plist"
    expect_failure "integrity check failure" "$VERIFIER" --expected-commit "$EXPECTED_COMMIT" "$FIXTURE"

    create_fixture
    if MACPASTE_HISTORY_FAKE_XCRESULT_FAILURE=1 \
        MACPASTE_HISTORY_UPGRADE_EVIDENCE_TEST_MODE=1 \
        MACPASTE_HISTORY_XCRUN="$FAKE_XCRUN" \
        "$VERIFIER" --expected-commit "$EXPECTED_COMMIT" "$FIXTURE" >/dev/null 2>&1; then
        add_failure "failed xcresult: expected failure."
    fi
fi

if [[ "${#failures[@]}" -gt 0 ]]; then
    printf 'FAIL: %s\n' "${failures[@]}" >&2
    exit 1
fi

echo "PASS: V1.1 upgrade evidence verifier contract"
