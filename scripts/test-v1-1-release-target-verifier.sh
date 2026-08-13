#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FIXTURE="$(mktemp -d /private/tmp/macpastehistory-v11-targets.XXXXXX)"

case "$FIXTURE" in
    /private/tmp/macpastehistory-v11-targets.*) ;;
    *)
        echo "Unsafe temporary test directory: $FIXTURE"
        exit 1
        ;;
esac

trap 'rm -rf "$FIXTURE"' EXIT

copy_fixture() {
    mkdir -p "$FIXTURE/scripts" "$FIXTURE/MacPasteHistory/Resources" "$FIXTURE/docs/release"
    cp "$REPO_ROOT/MacPasteHistory/Resources/Info.plist" "$FIXTURE/MacPasteHistory/Resources/Info.plist"
    cp "$REPO_ROOT/docs/release/RELEASE_PREP_GUIDE.md" "$FIXTURE/docs/release/RELEASE_PREP_GUIDE.md"
    cp "$REPO_ROOT/docs/release/manual-qa-record.md" "$FIXTURE/docs/release/manual-qa-record.md"
    cp "$REPO_ROOT/docs/release/V1.1-release-notes.md" "$FIXTURE/docs/release/V1.1-release-notes.md"
    cp "$REPO_ROOT/docs/release/V1.0.5-release-notes.md" "$FIXTURE/docs/release/V1.0.5-release-notes.md"
    cp "$REPO_ROOT/scripts/verify-release-version-build.sh" "$FIXTURE/scripts/verify-release-version-build.sh"
    cp "$REPO_ROOT/scripts/verify-sparkle-configuration.sh" "$FIXTURE/scripts/verify-sparkle-configuration.sh"
    cp "$REPO_ROOT/scripts/verify-v1-1-release-targets.sh" "$FIXTURE/scripts/verify-v1-1-release-targets.sh"
}

expect_success() {
    local label="$1"
    shift
    if ! "$@" >/dev/null 2>&1; then
        echo "$label: verifier unexpectedly failed."
        exit 1
    fi
}

expect_failure() {
    local label="$1"
    shift
    if "$@" >/dev/null 2>&1; then
        echo "$label: verifier unexpectedly passed."
        exit 1
    fi
}

replace_current_bundle_version() {
    local fixture="$1"
    local version="$2"
    local build="$3"
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $version" \
        "$fixture/MacPasteHistory/Resources/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $build" \
        "$fixture/MacPasteHistory/Resources/Info.plist"
}

restore_fixture() {
    rm -rf "$FIXTURE"
    copy_fixture
}

append_historical_release_note() {
    local fixture="$1"
    local historical_version_build="$2"
    printf '\nHistorical release: %s\n' "$historical_version_build" >> "$fixture/docs/release/V1.0.5-release-notes.md"
}

copy_fixture
expect_success "current V1.1 target" "$FIXTURE/scripts/verify-v1-1-release-targets.sh"
replace_current_bundle_version "$FIXTURE" 1.0.5 7
expect_failure "stale current bundle target" "$FIXTURE/scripts/verify-v1-1-release-targets.sh"
restore_fixture
append_historical_release_note "$FIXTURE" 'V1.0.5 (7)'
expect_success "historical release note is allowed" "$FIXTURE/scripts/verify-v1-1-release-targets.sh"

echo "Status: PASS"
