#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_ROOT="$(mktemp -d /private/tmp/macpastehistory-v1-1-rc-packaging.XXXXXX)"
TEST_REPO="$TEST_ROOT/repository"
PACKAGER="$TEST_REPO/scripts/package-v1-1-release-candidate.sh"
PACKAGE_VERIFIER="$TEST_REPO/scripts/verify-release-qa-package.sh"
MANIFEST_VERIFIER="$TEST_REPO/scripts/verify-release-qa-manifest.sh"
SOURCE_APP="$TEST_ROOT/fixtures/粘易.app"
RELEASE_NOTES="$TEST_ROOT/fixtures/V1.1-release-notes.md"
EXPECTED_VERSION="1.1.0"
EXPECTED_BUILD="9"
EXPECTED_BUNDLE_ID="com.peibin.MacPasteHistory"

case "$TEST_ROOT" in
    /private/tmp/macpastehistory-v1-1-rc-packaging.*) ;;
    *)
        echo "Unsafe temporary test directory: $TEST_ROOT" >&2
        exit 1
        ;;
esac

cleanup() {
    rm -rf "$TEST_ROOT"
}
trap cleanup EXIT

failures=()

add_failure() {
    failures+=("$1")
}

expect_success() {
    local label="$1"
    shift
    local output=""

    if ! output="$("$@" 2>&1)"; then
        add_failure "$label: command failed with '$output'."
    fi
}

expect_failure() {
    local label="$1"
    shift
    local output=""

    if output="$("$@" 2>&1)"; then
        add_failure "$label: command unexpectedly passed with '$output'."
    fi
}

table_value() {
    local manifest_path="$1"
    local field_name="$2"

    awk -F'|' -v field="$field_name" '
        function trim(value) {
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", value)
            gsub(/^`|`$/, "", value)
            return value
        }
        $2 && trim($2) == field { print trim($3); exit }
    ' "$manifest_path"
}

create_fixture_app() {
    local app_path="$1"
    local version="${2:-$EXPECTED_VERSION}"
    local build_number="${3:-$EXPECTED_BUILD}"
    local entitlements_path="$TEST_ROOT/fixture-entitlements.plist"

    mkdir -p "$app_path/Contents/MacOS"
    /usr/bin/plutil -create xml1 "$app_path/Contents/Info.plist"
    /usr/bin/plutil -insert CFBundleExecutable -string 粘易 "$app_path/Contents/Info.plist"
    /usr/bin/plutil -insert CFBundleIdentifier -string "$EXPECTED_BUNDLE_ID" "$app_path/Contents/Info.plist"
    /usr/bin/plutil -insert CFBundleShortVersionString -string "$version" "$app_path/Contents/Info.plist"
    /usr/bin/plutil -insert CFBundleVersion -string "$build_number" "$app_path/Contents/Info.plist"
    cp /usr/bin/true "$app_path/Contents/MacOS/粘易"
    chmod +x "$app_path/Contents/MacOS/粘易"

    /usr/bin/plutil -create xml1 "$entitlements_path"
    /usr/libexec/PlistBuddy -c 'Add :com.apple.security.app-sandbox bool true' "$entitlements_path"
    /usr/bin/codesign --force --deep --sign - --entitlements "$entitlements_path" "$app_path" >/dev/null
}

run_packager() {
    local app_path="$1"
    local output_dir="$2"

    (
        cd "$TEST_REPO"
        "$PACKAGER" \
            --app "$app_path" \
            --output-dir "$output_dir" \
            --release-notes "$RELEASE_NOTES"
    )
}

run_packager_with_test_hook() {
    local hook_name="$1"
    local app_path="$2"
    local output_dir="$3"

    (
        cd "$TEST_REPO"
        MACPASTE_HISTORY_RC_TEST_MODE=1 \
            MACPASTE_HISTORY_RC_TEST_HOOK="$hook_name" \
            "$PACKAGER" \
                --app "$app_path" \
                --output-dir "$output_dir" \
                --release-notes "$RELEASE_NOTES"
    )
}

