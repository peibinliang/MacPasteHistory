#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
if [[ "${1:-}" != "--evidence-dir" || ( $# -ne 2 && $# -ne 3 ) \
    || ( $# -eq 3 && "${3:-}" != "--enable-coverage" ) ]]; then
    echo 'Usage: collect-full-xctest-evidence.sh --evidence-dir /absolute/new/directory [--enable-coverage]' >&2
    exit 2
fi
OUTPUT_DIR="$2"
ENABLE_COVERAGE=0
if [[ $# -eq 3 ]]; then ENABLE_COVERAGE=1; fi
[[ "$OUTPUT_DIR" = /* && ! -e "$OUTPUT_DIR" && ! -L "$OUTPUT_DIR" ]] || {
    echo 'Evidence output must be a new absolute path.' >&2
    exit 2
}
OUTPUT_PARENT="$(dirname "$OUTPUT_DIR")"
[[ -d "$OUTPUT_PARENT" && ! -L "$OUTPUT_PARENT" ]] || {
    echo 'Evidence output parent must be a physical directory.' >&2
    exit 2
}
OUTPUT_PARENT="$(cd "$OUTPUT_PARENT" && pwd -P)"
OUTPUT_DIR="$OUTPUT_PARENT/$(basename "$OUTPUT_DIR")"
case "$OUTPUT_PARENT/" in
    "$REPO_ROOT/"|"$REPO_ROOT/"*)
        echo 'Release evidence output must stay outside the source repository.' >&2
        exit 2
        ;;
esac

[[ -z "$(git -C "$REPO_ROOT" status --porcelain)" ]] || {
    echo 'Full XCTest evidence requires a clean checkout.' >&2
    exit 2
}
CANDIDATE_COMMIT="$(git -C "$REPO_ROOT" rev-parse HEAD)"
RUN_ID="$(/usr/bin/uuidgen)"
DEVELOPER_PATH="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
mkdir "$OUTPUT_DIR"
COLLECTOR_START_SHA256="$(/usr/bin/python3 "$REPO_ROOT/scripts/full-xctest-evidence.py" start \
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
cd "$REPO_ROOT"
build_arguments=(
    -project MacPasteHistory.xcodeproj
    -scheme MacPasteHistory
    -destination platform=macOS,arch=arm64
    -derivedDataPath "$OUTPUT_DIR/DerivedData"
    -resultBundlePath "$OUTPUT_DIR/full-suite.xcresult"
    "MACPASTE_EVIDENCE_SOURCE_COMMIT=$CANDIDATE_COMMIT"
    "MACPASTE_EVIDENCE_RUN_ID=$RUN_ID"
    "MACPASTE_EVIDENCE_COLLECTOR_START_SHA256=$COLLECTOR_START_SHA256"
)
if [[ "$ENABLE_COVERAGE" -eq 1 ]]; then
    build_arguments+=(-enableCodeCoverage YES)
fi
build_arguments+=(test)
{
    printf 'DEVELOPER_DIR=%q xcodebuild' "$DEVELOPER_PATH"
    printf ' %q' "${build_arguments[@]}"
    printf '\n'
} > "$OUTPUT_DIR/command.txt"
DEVELOPER_DIR="$DEVELOPER_PATH" xcodebuild "${build_arguments[@]}" \
    2>&1 | tee "$OUTPUT_DIR/full-suite.log"

[[ "$(git -C "$REPO_ROOT" rev-parse HEAD)" == "$CANDIDATE_COMMIT" \
    && -z "$(git -C "$REPO_ROOT" status --porcelain)" ]] || {
    echo 'Candidate source changed during full XCTest collection.' >&2
    exit 1
}
/usr/bin/python3 "$REPO_ROOT/scripts/full-xctest-evidence.py" produce \
    "$OUTPUT_DIR" "$CANDIDATE_COMMIT:$RUN_ID"
/usr/bin/python3 "$REPO_ROOT/scripts/full-xctest-evidence.py" verify \
    "$OUTPUT_DIR/full-xctest-evidence.json" "$CANDIDATE_COMMIT"
echo "PASS: retained full XCTest evidence at $OUTPUT_DIR/full-xctest-evidence.json"
