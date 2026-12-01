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
    cp "$REPO_ROOT/docs/appcast.xml" "$FIXTURE/docs/appcast.xml"
    mkdir -p "$FIXTURE/scripts/fixtures"
    cp "$REPO_ROOT/scripts/fixtures/release-readiness-openspec-fenced-tasks.md" \
        "$FIXTURE/scripts/fixtures/release-readiness-openspec-fenced-tasks.md"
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

append_current_guide_archive() {
    local fixture="$1"
    perl -0pi -e 's/(### 1\.5 生成并验证 Sparkle 正式更新产物)/$1\n\n```bash\n# stale current release archive example\nMacPasteHistory-1.0.5-7.zip\n```/' \
        "$fixture/docs/release/RELEASE_PREP_GUIDE.md"
}

append_current_qa_build_target() {
    local fixture="$1"
    perl -0pi -e 's/(\| Version \/ build \| `1\.1\.0 \(9\)` \|)/$1\n| Prior current target | `1.0.5 (7)` |/' \
        "$fixture/docs/release/manual-qa-record.md"
}

append_stale_verifier_constant() {
    local fixture="$1"
    printf '\nEXPECTED_VERSION="1.0.5"\n' >> "$fixture/scripts/verify-sparkle-configuration.sh"
}

append_stale_scoped_workflow_wording() {
    local fixture="$1"
    local wording="$2"
    perl -0pi -e "s%(\\| Quit and relaunch \\|[^\\n]*\\| ⬜ Not run \\|[^\\n]*?)( \\|\\n)%\\\$1 It is retained as scoped evidence above because $wording.\\\$2%" \
        "$fixture/docs/release/manual-qa-record.md"
}

append_long_stale_scoped_workflow_section() {
    local fixture="$1"
    append_stale_scoped_workflow_wording "$fixture" "no V1.1 version/build assigned"
    perl -0pi -e '
        my $padding = ("| Pipeline regression padding | Still in Release App Workflow |\n" x 200000);
        s/\n## Common App Copy Matrix/\n$padding\n## Common App Copy Matrix/;
    ' "$fixture/docs/release/manual-qa-record.md"
}

copy_fixture
expect_success "current V1.1 target" "$FIXTURE/scripts/verify-v1-1-release-targets.sh"
replace_current_bundle_version "$FIXTURE" 1.0.5 7
expect_failure "stale current bundle target" "$FIXTURE/scripts/verify-v1-1-release-targets.sh"
replace_current_bundle_version "$FIXTURE" 1.1.0 8
expect_failure "stale build 8 bundle target" "$FIXTURE/scripts/verify-v1-1-release-targets.sh"
restore_fixture
append_historical_release_note "$FIXTURE" 'V1.0.5 (7)'
expect_success "historical release note is allowed" "$FIXTURE/scripts/verify-v1-1-release-targets.sh"
printf '\n<!-- historical V1.0.5 (7) appcast evidence -->\n' >> "$FIXTURE/docs/appcast.xml"
printf '\nHistorical fixture target: MacPasteHistory-1.0.5-7.zip\n' \
    >> "$FIXTURE/scripts/fixtures/release-readiness-openspec-fenced-tasks.md"
expect_success "historical fixtures and appcast are allowed" "$FIXTURE/scripts/verify-v1-1-release-targets.sh"
restore_fixture
append_current_guide_archive "$FIXTURE"
expect_failure "stale current guide archive is rejected" "$FIXTURE/scripts/verify-v1-1-release-targets.sh"
restore_fixture
append_current_qa_build_target "$FIXTURE"
expect_failure "stale current QA build target is rejected" "$FIXTURE/scripts/verify-v1-1-release-targets.sh"
restore_fixture
append_stale_verifier_constant "$FIXTURE"
expect_failure "stale current verifier constant is rejected" "$FIXTURE/scripts/verify-v1-1-release-targets.sh"
restore_fixture
stale_workflow_variants=(
    "no V1.1 release version/build has been assigned"
    "no V1.1 release version/build assigned"
    "no V1.1 version/build assigned"
    "No   V1.1   release   version/build   has been   assigned"
    "NO V1.1 VERSION/BUILD HAS BEEN ASSIGNED"
)
for stale_workflow_variant in "${stale_workflow_variants[@]}"; do
    restore_fixture
    append_stale_scoped_workflow_wording "$FIXTURE" "$stale_workflow_variant"
    expect_failure \
        "stale scoped workflow wording is rejected: $stale_workflow_variant" \
        "$FIXTURE/scripts/verify-v1-1-release-targets.sh"
done
restore_fixture
append_long_stale_scoped_workflow_section "$FIXTURE"
expect_failure \
    "long stale scoped workflow wording is rejected without a pipeline false pass" \
    "$FIXTURE/scripts/verify-v1-1-release-targets.sh"

echo "Status: PASS"