create_candidate_archive() {
    local app_path="$1"
    local archive_path="$2"
    local archive_parent

    archive_parent="$(dirname "$archive_path")"
    mkdir -p "$archive_parent"
    /usr/bin/ditto -c -k --sequesterRsrc --keepParent "$app_path" "$archive_path"
    (
        cd "$archive_parent"
        /usr/bin/shasum -a 256 "$(basename "$archive_path")" >"$(basename "$archive_path").sha256"
    )
}

create_fixture_app_without_sandbox() {
    local app_path="$1"

    mkdir -p "$app_path/Contents/MacOS"
    /usr/bin/plutil -create xml1 "$app_path/Contents/Info.plist"
    /usr/bin/plutil -insert CFBundleExecutable -string 粘易 "$app_path/Contents/Info.plist"
    /usr/bin/plutil -insert CFBundleIdentifier -string "$EXPECTED_BUNDLE_ID" "$app_path/Contents/Info.plist"
    /usr/bin/plutil -insert CFBundleShortVersionString -string "$EXPECTED_VERSION" "$app_path/Contents/Info.plist"
    /usr/bin/plutil -insert CFBundleVersion -string "$EXPECTED_BUILD" "$app_path/Contents/Info.plist"
    cp /usr/bin/true "$app_path/Contents/MacOS/粘易"
    chmod +x "$app_path/Contents/MacOS/粘易"
    /usr/bin/codesign --force --deep --sign - "$app_path" >/dev/null
}

create_fixture_app_with_disabled_sandbox() {
    local app_path="$1"
    local entitlements_path="$TEST_ROOT/disabled-sandbox-entitlements.plist"

    create_fixture_app "$app_path"
    /usr/bin/plutil -create xml1 "$entitlements_path"
    /usr/libexec/PlistBuddy -c 'Add :com.apple.security.app-sandbox bool false' "$entitlements_path"
    /usr/bin/codesign --force --deep --sign - --entitlements "$entitlements_path" "$app_path" >/dev/null
}

create_fixture_app_with_string_sandbox() {
    local app_path="$1"
    local entitlements_path="$TEST_ROOT/string-sandbox-entitlements.plist"

    create_fixture_app "$app_path"
    /usr/bin/plutil -create xml1 "$entitlements_path"
    /usr/libexec/PlistBuddy -c 'Add :com.apple.security.app-sandbox string true' "$entitlements_path"
    /usr/bin/codesign --force --deep --sign - --entitlements "$entitlements_path" "$app_path" >/dev/null
}

assert_manifest_does_not_extract_rejected_archive() {
    local manifest_path="$1"
    local candidate_name="$2"
    local expected_commit="$3"
    local sentinel_dir="$TEST_ROOT/manifest-extraction-sentinel"
    local fake_bin="$TEST_ROOT/fake-manifest-tools"
    local output=""

    mkdir "$sentinel_dir" "$fake_bin"
    cp /usr/bin/ditto "$fake_bin/ditto-real"
    cat >"$fake_bin/ditto" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ "$1" == "-x" && "$2" == "-k" ]]; then
    count=0
    [[ -f "$MACPASTE_HISTORY_MANIFEST_EXTRACTION_SENTINEL" ]] && count="$(cat "$MACPASTE_HISTORY_MANIFEST_EXTRACTION_SENTINEL")"
    printf '%s\n' "$((count + 1))" >"$MACPASTE_HISTORY_MANIFEST_EXTRACTION_SENTINEL"
fi
exec "$(dirname "$0")/ditto-real" "$@"
EOF
    chmod +x "$fake_bin/ditto"

    if output="$(PATH="$fake_bin:$PATH" \
        MACPASTE_HISTORY_MANIFEST_EXTRACTION_SENTINEL="$sentinel_dir/extracted" \
        "$MANIFEST_VERIFIER" --candidate-name "$candidate_name" --expected-commit "$expected_commit" "$manifest_path" 2>&1)"; then
        add_failure "manifest package precondition: rejected archive unexpectedly passed: $output"
    fi
    [[ "$(cat "$sentinel_dir/extracted" 2>/dev/null || printf 0)" == "1" ]] \
        || add_failure "manifest package precondition: attempted extraction after package verification failed."
}

