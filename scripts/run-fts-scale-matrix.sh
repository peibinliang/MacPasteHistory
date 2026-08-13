#!/bin/bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SCHEME="${MACPASTE_FTS_SCHEME:-MacPasteHistory}"
DESTINATION="${MACPASTE_FTS_DESTINATION:-platform=macOS,arch=arm64}"
SAMPLES="${MACPASTE_FTS_SAMPLE_COUNT:-20}"
IFS=' ' read -r -a TIERS <<< "${MACPASTE_FTS_TIERS:-10k 50k 100k}"

cleanup() {
    launchctl unsetenv MACPASTE_FTS_SCALE_TIER >/dev/null 2>&1 || true
    launchctl unsetenv MACPASTE_FTS_SAMPLE_COUNT >/dev/null 2>&1 || true
}

trap cleanup EXIT INT TERM

cd "$ROOT_DIR"

for tier in "${TIERS[@]}"; do
    launchctl setenv MACPASTE_FTS_SCALE_TIER "$tier"
    launchctl setenv MACPASTE_FTS_SAMPLE_COUNT "$SAMPLES"
    DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}" \
    xcodebuild \
        -project MacPasteHistory.xcodeproj \
        -scheme "$SCHEME" \
        -configuration Release \
        -destination "$DESTINATION" \
        -only-testing:MacPasteHistoryTests/FTSScaleFixtureTests \
        -only-testing:MacPasteHistoryTests/FTSScalePerformanceTests \
        ENABLE_TESTABILITY=YES \
        test
    launchctl unsetenv MACPASTE_FTS_SCALE_TIER
    launchctl unsetenv MACPASTE_FTS_SAMPLE_COUNT
done
