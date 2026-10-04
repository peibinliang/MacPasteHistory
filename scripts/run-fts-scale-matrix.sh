#!/bin/bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SCHEME="${MACPASTE_FTS_SCHEME:-MacPasteHistory}"
DESTINATION="${MACPASTE_FTS_DESTINATION:-platform=macOS,arch=arm64}"
SAMPLES="${MACPASTE_FTS_SAMPLE_COUNT:-20}"
TIER_INPUT="${MACPASTE_FTS_TIERS:-10k 50k 100k}"
case "$TIER_INPUT" in
    '10k 50k 100k'|'10k,50k,100k') TIERS=(10k 50k 100k) ;;
    *) echo 'Release scale tiers must be exactly 10k, 50k, and 100k in order.' >&2; exit 2 ;;
esac
[[ "$SAMPLES" == 20 ]] || {
    echo 'Release scale evidence requires exactly 20 samples per tier.' >&2
    exit 2
}

if [[ "${1:-}" == '--check-release-inputs' && $# -eq 1 ]]; then
    echo '10k 50k 100k'
    exit 0
fi
[[ "${1:-}" == '--evidence-dir' && $# -eq 2 ]] || {
    echo 'Usage: scripts/run-fts-scale-matrix.sh --evidence-dir /absolute/new/output-directory' >&2
    exit 2
}
OUTPUT_DIR="$2"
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
OUTPUT_BASENAME="$(basename "$OUTPUT_DIR")"
[[ "$OUTPUT_BASENAME" != . && "$OUTPUT_BASENAME" != .. ]] || exit 2
OUTPUT_DIR="$OUTPUT_PARENT/$OUTPUT_BASENAME"
case "$OUTPUT_PARENT/" in
    "$ROOT_DIR/"|"$ROOT_DIR/"*) echo 'Evidence output must stay outside the source repository.' >&2; exit 2 ;;
esac
[[ -z "$(git -C "$ROOT_DIR" status --porcelain)" ]] || {
    echo 'Scale evidence requires a clean source commit.' >&2
    exit 2
}
CANDIDATE_COMMIT="$(git -C "$ROOT_DIR" rev-parse HEAD)"
FIXTURE_SHA256="$(/usr/bin/shasum -a 256 "$ROOT_DIR/MacPasteHistoryTests/TestSupport/FTSScaleFixture.swift" | awk '{print $1}')"
RUN_ID="$(/usr/bin/uuidgen)"
STAGE="$(mktemp -d "$OUTPUT_PARENT/.macpastehistory-fts-scale.XXXXXX")"
STAGE_ID="$(/usr/bin/stat -f '%d:%i' "$STAGE")"
STAGE_OWNED=1

cleanup() {
    launchctl unsetenv MACPASTE_FTS_SCALE_TIER >/dev/null 2>&1 || true
    launchctl unsetenv MACPASTE_FTS_SAMPLE_COUNT >/dev/null 2>&1 || true
    launchctl unsetenv MACPASTE_FTS_CANDIDATE_COMMIT >/dev/null 2>&1 || true
    launchctl unsetenv MACPASTE_FTS_EVIDENCE_RUN_ID >/dev/null 2>&1 || true
    launchctl unsetenv MACPASTE_FTS_FIXTURE_SOURCE_SHA256 >/dev/null 2>&1 || true
    if [[ "$STAGE_OWNED" -eq 1 && -d "$STAGE" && ! -L "$STAGE" \
        && "$(/usr/bin/stat -f '%d:%i' "$STAGE")" == "$STAGE_ID" ]]; then
        rm -rf "$STAGE"
    fi
}

trap cleanup EXIT INT TERM

cd "$ROOT_DIR"
launchctl setenv MACPASTE_FTS_CANDIDATE_COMMIT "$CANDIDATE_COMMIT"
launchctl setenv MACPASTE_FTS_EVIDENCE_RUN_ID "$RUN_ID"
launchctl setenv MACPASTE_FTS_FIXTURE_SOURCE_SHA256 "$FIXTURE_SHA256"

for tier in "${TIERS[@]}"; do
    launchctl setenv MACPASTE_FTS_SCALE_TIER "$tier"
    launchctl setenv MACPASTE_FTS_SAMPLE_COUNT "$SAMPLES"
    printf 'FTS scale tier %s, run %s\n' "$tier" "$RUN_ID" | tee -a "$STAGE/raw-output.log"
    DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}" \
    xcodebuild \
        -project MacPasteHistory.xcodeproj \
        -scheme "$SCHEME" \
        -configuration Release \
        -destination "$DESTINATION" \
        -resultBundlePath "$STAGE/$tier.xcresult" \
        -only-testing:MacPasteHistoryTests/FTSScaleFixtureTests \
        -only-testing:MacPasteHistoryTests/FTSScalePerformanceTests \
        ENABLE_TESTABILITY=YES \
        test 2>&1 | tee -a "$STAGE/raw-output.log"
    launchctl unsetenv MACPASTE_FTS_SCALE_TIER
    launchctl unsetenv MACPASTE_FTS_SAMPLE_COUNT
done

/usr/bin/python3 "$ROOT_DIR/scripts/fts-scale-evidence.py" produce "$STAGE" "$CANDIDATE_COMMIT" "$RUN_ID"
/usr/bin/python3 "$ROOT_DIR/scripts/fts-scale-evidence.py" verify "$STAGE/scale-evidence.json" "$CANDIDATE_COMMIT"
[[ "$(git -C "$ROOT_DIR" rev-parse HEAD)" == "$CANDIDATE_COMMIT" \
    && -z "$(git -C "$ROOT_DIR" status --porcelain)" \
    && "$(/usr/bin/shasum -a 256 "$ROOT_DIR/MacPasteHistoryTests/TestSupport/FTSScaleFixture.swift" | awk '{print $1}')" == "$FIXTURE_SHA256" ]] || {
    echo 'Candidate source changed during the scale run.' >&2
    exit 1
}
[[ ! -e "$OUTPUT_DIR" && ! -L "$OUTPUT_DIR" ]] || {
    echo 'Evidence output appeared during collection.' >&2
    exit 1
}
/usr/bin/python3 "$ROOT_DIR/scripts/rename-directory-exclusive.py" "$STAGE" "$OUTPUT_DIR"
STAGE_OWNED=0
/usr/bin/python3 "$ROOT_DIR/scripts/fts-scale-evidence.py" verify "$OUTPUT_DIR/scale-evidence.json" "$CANDIDATE_COMMIT"
echo "PASS: retained FTS scale evidence at $OUTPUT_DIR/scale-evidence.json"