assert_success_artifacts() {
    local output_dir="$1"
    local short_sha="$2"
    local candidate_name="rc.$short_sha"
    local archive_name="MacPasteHistory-1.1.0-9-$candidate_name.zip"
    local notes_name="MacPasteHistory-1.1.0-9-$candidate_name-release-notes.md"
    local archive_path="$output_dir/$archive_name"
    local checksum_path="$archive_path.sha256"
    local notes_path="$output_dir/$notes_name"
    local manifest_path="$output_dir/release-candidate-manifest.md"
    local extracted_root="$TEST_ROOT/success-extracted"

    for required_path in "$archive_path" "$checksum_path" "$notes_path" "$manifest_path"; do
        [[ -e "$required_path" ]] || add_failure "clean explicit candidate: missing $required_path."
    done

    if [[ -f "$checksum_path" ]]; then
        checksum_lines="$(awk 'NF {count += 1} END {print count + 0}' "$checksum_path")"
        checksum_name="$(awk 'NF {$1=""; sub(/^[ *]+/, ""); print; exit}' "$checksum_path")"
        [[ "$checksum_lines" == "1" && "$checksum_name" == "$archive_name" ]] \
            || add_failure "clean explicit candidate: checksum is not adjacent and exact."
        expect_success \
            "clean explicit candidate checksum" \
            /bin/sh -c "cd \"$output_dir\" && /usr/bin/shasum -a 256 -c \"$(basename "$checksum_path")\""
    fi

    if [[ -f "$archive_path" ]]; then
        mkdir -p "$extracted_root"
        /usr/bin/ditto -x -k "$archive_path" "$extracted_root"
        archived_apps=()
        while IFS= read -r -d '' archived_app; do
            archived_apps+=("$archived_app")
        done < <(/usr/bin/find "$extracted_root" -mindepth 1 -maxdepth 1 -type d -name '*.app' -print0)
        [[ "${#archived_apps[@]}" -eq 1 && "$(basename "${archived_apps[0]:-missing}")" == "粘易.app" ]] \
            || add_failure "clean explicit candidate: archive does not contain exactly one physical 粘易.app."

        if [[ "${#archived_apps[@]}" -eq 1 ]]; then
            archived_info="${archived_apps[0]}/Contents/Info.plist"
            [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$archived_info")" == "$EXPECTED_BUNDLE_ID" ]] \
                || add_failure "clean explicit candidate: bundle identifier mismatch."
            [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$archived_info")" == "$EXPECTED_VERSION" ]] \
                || add_failure "clean explicit candidate: version mismatch."
            [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$archived_info")" == "$EXPECTED_BUILD" ]] \
                || add_failure "clean explicit candidate: build mismatch."
        fi
    fi

    if [[ -f "$manifest_path" ]]; then
        [[ "$(table_value "$manifest_path" "Git commit")" == "$(git -C "$TEST_REPO" rev-parse HEAD)" ]] \
            || add_failure "clean explicit candidate: manifest Git commit mismatch."
        [[ "$(table_value "$manifest_path" "App SHA-256")" =~ ^[0-9a-f]{64}$ ]] \
            || add_failure "clean explicit candidate: manifest app checksum missing."
        [[ "$(table_value "$manifest_path" "Archive SHA-256")" =~ ^[0-9a-f]{64}$ ]] \
            || add_failure "clean explicit candidate: manifest archive checksum missing."
        [[ "$(table_value "$manifest_path" "Architectures")" == *x86_64* \
            && "$(table_value "$manifest_path" "Architectures")" == *arm64* ]] \
            || add_failure "clean explicit candidate: manifest does not report a universal executable."
        [[ -n "$(table_value "$manifest_path" "Signature")" ]] \
            || add_failure "clean explicit candidate: manifest signature missing."
        [[ -n "$(table_value "$manifest_path" "Team ID")" ]] \
            || add_failure "clean explicit candidate: manifest Team ID missing."
        [[ -n "$(table_value "$manifest_path" "Notarization")" ]] \
            || add_failure "clean explicit candidate: manifest notarization missing."
        expected_entitlements_digest="$(codesign -d --entitlements :- "$SOURCE_APP" 2>/dev/null | /usr/bin/shasum -a 256 | awk '{print $1}')"
        [[ "$(table_value "$manifest_path" "Entitlements SHA-256")" == "$expected_entitlements_digest" ]] \
            || add_failure "clean explicit candidate: manifest entitlements digest is missing or not bound to source app."
        [[ "$(table_value "$manifest_path" "Distribution status")" == "Internal RC only" ]] \
            || add_failure "clean explicit candidate: distribution boundary is not Internal RC only."

        expect_success \
            "clean explicit candidate manifest verification" \
            "$MANIFEST_VERIFIER" \
            --candidate-name "$candidate_name" \
            --expected-commit "$(git -C "$TEST_REPO" rev-parse HEAD)" \
            "$manifest_path"
    fi

    if [[ -f "$archive_path" ]]; then
        expect_success \
            "clean explicit candidate archive verification" \
            "$PACKAGE_VERIFIER" \
            --candidate-name "$candidate_name" \
            "$archive_path"
    fi
}

