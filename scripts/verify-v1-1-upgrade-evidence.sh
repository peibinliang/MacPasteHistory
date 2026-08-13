#!/usr/bin/env bash
set -euo pipefail

EXPECTED_VERSION="1.1.0"
EXPECTED_BUILD="8"
EXPECTED_SOURCE_VERSION="1.0.5"
EXPECTED_SOURCE_BUILD="7"
EXPECTED_SOURCE_TAG="v1.0.5"
EXPECTED_SOURCE_COMMIT="6675a9b5d345d8c119de03099f318784383ea4b0"
XCRUN="${MACPASTE_HISTORY_XCRUN:-/usr/bin/xcrun}"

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

metadata="$evidence_dir/upgrade-evidence.plist"
baseline_file="$evidence_dir/baseline.sha256"
supported="$evidence_dir/supported-capability-summary.plist"
unavailable="$evidence_dir/unavailable-capability-summary.plist"
health="$evidence_dir/database-health.plist"
rollback="$evidence_dir/rollback-retry-summary.plist"

for required in "$metadata" "$baseline_file" "$supported" "$unavailable" "$health" "$rollback"; do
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
    "$evidence_dir" --exclude='*.xcresult' >/dev/null 2>&1; then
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
    && "$baseline_before" == "$baseline_recorded" ]] || {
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
summary="$($XCRUN xcresulttool get test-results summary --path "$xcresult")" || {
    echo "Unable to read focused upgrade xcresult." >&2
    exit 1
}
failed_tests="$(/usr/bin/plutil -extract failedTests raw -o - -- - <<<"$summary" 2>/dev/null || true)"
skipped_tests="$(/usr/bin/plutil -extract skippedTests raw -o - -- - <<<"$summary" 2>/dev/null || true)"
test_count="$(/usr/bin/plutil -extract totalTestCount raw -o - -- - <<<"$summary" 2>/dev/null || true)"
[[ "$failed_tests" == "0" && "$skipped_tests" == "0" && "$test_count" =~ ^[1-9][0-9]*$ ]] || {
    echo "Focused upgrade xcresult is failed, skipped, empty, or malformed." >&2
    exit 1
}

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

echo "PASS: V1.0.5 (7) to V1.1.0 (8) database/settings/credential upgrade evidence"
echo "Scope: database migration, preferences, and local credential presence only; GUI and Sparkle are not claimed"
