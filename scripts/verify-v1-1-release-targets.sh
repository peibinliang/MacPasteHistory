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
EXPECTED_BUILD="8"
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

require_literal "$MANUAL_QA_RECORD" "| Version / build | \`$EXPECTED_VERSION_BUILD\` |" \
    "Manual QA Build Under Test does not name V1.1."
require_literal "$MANUAL_QA_RECORD" "$EXPECTED_ARCHIVE" \
    "Manual QA current archive example is stale."
require_literal "$MANUAL_QA_RECORD" "$EXPECTED_UPGRADE_HEADING" \
    "Manual QA upgrade heading is stale."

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
