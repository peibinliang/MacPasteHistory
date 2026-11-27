#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INFO_PLIST="$REPO_ROOT/MacPasteHistory/Resources/Info.plist"
RELEASE_GUIDE="$REPO_ROOT/docs/release/RELEASE_PREP_GUIDE.md"
MANUAL_QA_RECORD="$REPO_ROOT/docs/release/manual-qa-record.md"
RELEASE_NOTES="$REPO_ROOT/docs/release/V1.1-release-notes.md"
VERSION_VERIFIER="$REPO_ROOT/scripts/verify-release-version-build.sh"
SPARKLE_VERIFIER="$REPO_ROOT/scripts/verify-sparkle-configuration.sh"

EXPECTED_VERSION="1.1.0"
EXPECTED_BUILD="9"
EXPECTED_VERSION_BUILD="$EXPECTED_VERSION ($EXPECTED_BUILD)"
EXPECTED_ARCHIVE="MacPasteHistory-$EXPECTED_VERSION-$EXPECTED_BUILD.zip"
EXPECTED_UPGRADE_HEADING="## V1.0.5 → V1.1.0 Upgrade Evidence"

violations=()

add_violation() {
    violations+=("$1")
}

require_literal() {
    local file="$1"
    local literal="$2"
    local label="$3"

    if ! grep -Fq -- "$literal" "$file"; then
        add_violation "$label"
    fi
}

forbid_literal() {
    local file="$1"
    local literal="$2"
    local label="$3"

    if grep -Fq -- "$literal" "$file"; then
        add_violation "$label"
    fi
}

forbid_literal_in_section() {
    local file="$1"
    local start_heading="$2"
    local end_heading="$3"
    local literal="$4"
    local label="$5"

    if awk -v start_heading="$start_heading" -v end_heading="$end_heading" -v literal="$literal" '
        index($0, start_heading) == 1 { in_section = 1; next }
        in_section && end_heading != "" && index($0, end_heading) == 1 { exit }
        in_section && index($0, literal) { found = 1; exit }
        END { exit(found ? 0 : 1) }
    ' "$file"; then
        add_violation "$label"
    fi
}

forbid_regex_in_section() {
    local file="$1"
    local start_heading="$2"
    local end_heading="$3"
    local pattern="$4"
    local label="$5"

    if awk -v start_heading="$start_heading" -v end_heading="$end_heading" -v pattern="$pattern" '
        index($0, start_heading) == 1 { in_section = 1; next }
        in_section && end_heading != "" && index($0, end_heading) == 1 { exit }
        in_section && tolower($0) ~ pattern { found = 1; exit }
        END { exit(found ? 0 : 1) }
    ' "$file"; then
        add_violation "$label"
    fi
}

plist_value() {
    local key="$1"
    /usr/libexec/PlistBuddy -c "Print :$key" "$INFO_PLIST" 2>/dev/null || true
}

if [[ "$(plist_value CFBundleShortVersionString)" != "$EXPECTED_VERSION" ]]; then
    add_violation "Info.plist does not use V1.1 CFBundleShortVersionString."
fi

if [[ "$(plist_value CFBundleVersion)" != "$EXPECTED_BUILD" ]]; then
    add_violation "Info.plist does not use V1.1 CFBundleVersion."
fi

require_literal "$VERSION_VERIFIER" "EXPECTED_VERSION=\"$EXPECTED_VERSION\"" \
    "Version verifier has a stale version constant."
require_literal "$VERSION_VERIFIER" "EXPECTED_BUILD=\"$EXPECTED_BUILD\"" \
    "Version verifier has a stale build constant."
require_literal "$SPARKLE_VERIFIER" "EXPECTED_VERSION=\"$EXPECTED_VERSION\"" \
    "Sparkle verifier has a stale version constant."
require_literal "$SPARKLE_VERIFIER" "EXPECTED_BUILD=\"$EXPECTED_BUILD\"" \
    "Sparkle verifier has a stale build constant."
require_literal "$SPARKLE_VERIFIER" "V1.1 version and build" \
    "Sparkle verifier has a stale current-target output label."
forbid_literal "$VERSION_VERIFIER" 'EXPECTED_VERSION="1.0.5"' \
    "Version verifier retains a stale V1.0.5 version constant."
forbid_literal "$VERSION_VERIFIER" 'EXPECTED_BUILD="7"' \
    "Version verifier retains a stale V1.0.5 build constant."
