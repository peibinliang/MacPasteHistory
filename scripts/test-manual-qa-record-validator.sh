#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VALIDATOR="$REPO_ROOT/scripts/validate-manual-qa-record.sh"
TEMPLATE="$REPO_ROOT/docs/release/manual-qa-record.md"
TEST_ROOT="$(mktemp -d /private/tmp/macpastehistory-manual-qa-validator.XXXXXX)"

case "$TEST_ROOT" in
    /private/tmp/macpastehistory-manual-qa-validator.*) ;;
    *)
        echo "Unsafe temporary test directory: $TEST_ROOT"
        exit 1
        ;;
esac

trap 'rm -rf "$TEST_ROOT"' EXIT

failures=()

add_failure() {
    failures+=("$1")
}

run_validator() {
    local record_path="$1"
    local output_path="$2"

    if "$VALIDATOR" --allow-adhoc "$record_path" >"$output_path" 2>&1; then
        add_failure "Expected the unfilled QA template to remain incomplete."
    fi
}

baseline_record="$TEST_ROOT/baseline.md"
missing_privacy_record="$TEST_ROOT/missing-privacy-row.md"
baseline_output="$TEST_ROOT/baseline.out"
missing_privacy_output="$TEST_ROOT/missing-privacy-row.out"

cp "$TEMPLATE" "$baseline_record"
grep -vF '| Application Rules privacy gate |' "$TEMPLATE" >"$missing_privacy_record"

run_validator "$baseline_record" "$baseline_output"
run_validator "$missing_privacy_record" "$missing_privacy_output"

for required in \
    'V1.1 Application Rules|Fresh install default Record' \
    'V1.1 Tags And Smart Collections|Tag entry points' \
    'V1.1 FTS5 Search V2|Old-record indexed recall' \
    'Release App Workflow|Pinned Slots empty state' \
    'V1.0.5 → V1.1.0 Upgrade Evidence|V1.0.5 baseline captured'; do
    section="${required%%|*}"
    row="${required#*|}"
    fixture="$TEST_ROOT/missing-${row// /-}.md"
    output="$fixture.out"
    grep -vF "| $row |" "$TEMPLATE" >"$fixture"
    run_validator "$fixture" "$output"
    grep -Fq "Missing required $section row: $row" "$output" \
        || add_failure "validator did not reject missing V1.1 row: $section / $row"
done

if grep -Fq 'Missing required Privacy And Safety Checks row: Blocked app' "$baseline_output"; then
    add_failure "Current V1.1 Application Rules privacy row was rejected in favor of the legacy Blocked app row."
fi

if grep -Fq 'Missing required Privacy And Safety Checks row: Application Rules privacy gate' "$baseline_output"; then
    add_failure "Current V1.1 Application Rules privacy row was not recognized."
fi

if ! grep -Fq 'Missing required Privacy And Safety Checks row: Application Rules privacy gate' "$missing_privacy_output"; then
    add_failure "Validator did not reject a record missing the Application Rules privacy gate row."
fi

echo "# Manual QA Record Validator Self-Test"
echo
echo "| Field | Value |"
echo "|---|---|"
echo "| Privacy row positive cases | \`1\` |"
echo "| Privacy row negative cases | \`1\` |"
echo "| Failures | \`${#failures[@]}\` |"
echo

if [[ "${#failures[@]}" -eq 0 ]]; then
    echo "Status: PASS"
    exit 0
fi

echo "Status: FAIL"
echo
echo "## Failures"
echo
for failure in "${failures[@]}"; do
    echo "- $failure"
done

exit 1
