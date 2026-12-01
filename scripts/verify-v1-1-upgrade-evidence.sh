#!/usr/bin/env bash
set -euo pipefail

EXPECTED_VERSION="1.1.0"
EXPECTED_BUILD="9"
EXPECTED_SOURCE_VERSION="1.0.5"
EXPECTED_SOURCE_BUILD="7"
EXPECTED_SOURCE_TAG="v1.0.5"
EXPECTED_SOURCE_COMMIT="6675a9b5d345d8c119de03099f318784383ea4b0"
EXPECTED_BASELINE_SHA="4b431d63cc6bd6282c00f715a692858977e314944f72379d275db366387fa5cc"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
XCRUN=/usr/bin/xcrun

usage() {
    echo "Usage: $0 --expected-commit COMMIT /absolute/path/to/upgrade-evidence" >&2
    exit 64
}

expected_commit=""
evidence_dir=""
while [[ "$#" -gt 0 ]]; do
    case "$1" in
        --expected-commit)
            [[ "$#" -ge 2 ]] || usage
            expected_commit="$2"
            shift 2
            ;;
        --*)
            usage
            ;;
        *)
            [[ -z "$evidence_dir" ]] || usage
            evidence_dir="$1"
            shift
            ;;
    esac
done

[[ "$expected_commit" =~ ^[0-9a-f]{40}$ ]] || usage
[[ "$evidence_dir" == /* && -d "$evidence_dir" && ! -L "$evidence_dir" ]] || usage

test_mode="${MACPASTE_HISTORY_UPGRADE_EVIDENCE_TEST_MODE:-0}"
if [[ "$test_mode" == "1" ]]; then
    [[ -f "$evidence_dir/.upgrade-evidence-test-fixture" ]] || {
        echo "Test mode requires an explicitly marked fixture directory." >&2; exit 1;
    }
    [[ "${MACPASTE_HISTORY_XCRUN:-}" == /* && -x "${MACPASTE_HISTORY_XCRUN}" ]] || usage
    XCRUN="$MACPASTE_HISTORY_XCRUN"
elif [[ -n "${MACPASTE_HISTORY_XCRUN:-}" || -e "$evidence_dir/.upgrade-evidence-test-fixture" ]]; then
    echo "Production verification rejects tool overrides and test-mode artifacts." >&2
    exit 1
fi

metadata="$evidence_dir/upgrade-evidence.plist"
baseline_file="$evidence_dir/baseline.sha256"
supported="$evidence_dir/supported-capability-summary.plist"
unavailable="$evidence_dir/unavailable-capability-summary.plist"
health="$evidence_dir/database-health.plist"
rollback="$evidence_dir/rollback-retry-summary.plist"
reopen="$evidence_dir/reopen-summary.plist"
producer_marker="$evidence_dir/.upgrade-evidence-produced"
cleanup_attestation="$evidence_dir/cleanup-ownership-attestation.json"

for required in "$metadata" "$baseline_file" "$supported" "$unavailable" "$health" "$rollback" "$reopen" "$producer_marker" "$cleanup_attestation"; do
    [[ -f "$required" && ! -L "$required" ]] || {
        echo "Missing physical upgrade evidence file: $required" >&2
        exit 1
    }
done

plist_raw() {
    local file="$1"
    local key="$2"
    /usr/bin/plutil -extract "$key" raw -o - -- "$file" 2>/dev/null
}

require_value() {
    local file="$1"
    local key="$2"
    local expected="$3"
    local label="$4"
    local actual=""
    actual="$(plist_raw "$file" "$key" || true)"
    [[ "$actual" == "$expected" ]] || {
        echo "$label: expected '$expected', found '$actual'." >&2
        exit 1
    }
}

require_bool_true() {
    require_value "$1" "$2" "true" "$3"
}

if /usr/bin/grep -REin \
    'TBD|TODO|PLACEHOLDER|clipboard[_ -]?payload|clipboard[_ -]?content|api[_ -]?key|credential[_ -]?value|private[_ -]?history' \
    "$evidence_dir" --exclude='*.xcresult' --exclude-dir='*.xcresult' >/dev/null 2>&1; then
    echo "Upgrade evidence contains a placeholder or payload-shaped log field." >&2
    exit 1
fi

require_value "$metadata" sourceVersion "$EXPECTED_SOURCE_VERSION" "Source version mismatch"
require_value "$metadata" sourceBuild "$EXPECTED_SOURCE_BUILD" "Source build mismatch"
require_value "$metadata" sourceTag "$EXPECTED_SOURCE_TAG" "Source tag mismatch"
require_value "$metadata" sourceCommit "$EXPECTED_SOURCE_COMMIT" "Source commit mismatch"
require_value "$metadata" candidateVersion "$EXPECTED_VERSION" "Candidate version mismatch"
require_value "$metadata" candidateBuild "$EXPECTED_BUILD" "Candidate build mismatch"
require_value "$metadata" candidateCommit "$expected_commit" "Candidate commit mismatch"
require_value "$metadata" guiOrSparkleClaim "Not claimed by database tests" \
    "Database evidence must not claim GUI or Sparkle behavior"
require_value "$metadata" evidenceScope \
    "Database migration, preferences, and local credential presence only" \
    "Evidence scope mismatch"

baseline_before="$(plist_raw "$metadata" baselineSHA256Before || true)"
baseline_after="$(plist_raw "$metadata" baselineSHA256After || true)"
baseline_recorded="$(awk 'NF {print $1; exit}' "$baseline_file")"
[[ "$baseline_before" =~ ^[0-9a-f]{64}$ \
    && "$baseline_before" == "$baseline_after" \
    && "$baseline_before" == "$baseline_recorded" \
    && "$baseline_before" == "$EXPECTED_BASELINE_SHA" ]] || {
    echo "Immutable V1.0.5 baseline checksum is missing or changed." >&2
    exit 1
}

xcresult_relative="$(plist_raw "$metadata" focusedXCResult || true)"
[[ "$xcresult_relative" == "focused-upgrade-tests.xcresult" ]] || {
    echo "Focused xcresult must use the expected evidence-relative name." >&2
    exit 1
}
xcresult="$evidence_dir/$xcresult_relative"
[[ -d "$xcresult" && ! -L "$xcresult" ]] || {
    echo "Focused upgrade xcresult is missing." >&2
    exit 1
}
work="$(mktemp -d /private/tmp/macpastehistory-v11-verifier.XXXXXX)"
cleanup() { rm -rf "$work"; }
trap cleanup EXIT
"$XCRUN" xcresulttool get test-results summary --path "$xcresult" >"$work/summary.json" || exit 1
"$XCRUN" xcresulttool get test-results tests --path "$xcresult" >"$work/tests.json" || exit 1
/usr/bin/python3 "$REPO_ROOT/scripts/verify-v1-1-upgrade-xcresult.py" "$work/summary.json" "$work/tests.json"

if [[ "$test_mode" != "1" ]]; then
    "$XCRUN" xcresulttool export attachments --path "$xcresult" --output-path "$work/exported"
    /usr/bin/python3 "$REPO_ROOT/scripts/extract-v1-1-upgrade-attachments.py" "$work/exported" "$work/machine"
    extracted=(supported unavailable rollback reopen)
    produced=(supported-capability-summary unavailable-capability-summary rollback-retry-summary reopen-summary)
    for index in 0 1 2 3; do
        /usr/bin/python3 "$REPO_ROOT/scripts/verify-v1-1-upgrade-summary.py" \
            "${extracted[$index]}" "$work/machine/${extracted[$index]}.plist" \
            "$evidence_dir/${produced[$index]}.plist"
    done
fi

run_id="$(plist_raw "$supported" evidenceRunID || true)"
[[ -n "$run_id" ]] || { echo "Evidence run ID is missing." >&2; exit 1; }
if [[ "$test_mode" == "1" ]]; then
    cleanup_attachment="$xcresult/cleanup-race.plist"
else
    cleanup_attachment="$work/machine/cleanup-race.plist"
fi
/usr/bin/python3 "$REPO_ROOT/scripts/v1-1-cleanup-attestation.py" verify \
    "$cleanup_attachment" "$xcresult" "$cleanup_attestation" "$expected_commit" "$run_id"
for summary in "$supported" "$unavailable" "$rollback" "$reopen"; do
    require_value "$summary" candidateCommit "$expected_commit" "Attachment candidate commit mismatch"
    require_value "$summary" evidenceRunID "$run_id" "Attachment run ID mismatch"
    require_value "$summary" sourceTag "$EXPECTED_SOURCE_TAG" "Attachment source tag mismatch"
    require_value "$summary" sourceCommit "$EXPECTED_SOURCE_COMMIT" "Attachment source commit mismatch"
    require_value "$summary" sourceContractSHA256 "$EXPECTED_BASELINE_SHA" "Attachment source contract mismatch"
    require_value "$summary" baselineSHA256Before "$EXPECTED_BASELINE_SHA" "Attachment declared baseline mismatch"
    require_value "$summary" baselineSHA256After "$EXPECTED_BASELINE_SHA" "Attachment declared baseline mismatch"
    require_value "$summary" actualBaselineSHA256Before "$EXPECTED_BASELINE_SHA" "Attachment actual baseline mismatch"
    require_value "$summary" actualBaselineSHA256After "$EXPECTED_BASELINE_SHA" "Attachment actual baseline mismatch"
done
source_tree="$(/usr/bin/python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["sourceTree"])' "$producer_marker" 2>/dev/null || true)"
require_value "$metadata" evidenceRunID "$run_id" "Metadata run ID mismatch"
require_value "$metadata" sourceTree "$source_tree" "Metadata source tree mismatch"
if [[ "$test_mode" == "1" ]]; then
    [[ "$source_tree" == test-fixture ]] || { echo "Test fixture source tree mismatch." >&2; exit 1; }
else
    expected_tree="$(/usr/bin/git -C "$REPO_ROOT" rev-parse "$expected_commit^{tree}" 2>/dev/null || true)"
    [[ "$expected_tree" =~ ^[0-9a-f]{40}$ && "$source_tree" == "$expected_tree" ]] || {
        echo "Candidate commit object or exact source tree is missing/mismatched." >&2; exit 1;
    }
fi
/usr/bin/python3 "$REPO_ROOT/scripts/v1-1-upgrade-manifest.py" --verify \
    "$evidence_dir" "$expected_commit" "$run_id" "$source_tree" "$producer_marker"

require_value "$supported" capability supported "Supported capability summary mismatch"
require_value "$supported" sourceSchema 4 "Supported source schema mismatch"
require_value "$supported" finalSchema 7 "Supported final schema mismatch"
require_bool_true "$supported" historyPreserved "Supported path did not preserve History"
require_bool_true "$supported" settingsPreserved "Supported path did not preserve settings"
require_bool_true "$supported" credentialPresencePreserved \
    "Supported path did not preserve local credential presence"

require_value "$unavailable" capability unavailable "Unavailable capability summary mismatch"
require_value "$unavailable" stoppedSchema 6 "Unavailable capability did not stop at V6"
require_bool_true "$unavailable" relationalFallbackUsable "Relational fallback was not usable"
require_bool_true "$unavailable" retryUsedFreshCopy "Unavailable retry did not use a fresh copy"
require_value "$unavailable" retryFinalSchema 7 "Unavailable retry did not converge on V7"

require_value "$health" integrityCheck ok "SQLite integrity_check failed"
require_value "$health" foreignKeyViolationCount 0 "SQLite foreign_key_check failed"

for version in 5 6 7; do
    require_bool_true "$rollback" "v${version}Rollback" "V${version} rollback was not proven"
    require_bool_true "$rollback" "v${version}RetryUsedFreshCopy" \
        "V${version} retry did not use a fresh copy"
    require_value "$rollback" "v${version}RetryFinalSchema" 7 \
        "V${version} retry did not converge on V7"
done

require_bool_true "$reopen" slotsPreserved "Reopen did not preserve slots"
require_bool_true "$reopen" tagsPreserved "Reopen did not preserve tags"
require_bool_true "$reopen" collectionsPreserved "Reopen did not preserve collections"
require_bool_true "$reopen" rulesPreservedAfterReopen "Reopen did not preserve rules"
require_bool_true "$reopen" searchPreserved "Reopen did not preserve search"

echo "PASS: V1.0.5 (7) to V1.1.0 (9) database/settings/credential upgrade evidence"
echo "Scope: database migration, preferences, and local credential presence only; GUI and Sparkle are not claimed"
