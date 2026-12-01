#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORKFLOW="$REPO_ROOT/.github/workflows/v1-1-supported-macos.yml"

fail() {
    echo "FAIL: $1" >&2
    exit 1
}

require_pattern() {
    local description="$1"
    local pattern="$2"

    if ! grep -Eq "$pattern" "$WORKFLOW"; then
        fail "$description"
    fi
}

reject_pattern() {
    local description="$1"
    local pattern="$2"

    if grep -Eiq -- "$pattern" "$WORKFLOW"; then
        fail "$description"
    fi
}

[[ -f "$WORKFLOW" ]] || fail "missing workflow: .github/workflows/v1-1-supported-macos.yml"

require_pattern "workflow must declare an on block" '^on:[[:space:]]*$'
require_pattern "workflow must support workflow_dispatch" \
    '^[[:space:]]{2}workflow_dispatch:[[:space:]]*(\{\})?[[:space:]]*$'
if ! awk '
    /^on:[[:space:]]*$/ { in_on = 1; next }
    in_on && /^[^[:space:]#]/ { exit }
    in_on && /^  [[:alnum:]_-]+:/ {
        trigger = $1
        sub(/:.*/, "", trigger)
        if (trigger != "workflow_dispatch") {
            exit 1
        }
    }
' "$WORKFLOW"; then
    fail "workflow_dispatch must be the only trigger"
fi

require_pattern "matrix must contain exactly macos-14 and macos-15" \
    '^[[:space:]]+os:[[:space:]]*\[[[:space:]]*macos-14[[:space:]]*,[[:space:]]*macos-15[[:space:]]*\][[:space:]]*$'
reject_pattern "matrix must not add another macOS runner" \
    'macos-(10|11|12|13|16|[2-9][0-9])'
require_pattern "job must run on the matrix OS" 'runs-on:[[:space:]]*\$\{\{[[:space:]]*matrix\.os[[:space:]]*\}\}'

require_pattern "checkout must be pinned to actions/checkout@v4" 'uses:[[:space:]]*actions/checkout@v4([[:space:]]|$)'
if grep -E 'uses:[[:space:]]*actions/checkout@' "$WORKFLOW" \
    | grep -Ev 'uses:[[:space:]]*actions/checkout@v4([[:space:]]|$)' >/dev/null
then
    fail "every checkout step must be pinned to actions/checkout@v4"
fi
require_pattern "environment summary must record sw_vers" '(^|[[:space:]/])sw_vers([[:space:]>]|$)'
require_pattern "workflow must retain raw sw_vers output" \
    'sw_vers[[:space:]]*>[[:space:]]*build/supported-macos-evidence/sw-vers\.txt'
require_pattern "workflow must retain raw sw_vers SHA-256" \
    'shasum[[:space:]]+-a[[:space:]]+256[[:space:]]+build/supported-macos-evidence/sw-vers\.txt'
require_pattern "workflow must bind candidate commit inside XCTest" \
    'launchctl[[:space:]]+setenv[[:space:]]+MACPASTE_SUPPORTED_MACOS_CANDIDATE_COMMIT'
require_pattern "workflow must bind the checked-out source to the test-host binary" \
    'MACPASTE_EVIDENCE_SOURCE_COMMIT=\$GITHUB_SHA'
require_pattern "workflow must bind the run ID to every built product" \
    'MACPASTE_EVIDENCE_RUN_ID=\$\{GITHUB_RUN_ID\}-\$\{GITHUB_RUN_ATTEMPT\}-'
grep -Fq 'test "$(git rev-parse HEAD)" = "$GITHUB_SHA"' "$WORKFLOW" \
    || fail "workflow must compare checked-out HEAD with the candidate commit"
grep -Fq 'MPCandidateSourceCommit' "$REPO_ROOT/MacPasteHistory/Resources/Info.plist" \
    || fail "test host Info.plist must embed the measured source commit"
grep -Fq 'MPEvidenceRunID' "$REPO_ROOT/MacPasteHistory/Resources/Info.plist" \
    || fail "test host Info.plist must embed the evidence run ID"
grep -Fq 'sourceCommit, candidateCommit' "$REPO_ROOT/MacPasteHistoryTests/SupportedMacOSEvidenceTests.swift" \
    || fail "XCTest attachment must check the embedded source commit"
require_pattern "workflow must bind unique run ID inside XCTest" \
    'launchctl[[:space:]]+setenv[[:space:]]+MACPASTE_SUPPORTED_MACOS_EVIDENCE_RUN_ID'
require_pattern "workflow must bind raw host output inside XCTest" \
    'launchctl[[:space:]]+setenv[[:space:]]+MACPASTE_SUPPORTED_MACOS_SW_VERS_OUTPUT'
require_pattern "environment summary must record xcodebuild version" 'xcodebuild[[:space:]]+(-version|--version)'
require_pattern "file-reference validation must avoid regeneration" \
    'scripts/validate-xcode-file-references\.sh[[:space:]]+--skip-generate'

require_pattern "workflow must execute its retained XCTest command" \
    'bash[[:space:]]+build/supported-macos-evidence/command\.txt'
require_pattern "retained command must run the complete XCTest suite" \
    'xcodebuild[^#]*-scheme MacPasteHistory[^#]* test"'
require_pattern "XCTest must target the readiness arm64 destination" \
    "xcodebuild[^#]*-destination 'platform=macOS,arch=arm64'[^#]* test\""
reject_pattern "XCTest must not use the readiness-incompatible generic destination" \
    "-destination 'platform=macOS'[^#]* test"
reject_pattern "workflow must not narrow the XCTest suite" '-only-testing:|-skip-testing:'
require_pattern "workflow must perform a Debug build" \
    'xcodebuild([^#]*[[:space:]])-configuration[[:space:]]+Debug([^#]*[[:space:]])build"'
require_pattern "workflow must perform a Release build" \
    'xcodebuild([^#]*[[:space:]])-configuration[[:space:]]+Release([^#]*[[:space:]])build"'
require_pattern "workflow must execute its retained Debug build command" \
    'bash[[:space:]]+build/supported-macos-evidence/debug-command\.txt'
require_pattern "workflow must execute its retained Release build command" \
    'bash[[:space:]]+build/supported-macos-evidence/release-command\.txt'
require_pattern "workflow must retain a Debug app ZIP" \
    'ditto[[:space:]]+-c[[:space:]]+-k[[:space:]]+--sequesterRsrc[[:space:]]+--keepParent'
require_pattern "workflow must retain a Release app ZIP" \
    'supported-macos-evidence/release-app\.zip'

for change in \
    add-v1-1-pinned-slots \
    add-v1-1-tags-and-smart-collections \
    add-v1-1-application-rules \
    add-v1-1-fts5-search-v2
do
    require_pattern "workflow must strictly validate $change" \
        "openspec[[:space:]]+validate[[:space:]]+$change[[:space:]]+--strict"
done

openspec_step_count="$(awk '
    /^[[:space:]]+- name: Validate .* OpenSpec$/ { count += 1 }
    END { print count + 0 }
' "$WORKFLOW")"
[[ "$openspec_step_count" -eq 4 ]] \
    || fail "each V1.1 OpenSpec change must run in its own step"

openspec_always_count="$(awk '
    /^[[:space:]]+- name: Validate .* OpenSpec$/ { in_step = 1; next }
    in_step && /^[[:space:]]+- name:/ { in_step = 0 }
    in_step && /if:[[:space:]]*\$\{\{[[:space:]]*always\(\)[[:space:]]*\}\}/ { count += 1 }
    END { print count + 0 }
' "$WORKFLOW")"
[[ "$openspec_always_count" -eq 4 ]] \
    || fail "every V1.1 OpenSpec step must continue independently after another failure"

require_pattern "workflow must upload evidence with upload-artifact@v4" \
    'uses:[[:space:]]*actions/upload-artifact@v4([[:space:]]|$)'
if ! awk '
    /^[[:space:]]+- name: Upload verification evidence$/ { in_step = 1; next }
    in_step && /^[[:space:]]+- name:/ { exit 1 }
    in_step && /if:[[:space:]]*\$\{\{[[:space:]]*always\(\)[[:space:]]*\}\}/ { found = 1 }
    END { exit(found ? 0 : 1) }
' "$WORKFLOW"; then
    fail "evidence upload step must run even after a failure"
fi
require_pattern "uploaded evidence must include xcresult bundles" '\.xcresult'
require_pattern "uploaded evidence must include logs" '\.log'
require_pattern "uploaded evidence must include an environment summary" \
    '(environment|environment-summary|environment_summary|environment\.txt)'
require_pattern "uploaded evidence must include raw sw_vers output" \
    'build/supported-macos-evidence/sw-vers\.txt'
require_pattern "uploaded evidence must include raw sw_vers digest" \
    'build/supported-macos-evidence/sw-vers\.sha256'
require_pattern "workflow must produce per-run evidence from XCTest" \
    'supported-macos-evidence\.py[[:space:]]+produce-run'
require_pattern "uploaded evidence must include producer record" \
    'build/supported-macos-evidence/run-evidence\.json'
require_pattern "uploaded evidence must include Debug command" \
    'build/supported-macos-evidence/debug-command\.txt'
require_pattern "uploaded evidence must include Release command" \
    'build/supported-macos-evidence/release-command\.txt'
require_pattern "uploaded evidence must include Debug app ZIP" \
    'build/supported-macos-evidence/debug-app\.zip'
require_pattern "uploaded evidence must include Release app ZIP" \
    'build/supported-macos-evidence/release-app\.zip'

reject_pattern "workflow must not access repository secrets" '\$\{\{[[:space:]]*secrets\.'
reject_pattern "workflow must not sign or notarize artifacts" \
    '(^|[^[:alnum:]_])(codesign|notarytool|altool)([^[:alnum:]_]|$)|DEVELOPMENT_TEAM|CODE_SIGN_IDENTITY'
reject_pattern "workflow must not publish a release" \
    'gh[[:space:]]+(release|api[^#]*/releases)|actions/create-release|upload-release-asset|softprops/action-gh-release|ncipollo/release-action|create-pull-request|git[[:space:]]+tag'
reject_pattern "workflow must not push repository changes" \
    'git[[:space:]]+push|ad-m/github-push-action|stefanzweifel/git-auto-commit-action'

echo "PASS: V1.1 supported-macOS workflow contract is satisfied."
