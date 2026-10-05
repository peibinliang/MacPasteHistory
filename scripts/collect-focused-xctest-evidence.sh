#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
if [[ "${1:-}" != "--evidence-dir" || $# -ne 2 ]]; then
    echo 'Usage: collect-focused-xctest-evidence.sh --evidence-dir /absolute/new/directory' >&2
    exit 2
fi
OUTPUT_DIR="$2"
[[ "$OUTPUT_DIR" = /* && ! -e "$OUTPUT_DIR" && ! -L "$OUTPUT_DIR" ]] || {
    echo 'Focused evidence output must be a new absolute path.' >&2
    exit 2
}
OUTPUT_PARENT="$(dirname "$OUTPUT_DIR")"
[[ -d "$OUTPUT_PARENT" && ! -L "$OUTPUT_PARENT" ]] || {
    echo 'Focused evidence output parent must be a physical directory.' >&2
    exit 2
}
OUTPUT_PARENT="$(cd "$OUTPUT_PARENT" && pwd -P)"
OUTPUT_DIR="$OUTPUT_PARENT/$(basename "$OUTPUT_DIR")"
case "$OUTPUT_PARENT/" in
    "$REPO_ROOT/"|"$REPO_ROOT/"*)
        echo 'Focused evidence output must stay outside the source repository.' >&2
        exit 2
        ;;
esac

[[ -z "$(git -C "$REPO_ROOT" status --porcelain --untracked-files=all)" ]] || {
    echo 'Focused XCTest evidence requires a clean checkout.' >&2
    exit 2
}
CANDIDATE_COMMIT="$(git -C "$REPO_ROOT" rev-parse HEAD)"
RUN_ID="$(/usr/bin/uuidgen)"
DEVELOPER_PATH="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
mkdir "$OUTPUT_DIR"
COLLECTOR_START_SHA256="$(/usr/bin/python3 "$REPO_ROOT/scripts/focused-xctest-evidence.py" start \
    "$OUTPUT_DIR" "$CANDIDATE_COMMIT:$RUN_ID")"

cleanup_environment() {
    launchctl unsetenv MACPASTE_FULL_XCTEST_CANDIDATE_COMMIT >/dev/null 2>&1 || true
    launchctl unsetenv MACPASTE_FULL_XCTEST_EVIDENCE_RUN_ID >/dev/null 2>&1 || true
    launchctl unsetenv MACPASTE_FULL_XCTEST_COLLECTOR_START_SHA256 >/dev/null 2>&1 || true
}
trap cleanup_environment EXIT INT TERM

launchctl setenv MACPASTE_FULL_XCTEST_CANDIDATE_COMMIT "$CANDIDATE_COMMIT"
launchctl setenv MACPASTE_FULL_XCTEST_EVIDENCE_RUN_ID "$RUN_ID"
launchctl setenv MACPASTE_FULL_XCTEST_COLLECTOR_START_SHA256 "$COLLECTOR_START_SHA256"

build_arguments=(
    -project MacPasteHistory.xcodeproj
    -scheme MacPasteHistory
    -destination platform=macOS,arch=arm64
    -derivedDataPath "$OUTPUT_DIR/DerivedData"
    -resultBundlePath "$OUTPUT_DIR/focused-suite.xcresult"
    "MACPASTE_EVIDENCE_SOURCE_COMMIT=$CANDIDATE_COMMIT"
    "MACPASTE_EVIDENCE_RUN_ID=$RUN_ID"
    "MACPASTE_EVIDENCE_COLLECTOR_START_SHA256=$COLLECTOR_START_SHA256"
)
SELECTOR_COUNT=0
while IFS= read -r selector; do
    build_arguments+=("-only-testing:$selector")
    SELECTOR_COUNT=$((SELECTOR_COUNT + 1))
done < <(/usr/bin/python3 "$REPO_ROOT/scripts/focused-xctest-evidence.py" selectors)
[[ "$SELECTOR_COUNT" -gt 0 ]] || {
    echo 'Focused XCTest cohort is empty.' >&2
    exit 1
}
build_arguments+=(test)
{
    printf 'DEVELOPER_DIR=%q xcodebuild' "$DEVELOPER_PATH"
    printf ' %q' "${build_arguments[@]}"
    printf '\n'
} > "$OUTPUT_DIR/command.txt"
/usr/bin/python3 "$REPO_ROOT/scripts/focused-xctest-evidence.py" validate-command \
    "$OUTPUT_DIR/command.txt" "$CANDIDATE_COMMIT:$RUN_ID"

cd "$REPO_ROOT"
DEVELOPER_DIR="$DEVELOPER_PATH" xcodebuild "${build_arguments[@]}" \
    2>&1 | tee "$OUTPUT_DIR/focused-suite.log"

[[ "$(git -C "$REPO_ROOT" rev-parse HEAD)" == "$CANDIDATE_COMMIT" \
    && -z "$(git -C "$REPO_ROOT" status --porcelain --untracked-files=all)" ]] || {
    echo 'Candidate source changed during focused XCTest collection.' >&2
    exit 1
}
/usr/bin/python3 "$REPO_ROOT/scripts/focused-xctest-evidence.py" produce \
    "$OUTPUT_DIR" "$CANDIDATE_COMMIT:$RUN_ID"
/usr/bin/python3 "$REPO_ROOT/scripts/focused-xctest-evidence.py" verify \
    "$OUTPUT_DIR/focused-xctest-evidence.json" "$CANDIDATE_COMMIT"
echo "PASS: retained focused XCTest evidence at $OUTPUT_DIR/focused-xctest-evidence.json"