forbid_literal "$VERSION_VERIFIER" 'EXPECTED_BUILD="8"' \
    "Version verifier retains a stale build 8 constant."
forbid_literal "$SPARKLE_VERIFIER" 'EXPECTED_VERSION="1.0.5"' \
    "Sparkle verifier retains a stale V1.0.5 version constant."
forbid_literal "$SPARKLE_VERIFIER" 'EXPECTED_BUILD="7"' \
    "Sparkle verifier retains a stale V1.0.5 build constant."
forbid_literal "$SPARKLE_VERIFIER" 'EXPECTED_BUILD="8"' \
    "Sparkle verifier retains a stale build 8 constant."
forbid_literal "$SPARKLE_VERIFIER" "V1.0.5 version and build" \
    "Sparkle verifier retains a stale current-target output label."

require_literal "$RELEASE_GUIDE" "> **版本**: v$EXPECTED_VERSION |" \
    "Release guide header does not name V1.1."
require_literal "$RELEASE_GUIDE" "CFBundleShortVersionString\`: \`$EXPECTED_VERSION\`" \
    "Release guide does not document the V1.1 short version."
require_literal "$RELEASE_GUIDE" "CFBundleVersion\`: \`$EXPECTED_BUILD\`" \
    "Release guide does not document the V1.1 build."
require_literal "$RELEASE_GUIDE" "MacPasteHistory-$EXPECTED_VERSION-$EXPECTED_BUILD.zip" \
    "Release guide does not name the V1.1 archive."
require_literal "$RELEASE_GUIDE" "$EXPECTED_UPGRADE_HEADING" \
    "Release guide does not name the V1.0.5-to-V1.1.0 upgrade evidence."
forbid_literal_in_section "$RELEASE_GUIDE" "### 1.5 " "## 阶段 2" \
    "MacPasteHistory-1.0.5-7.zip" \
    "Release guide current packaging commands retain a stale V1.0.5 archive."
forbid_literal_in_section "$RELEASE_GUIDE" "## 阶段 5" "" \
    "MacPasteHistory-1.0.5-7.zip" \
    "Release guide current readiness command retains a stale V1.0.5 archive."

require_literal "$MANUAL_QA_RECORD" "| Version / build | \`$EXPECTED_VERSION_BUILD\` |" \
    "Manual QA Build Under Test does not name V1.1."
require_literal "$MANUAL_QA_RECORD" "$EXPECTED_ARCHIVE" \
    "Manual QA current archive example is stale."
require_literal "$MANUAL_QA_RECORD" "$EXPECTED_UPGRADE_HEADING" \
    "Manual QA upgrade heading is stale."
forbid_literal_in_section "$MANUAL_QA_RECORD" "## Build Under Test" "## Environment Coverage" \
    "1.0.5 (7)" \
    "Manual QA Build Under Test retains a stale V1.0.5 target."
forbid_literal_in_section "$MANUAL_QA_RECORD" "## Build Under Test" "## Environment Coverage" \
    "1.1.0 (8)" \
    "Manual QA Build Under Test retains a stale 1.1.0 (8) target."
forbid_regex_in_section "$MANUAL_QA_RECORD" "## Release App Workflow" "## " \
    'no[[:space:]]+v1[.]1[[:space:]]+(release[[:space:]]+)?version[[:space:]]*/[[:space:]]*build([[:space:]]+has([[:space:]]+been)?)?[[:space:]]+assigned' \
    "Manual QA workflow retains stale unassigned-V1.1 wording."

require_literal "$RELEASE_NOTES" "V1.1 internal RC artifacts append \`-rc.<short-sha>\`" \
    "V1.1 notes do not document commit-scoped RC artifacts."
require_literal "$RELEASE_NOTES" "Final artifacts omit the RC suffix" \
    "V1.1 notes do not document final artifact names."

echo "# V1.1 Current Release Target Verification"
echo
echo "| Field | Value |"
echo "|---|---|"
echo "| Expected version / build | \`$EXPECTED_VERSION_BUILD\` |"
echo "| Expected archive | \`$EXPECTED_ARCHIVE\` |"
echo "| Expected upgrade heading | \`$EXPECTED_UPGRADE_HEADING\` |"
echo "| Violations | \`${#violations[@]}\` |"
echo

if [[ "${#violations[@]}" -eq 0 ]]; then
    echo "Status: PASS"
    exit 0
fi

echo "Status: FAIL"
echo
echo "## Violations"
echo
for violation in "${violations[@]}"; do
    echo "- $violation"
done

exit 1