mkdir -p "$TEST_REPO/scripts" "$TEST_REPO/docs" "$TEST_ROOT/fixtures"
cp "$REPO_ROOT/scripts/verify-release-qa-package.sh" "$PACKAGE_VERIFIER"
cp "$REPO_ROOT/scripts/verify-release-qa-manifest.sh" "$MANIFEST_VERIFIER"
cp "$REPO_ROOT/scripts/release-candidate-app-tree-digest.py" "$TEST_REPO/scripts/release-candidate-app-tree-digest.py"
cp "$REPO_ROOT/scripts/build-release-dmg.sh" "$TEST_REPO/scripts/build-release-dmg.sh"
cp "$REPO_ROOT/scripts/verify-release-dmg.sh" "$TEST_REPO/scripts/verify-release-dmg.sh"
cp "$REPO_ROOT/scripts/verify-exact-sha256-file.py" "$TEST_REPO/scripts/verify-exact-sha256-file.py"
if [[ -f "$REPO_ROOT/scripts/package-v1-1-release-candidate.sh" ]]; then
    cp "$REPO_ROOT/scripts/package-v1-1-release-candidate.sh" "$PACKAGER"
fi

create_fixture_app "$SOURCE_APP"
printf '%s\n' '# V1.1 fixture release notes' >"$RELEASE_NOTES"
printf '%s\n' '<rss><channel><title>published baseline</title></channel></rss>' >"$TEST_REPO/docs/appcast.xml"

git -C "$TEST_REPO" init -q -b release/v1.1
git -C "$TEST_REPO" add scripts docs/appcast.xml
git -C "$TEST_REPO" \
    -c user.name='MacPasteHistory Fixture' \
    -c user.email='fixture@example.invalid' \
    commit -q -m 'fixture: initialize release candidate repository'

if [[ ! -x "$PACKAGER" ]]; then
    add_failure "clean explicit candidate: package-v1-1-release-candidate.sh does not exist or is not executable."
