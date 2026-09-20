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
invalid_enum_record="$TEST_ROOT/invalid-result-enum.md"
invalid_enum_output="$TEST_ROOT/invalid-result-enum.out"
invalid_candidate_record="$TEST_ROOT/invalid-candidate-reference.md"
invalid_candidate_output="$TEST_ROOT/invalid-candidate-reference.out"

cp "$TEMPLATE" "$baseline_record"
grep -vF '| Application Rules privacy gate |' "$TEMPLATE" >"$missing_privacy_record"

run_validator "$baseline_record" "$baseline_output"
run_validator "$missing_privacy_record" "$missing_privacy_output"

/usr/bin/python3 - "$TEMPLATE" "$invalid_enum_record" <<'PY'
import sys
source, target = sys.argv[1:]
text = open(source, encoding="utf-8").read()
text = text.replace("⬜ Not run", "not run", 1)
open(target, "w", encoding="utf-8").write(text)
PY
run_validator "$invalid_enum_record" "$invalid_enum_output"
grep -Fq "invalid result enum" "$invalid_enum_output" \
    || add_failure "validator accepted a result enum case variant"

/usr/bin/python3 - "$TEMPLATE" "$invalid_candidate_record" <<'PY'
import sys
source, target = sys.argv[1:]
text = open(source, encoding="utf-8").read()
for field in ("Candidate DMG", "Candidate ZIP", "Isolated candidate appcast"):
    text = text.replace(f"| {field} | TBD |", f"| {field} | /private/tmp/does-not-exist-{field.replace(' ', '-')} |", 1)
open(target, "w", encoding="utf-8").write(text)
PY
run_validator "$invalid_candidate_record" "$invalid_candidate_output"
grep -Fq "Candidate DMG does not reference a physical file" "$invalid_candidate_output" \
    || add_failure "validator did not bind Candidate DMG to a physical file"
grep -Fq "Candidate ZIP does not reference a physical file" "$invalid_candidate_output" \
    || add_failure "validator did not bind Candidate ZIP to a physical file"
grep -Fq "Isolated candidate appcast does not reference a physical file" "$invalid_candidate_output" \
    || add_failure "validator did not bind isolated candidate appcast to a physical file"

required_v11_rows=(
    'Release App Workflow|Pinned Slots empty state'
    'Release App Workflow|Pin History text/image'
    'Release App Workflow|Custom Pinned text'
    'Release App Workflow|Occupied replacement'
    'Release App Workflow|Pinned copy'
    'Release App Workflow|Pinned Automatic Paste'
    'Release App Workflow|Pinned local number keys'
    'Release App Workflow|Pinned global shortcuts'
    'Release App Workflow|Pinned cleanup isolation'
    'Release App Workflow|Clear one Pinned Slot'
    'V1.1 Application Rules|Fresh install default Record'
    "V1.1 Application Rules|Enabled Don't Record"
    'V1.1 Application Rules|Enabled Record'
    'V1.1 Application Rules|Malformed new rules fail safe'
    'V1.1 Application Rules|Three localized Privacy interfaces'
    'V1.1 Tags And Smart Collections|Tag entry points'
    'V1.1 Tags And Smart Collections|Tag validation and limit'
    'V1.1 Tags And Smart Collections|Collection validation and failure'
    'V1.1 Tags And Smart Collections|Organization localization and accessibility'
    'V1.1 FTS5 Search V2|Old-record indexed recall'
    'V1.1 FTS5 Search V2|Rapid query replacement'
    'V1.1 FTS5 Search V2|Successful rebuild'
    'V1.1 FTS5 Search V2|Unsupported FTS capability'
    'V1.1 FTS5 Search V2|Common-result memory and scrolling'
    'V1.0.5 → V1.1.0 Upgrade Evidence|V1.0.5 baseline captured'
    'V1.0.5 → V1.1.0 Upgrade Evidence|Download, install, and restart'
    'V1.0.5 → V1.1.0 Upgrade Evidence|Invalid EdDSA signature'
    'V1.0.5 → V1.1.0 Upgrade Evidence|User cancellation'
)

fixture_index=0
for required in "${required_v11_rows[@]}"; do
    section="${required%%|*}"
    row="${required#*|}"
    fixture_index=$((fixture_index + 1))
    fixture="$TEST_ROOT/missing-v11-row-$fixture_index.md"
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