else
    success_output="$TEST_ROOT/success-output"
    mkdir "$success_output"
    public_appcast_before="$(/usr/bin/shasum -a 256 "$TEST_REPO/docs/appcast.xml" | awk '{print $1}')"
    chmod a-w "$TEST_REPO/docs/appcast.xml" "$TEST_REPO/docs"
    expect_success "clean explicit candidate" run_packager "$SOURCE_APP" "$success_output"
    chmod u+w "$TEST_REPO/docs/appcast.xml" "$TEST_REPO/docs"
    assert_success_artifacts "$success_output" "$(git -C "$TEST_REPO" rev-parse --short=12 HEAD)"
    [[ "$(/usr/bin/shasum -a 256 "$TEST_REPO/docs/appcast.xml" | awk '{print $1}')" == "$public_appcast_before" ]] \
        || add_failure "clean explicit candidate: packaging changed the public appcast."
    [[ -z "$(git -C "$TEST_REPO" status --porcelain -- docs/appcast.xml)" ]] \
        || add_failure "clean explicit candidate: public appcast has uncommitted changes."

    expect_failure \
        "missing --app" \
        /bin/sh -c \
        "cd \"$TEST_REPO\" && \"$PACKAGER\" --output-dir \"$TEST_ROOT/missing-app-output\" --release-notes \"$RELEASE_NOTES\""

    symlink_app="$TEST_ROOT/fixtures/Symlink.app"
    ln -s "$SOURCE_APP" "$symlink_app"
    mkdir "$TEST_ROOT/symlink-output"
    expect_failure "symlink app" run_packager "$symlink_app" "$TEST_ROOT/symlink-output"

    mkdir "$SOURCE_APP/Contents/nested-output"
    expect_failure "output nested inside app" run_packager "$SOURCE_APP" "$SOURCE_APP/Contents/nested-output"
    rmdir "$SOURCE_APP/Contents/nested-output"

    existing_output="$TEST_ROOT/existing-output"
    mkdir "$existing_output"
    existing_short_sha="$(git -C "$TEST_REPO" rev-parse --short=12 HEAD)"
    existing_zip="$existing_output/MacPasteHistory-1.1.0-9-rc.$existing_short_sha.zip"
    printf '%s\n' 'immutable existing archive' >"$existing_zip"
    existing_checksum="$(/usr/bin/shasum -a 256 "$existing_zip")"
    expect_failure "pre-existing candidate zip" run_packager "$SOURCE_APP" "$existing_output"
    [[ "$(/usr/bin/shasum -a 256 "$existing_zip")" == "$existing_checksum" ]] \
        || add_failure "pre-existing candidate zip: existing archive was modified."

    printf '%s\n' 'dirty' >"$TEST_REPO/dirty-source.txt"
    mkdir "$TEST_ROOT/dirty-output"
    expect_failure "dirty source commit" run_packager "$SOURCE_APP" "$TEST_ROOT/dirty-output"
    rm "$TEST_REPO/dirty-source.txt"

    mismatched_app="$TEST_ROOT/fixtures/mismatch/粘易.app"
    create_fixture_app "$mismatched_app" 1.1.1 "$EXPECTED_BUILD"
    mkdir "$TEST_ROOT/mismatch-output"
    expect_failure "bundle version mismatch" run_packager "$mismatched_app" "$TEST_ROOT/mismatch-output"

    manifest_copy="$TEST_ROOT/manifest-commit-mismatch.md"
    cp "$success_output/release-candidate-manifest.md" "$manifest_copy"
    perl -pi -e 's/^\| Git commit \| `[^`]+` \|$/| Git commit | `0000000000000000000000000000000000000000` |/' \
        "$manifest_copy"
    expect_failure \
        "manifest commit mismatch" \
        "$MANIFEST_VERIFIER" \
        --candidate-name "rc.$existing_short_sha" \
        --expected-commit "$(git -C "$TEST_REPO" rev-parse HEAD)" \
        "$manifest_copy"

    entitlements_manifest_dir="$TEST_ROOT/entitlements-mismatch"
    mkdir "$entitlements_manifest_dir"
    cp "$success_output"/* "$entitlements_manifest_dir/"
    entitlements_manifest="$entitlements_manifest_dir/release-candidate-manifest.md"
    perl -pi -e 's/^\| Entitlements SHA-256 \| `[^`]+` \|$/| Entitlements SHA-256 | `0000000000000000000000000000000000000000000000000000000000000000` |/' \
        "$entitlements_manifest"
    expect_failure \
        "manifest rejects forged entitlements digest" \
        "$MANIFEST_VERIFIER" \
        --candidate-name "rc.$existing_short_sha" \
        --expected-commit "$(git -C "$TEST_REPO" rev-parse HEAD)" \
        "$entitlements_manifest"

    wrong_checksum_dir="$TEST_ROOT/wrong-checksum-reference"
    mkdir "$wrong_checksum_dir"
    cp "$success_output"/* "$wrong_checksum_dir/"
    cp "$wrong_checksum_dir/MacPasteHistory-1.1.0-9-rc.$existing_short_sha.zip.sha256" \
        "$wrong_checksum_dir/unrelated-valid.sha256"
    wrong_checksum_manifest="$wrong_checksum_dir/release-candidate-manifest.md"
    perl -pi -e 's/^\| SHA-256 file \| `[^`]+` \|$/| SHA-256 file | `unrelated-valid.sha256` |/' \
        "$wrong_checksum_manifest"
    expect_failure \
        "manifest rejects unrelated valid zip checksum reference" \
        "$MANIFEST_VERIFIER" \
        --candidate-name "rc.$existing_short_sha" \
        --expected-commit "$(git -C "$TEST_REPO" rev-parse HEAD)" \
        "$wrong_checksum_manifest"

    multiple_apps_root="$TEST_ROOT/multiple-apps-root"
    multiple_apps_archive="$TEST_ROOT/MacPasteHistory-1.1.0-9-rc.$existing_short_sha.zip"
    mkdir "$multiple_apps_root"
    /usr/bin/ditto "$SOURCE_APP" "$multiple_apps_root/粘易.app"
    /usr/bin/ditto "$SOURCE_APP" "$multiple_apps_root/Extra.app"
    /usr/bin/python3 - "$multiple_apps_root" "$multiple_apps_archive" <<'PY'
import os
import sys
import zipfile

root, archive_path = sys.argv[1:]
with zipfile.ZipFile(archive_path, "w", zipfile.ZIP_DEFLATED) as archive:
    for directory, _, filenames in os.walk(root):
        for filename in filenames:
            path = os.path.join(directory, filename)
            archive.write(path, os.path.relpath(path, root))
PY
    (
        cd "$(dirname "$multiple_apps_archive")"
        /usr/bin/shasum -a 256 "$(basename "$multiple_apps_archive")" \
            >"$(basename "$multiple_apps_archive").sha256"
    )
    expect_failure \
        "archive contains more than one app" \
        "$PACKAGE_VERIFIER" \
        --candidate-name "rc.$existing_short_sha" \
        "$multiple_apps_archive"

    tampered_dir="$TEST_ROOT/tampered-manifest"
    tampered_archive="$tampered_dir/MacPasteHistory-1.1.0-9-rc.$existing_short_sha.zip"
    tampered_extract="$TEST_ROOT/tampered-extract"
    mkdir "$tampered_dir" "$tampered_extract"
    /usr/bin/ditto -x -k "$success_output/MacPasteHistory-1.1.0-9-rc.$existing_short_sha.zip" "$tampered_extract"
    /usr/libexec/PlistBuddy -c 'Add :FixtureTamperMarker string changed-after-packaging' \
        "$tampered_extract/粘易.app/Contents/Info.plist"
    /usr/bin/ditto -c -k --sequesterRsrc --keepParent "$tampered_extract/粘易.app" "$tampered_archive"
    (
        cd "$tampered_dir"
        /usr/bin/shasum -a 256 "$(basename "$tampered_archive")" >"$(basename "$tampered_archive").sha256"
    )
    tampered_manifest="$tampered_dir/release-candidate-manifest.md"
    cp "$success_output/release-candidate-manifest.md" "$tampered_manifest"
    tampered_archive_digest="$(/usr/bin/shasum -a 256 "$tampered_archive" | awk '{print $1}')"
    perl -pi -e 's/^\| Archive SHA-256 \| `[^`]+` \|$/| Archive SHA-256 | `'$tampered_archive_digest'` |/' \
        "$tampered_manifest"
    expect_failure \
        "manifest rejects a non-executable archived app change" \
        "$MANIFEST_VERIFIER" \
        --candidate-name "rc.$existing_short_sha" \
        --expected-commit "$(git -C "$TEST_REPO" rev-parse HEAD)" \
        "$tampered_manifest"

    broken_signature_app="$TEST_ROOT/fixtures/broken-signature/粘易.app"
    broken_signature_archive="$TEST_ROOT/broken-signature/MacPasteHistory-1.1.0-9-rc.$existing_short_sha.zip"
    create_fixture_app "$broken_signature_app"
    /usr/libexec/PlistBuddy -c 'Add :FixtureTamperMarker string breaks-signature' \
        "$broken_signature_app/Contents/Info.plist"
    create_candidate_archive "$broken_signature_app" "$broken_signature_archive"
    expect_failure \
        "candidate verifier rejects broken signature" \
        "$PACKAGE_VERIFIER" \
        --candidate-name "rc.$existing_short_sha" \
        "$broken_signature_archive"

    missing_sandbox_app="$TEST_ROOT/fixtures/missing-sandbox/粘易.app"
    missing_sandbox_archive="$TEST_ROOT/no-sandbox/MacPasteHistory-1.1.0-9-rc.$existing_short_sha.zip"
    missing_sandbox_output="$TEST_ROOT/no-sandbox-output"
    create_fixture_app_without_sandbox "$missing_sandbox_app"
    create_candidate_archive "$missing_sandbox_app" "$missing_sandbox_archive"
    expect_failure \
        "candidate verifier rejects missing sandbox entitlement" \
        "$PACKAGE_VERIFIER" \
        --candidate-name "rc.$existing_short_sha" \
        "$missing_sandbox_archive"
    mkdir "$missing_sandbox_output"
    expect_failure \
        "packager rejects missing sandbox entitlement" \
        run_packager "$missing_sandbox_app" "$missing_sandbox_output"

    disabled_sandbox_app="$TEST_ROOT/fixtures/disabled-sandbox/粘易.app"
    disabled_sandbox_archive="$TEST_ROOT/disabled-sandbox/MacPasteHistory-1.1.0-9-rc.$existing_short_sha.zip"
    disabled_sandbox_output="$TEST_ROOT/disabled-sandbox-output"
    create_fixture_app_with_disabled_sandbox "$disabled_sandbox_app"
    create_candidate_archive "$disabled_sandbox_app" "$disabled_sandbox_archive"
    expect_failure \
        "candidate verifier rejects sandbox entitlement false" \
        "$PACKAGE_VERIFIER" \
        --candidate-name "rc.$existing_short_sha" \
        "$disabled_sandbox_archive"
    mkdir "$disabled_sandbox_output"
    expect_failure \
        "packager rejects sandbox entitlement false" \
        run_packager "$disabled_sandbox_app" "$disabled_sandbox_output"

    string_sandbox_app="$TEST_ROOT/fixtures/string-sandbox/粘易.app"
    string_sandbox_archive="$TEST_ROOT/string-sandbox/MacPasteHistory-1.1.0-9-rc.$existing_short_sha.zip"
    string_sandbox_output="$TEST_ROOT/string-sandbox-output"
    create_fixture_app_with_string_sandbox "$string_sandbox_app"
    create_candidate_archive "$string_sandbox_app" "$string_sandbox_archive"
    expect_failure \
        "candidate verifier rejects sandbox entitlement string true" \
        "$PACKAGE_VERIFIER" \
        --candidate-name "rc.$existing_short_sha" \
        "$string_sandbox_archive"
    mkdir "$string_sandbox_output"
    expect_failure \
        "packager rejects sandbox entitlement string true" \
        run_packager "$string_sandbox_app" "$string_sandbox_output"

    wrong_version_app="$TEST_ROOT/fixtures/wrong-version/粘易.app"
    wrong_version_dir="$TEST_ROOT/wrong-version"
    wrong_version_archive="$wrong_version_dir/MacPasteHistory-1.1.1-10-rc.$existing_short_sha.zip"
    create_fixture_app "$wrong_version_app" 1.1.1 10
    create_candidate_archive "$wrong_version_app" "$wrong_version_archive"
    expect_failure \
        "candidate package verifier rejects self-consistent wrong version and build" \
        "$PACKAGE_VERIFIER" \
        --candidate-name "rc.$existing_short_sha" \
        "$wrong_version_archive"
    wrong_version_manifest="$wrong_version_dir/release-candidate-manifest.md"
    cp "$success_output/release-candidate-manifest.md" "$wrong_version_manifest"
    wrong_version_archive_digest="$(/usr/bin/shasum -a 256 "$wrong_version_archive" | awk '{print $1}')"
    perl -pi -e 's/\| Version \/ build \| `1\.1\.0 \(9\)` \|/| Version \/ build | `1.1.1 (10)` |/; s/MacPasteHistory-1\.1\.0-9-/MacPasteHistory-1.1.1-10-/g; s/^\| Archive SHA-256 \| `[^`]+` \|$/| Archive SHA-256 | `'$wrong_version_archive_digest'` |/' \
        "$wrong_version_manifest"
    expect_failure \
        "candidate manifest verifier rejects self-consistent wrong version and build" \
        "$MANIFEST_VERIFIER" \
        --candidate-name "rc.$existing_short_sha" \
        --expected-commit "$(git -C "$TEST_REPO" rev-parse HEAD)" \
        "$wrong_version_manifest"

    rejected_manifest_dir="$TEST_ROOT/rejected-manifest"
    rejected_manifest="$rejected_manifest_dir/release-candidate-manifest.md"
    rejected_archive="$rejected_manifest_dir/MacPasteHistory-1.1.0-9-rc.$existing_short_sha.zip"
    mkdir "$rejected_manifest_dir"
    cp "$multiple_apps_archive" "$rejected_archive"
    cp "$multiple_apps_archive.sha256" "$rejected_archive.sha256"
    cp "$success_output/release-candidate-manifest.md" "$rejected_manifest"
    rejected_archive_digest="$(/usr/bin/shasum -a 256 "$rejected_archive" | awk '{print $1}')"
    perl -pi -e 's/^\| Zip \| `[^`]+` \|$/| Zip | `MacPasteHistory-1.1.0-9-rc.'"$existing_short_sha"'.zip` |/; s/^\| SHA-256 file \| `[^`]+` \|$/| SHA-256 file | `MacPasteHistory-1.1.0-9-rc.'"$existing_short_sha"'.zip.sha256` |/; s/^\| Archive SHA-256 \| `[^`]+` \|$/| Archive SHA-256 | `'$rejected_archive_digest'` |/' \
        "$rejected_manifest"
    assert_manifest_does_not_extract_rejected_archive \
        "$rejected_manifest" "rc.$existing_short_sha" "$(git -C "$TEST_REPO" rev-parse HEAD)"

    collision_output="$TEST_ROOT/collision-output"
    mkdir "$collision_output"
    expect_failure \
        "publish collision rolls back without overwriting" \
        run_packager_with_test_hook collision-before-publish "$SOURCE_APP" "$collision_output"
    collision_archive="$collision_output/MacPasteHistory-1.1.0-9-rc.$existing_short_sha.zip"
    [[ "$(cat "$collision_archive" 2>/dev/null || true)" == "test collision sentinel" ]] \
        || add_failure "publish collision: existing archive was not preserved."
    [[ -z "$(find "$collision_output" -mindepth 1 -maxdepth 1 ! -name "$(basename "$collision_archive")" -print -quit)" ]] \
        || add_failure "publish collision: partial candidate artifacts were published."

    rollback_output="$TEST_ROOT/rollback-output"
    mkdir "$rollback_output"
    expect_failure \
        "publish failure rolls back every final artifact" \
        run_packager_with_test_hook fail-after-first-publish "$SOURCE_APP" "$rollback_output"
    [[ -z "$(find "$rollback_output" -mindepth 1 -maxdepth 1 -print -quit)" ]] \
        || add_failure "publish failure: partial candidate artifacts remain."
fi

echo "# V1.1 Release Candidate Packaging Self-Test"
echo
echo "| Field | Value |"
echo "|---|---|"
echo "| Contract cases | \`25\` |"
echo "| Fixture bundle | \`$EXPECTED_BUNDLE_ID $EXPECTED_VERSION ($EXPECTED_BUILD)\` |"
echo "| Fixture executable | \`universal\` |"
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
