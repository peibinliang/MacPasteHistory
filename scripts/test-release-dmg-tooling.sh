#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_ROOT="$(mktemp -d /private/tmp/macpastehistory-release-dmg.XXXXXX)"
BUILDER="$REPO_ROOT/scripts/build-release-dmg.sh"
VERIFIER="$REPO_ROOT/scripts/verify-release-dmg.sh"
EXPECTED_VERSION="1.1.0"
EXPECTED_BUILD="9"
EXPECTED_BUNDLE_ID="com.peibin.MacPasteHistory"
CANDIDATE_NAME="rc.0123456789ab"
EXPECTED_COMMIT="0123456789abcdef0123456789abcdef01234567"
FAILURES=()
CREATED_DMG=""
FAULT_HDIUTIL="$TEST_ROOT/fault-hdiutil"
HDIUTIL_CALL_LOG="$TEST_ROOT/hdiutil-calls.log"

case "$TEST_ROOT" in
    /private/tmp/macpastehistory-release-dmg.*) ;;
    *) echo "Unsafe test root: $TEST_ROOT" >&2; exit 1 ;;
esac
mkdir "$TEST_ROOT/tmp"
export TMPDIR="$TEST_ROOT/tmp"

cleanup() {
    rm -rf "$TEST_ROOT"
}
trap cleanup EXIT

cat >"$FAULT_HDIUTIL" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

printf '%s\n' "$*" >>"${MACPASTE_HISTORY_HDIUTIL_CALL_LOG:-/dev/null}"

if [[ "${1:-}" == "detach" ]]; then
    case "${MACPASTE_HISTORY_DMG_DETACH_FAULT:-}" in
        fail)
            exit 1
            ;;
        *)
            exec /usr/bin/hdiutil "$@"
            ;;
    esac
fi

if [[ "${1:-}" == "info" && -n "${MACPASTE_HISTORY_DMG_AFTER_INFO_FAULT:-}" ]]; then
    info_count="$(cat "$MACPASTE_HISTORY_DMG_INFO_COUNT_FILE" 2>/dev/null || printf '0')"
    info_count="$((info_count + 1))"
    printf '%s\n' "$info_count" >"$MACPASTE_HISTORY_DMG_INFO_COUNT_FILE"
    if [[ "$info_count" -lt 3 ]]; then
        exec /usr/bin/hdiutil "$@"
    fi
    case "$MACPASTE_HISTORY_DMG_AFTER_INFO_FAULT" in
        stale)
            cat "$MACPASTE_HISTORY_DMG_CAPTURED_INFO"
            ;;
        malformed-plist)
            printf '%s\n' '<plist><dict>'
            ;;
        wrong-images-type)
            /usr/bin/python3 - <<'PY'
import plistlib
import sys
sys.stdout.buffer.write(plistlib.dumps({"images": "not-an-array"}))
PY
            ;;
        malformed-entity)
            /usr/bin/python3 - <<'PY'
import plistlib
import sys
sys.stdout.buffer.write(plistlib.dumps({
    "images": [{"image-path": "/unrelated.dmg", "system-entities": "not-an-array"}]
}))
PY
            ;;
    esac
    exit 0
fi

if [[ "${1:-}" == "info" && "${MACPASTE_HISTORY_DMG_EXISTING_FIXTURE:-}" == "1" ]]; then
    existing_info="$(mktemp "${TMPDIR:-/tmp}/macpastehistory-existing-info.XXXXXX")"
    /usr/bin/hdiutil info -plist >"$existing_info"
    /usr/bin/python3 - "$existing_info" \
        "$MACPASTE_HISTORY_DMG_EXISTING_IMAGE" \
        "$MACPASTE_HISTORY_DMG_EXISTING_MOUNT" <<'PY'
import plistlib
import sys
with open(sys.argv[1], "rb") as source:
    data = plistlib.load(source)
data.setdefault("images", []).append({
    "image-path": sys.argv[2],
    "system-entities": [{
        "dev-entry": "/dev/disk999998",
        "mount-point": sys.argv[3],
    }],
})
sys.stdout.buffer.write(plistlib.dumps(data))
PY
    rm -f "$existing_info"
    exit 0
fi

if [[ "${1:-}" != "attach" ]]; then
    exec /usr/bin/hdiutil "$@"
fi

plist_output="$(mktemp "${TMPDIR:-/tmp}/macpastehistory-fault-attach.XXXXXX")"
cleanup_fault_plist() {
    rm -f "$plist_output"
}
trap cleanup_fault_plist EXIT
/usr/bin/hdiutil "$@" >"$plist_output"
if [[ -n "${MACPASTE_HISTORY_DMG_AFTER_INFO_FAULT:-}" ]]; then
    /usr/bin/hdiutil info -plist >"$MACPASTE_HISTORY_DMG_CAPTURED_INFO"
fi

case "${MACPASTE_HISTORY_DMG_ATTACH_FAULT:-}" in
    malformed-plist)
        /usr/bin/python3 - "$plist_output" <<'PY'
import re
import sys

payload = open(sys.argv[1], "rb").read()
devices = sorted(set(re.findall(rb"/dev/disk[0-9]+(?:s[0-9]+)*", payload)))
sys.stdout.buffer.write(b"<plist><dict><key>devices</key><array>")
for device in devices:
    sys.stdout.buffer.write(b"<string>" + device + b"</string>")
PY
        ;;
    multiple-mounted-entities)
        /usr/bin/python3 - "$plist_output" <<'PY'
import plistlib
import sys

with open(sys.argv[1], "rb") as source:
    data = plistlib.load(source)
mounted = [entity for entity in data.get("system-entities", []) if entity.get("mount-point")]
if len(mounted) != 1:
    raise SystemExit(1)
data["system-entities"].append(dict(mounted[0]))
sys.stdout.buffer.write(plistlib.dumps(data))
PY
        ;;
    invalid-entity-fields)
        /usr/bin/python3 - "$plist_output" <<'PY'
import plistlib
import sys

with open(sys.argv[1], "rb") as source:
    data = plistlib.load(source)
devices = [entity.get("dev-entry") for entity in data.get("system-entities", []) if entity.get("dev-entry")]
data["system-entities"] = " ".join(devices)
sys.stdout.buffer.write(plistlib.dumps(data))
PY
        ;;
    unrelated-device-text)
        /usr/bin/python3 - "$plist_output" <<'PY'
import plistlib
import sys

with open(sys.argv[1], "rb") as source:
    data = plistlib.load(source)
data["diagnostic-note"] = "unrelated /dev/disk999999 must never be detached"
mounted = [entity for entity in data.get("system-entities", []) if entity.get("mount-point")]
if len(mounted) != 1:
    raise SystemExit(1)
data["system-entities"].append(dict(mounted[0]))
sys.stdout.buffer.write(plistlib.dumps(data))
PY
        ;;
    *)
        cat "$plist_output"
        ;;
esac
EOF
chmod +x "$FAULT_HDIUTIL"

add_failure() {
    FAILURES+=("$1")
}

expect_success() {
    local label="$1"
    shift
    local output=""
    if ! output="$("$@" 2>&1)"; then
        add_failure "$label: command failed: $output"
    fi
}

expect_failure() {
    local label="$1"
    shift
    local output=""
    if output="$("$@" 2>&1)"; then
        add_failure "$label: command unexpectedly passed: $output"
    fi
}

create_fixture_app() {
    local app_path="$1"
    local bundle_id="${2:-$EXPECTED_BUNDLE_ID}"
    local version="${3:-$EXPECTED_VERSION}"
    local build="${4:-$EXPECTED_BUILD}"
    local executable_source="${5:-/usr/bin/true}"
    local entitlements="$TEST_ROOT/entitlements-$RANDOM.plist"

    mkdir -p "$app_path/Contents/MacOS"
    /usr/bin/plutil -create xml1 "$app_path/Contents/Info.plist"
    /usr/bin/plutil -insert CFBundleExecutable -string 粘易 "$app_path/Contents/Info.plist"
    /usr/bin/plutil -insert CFBundleIdentifier -string "$bundle_id" "$app_path/Contents/Info.plist"
    /usr/bin/plutil -insert CFBundleShortVersionString -string "$version" "$app_path/Contents/Info.plist"
    /usr/bin/plutil -insert CFBundleVersion -string "$build" "$app_path/Contents/Info.plist"
    cp "$executable_source" "$app_path/Contents/MacOS/粘易"
    chmod +x "$app_path/Contents/MacOS/粘易"
    /usr/bin/plutil -create xml1 "$entitlements"
    /usr/libexec/PlistBuddy -c 'Add :com.apple.security.app-sandbox bool true' "$entitlements"
    /usr/bin/codesign --force --deep --sign - --entitlements "$entitlements" "$app_path" >/dev/null
    rm -f "$entitlements"
}

create_dmg_from_directory() {
    local source_dir="$1"
    local dmg_path="$2"
    /usr/bin/hdiutil create -quiet -fs HFS+ -format UDZO -srcfolder "$source_dir" "$dmg_path" >/dev/null
    (
        cd "$(dirname "$dmg_path")"
        /usr/bin/shasum -a 256 "$(basename "$dmg_path")" >"$(basename "$dmg_path").sha256"
    )
}

create_dmg_fixture() {
    local label="$1"
    local source_app="$2"
    local fixture_dir="$TEST_ROOT/dmg-$label"
    local layout="$fixture_dir/layout"
    local dmg="$fixture_dir/MacPasteHistory-1.1.0-9-$CANDIDATE_NAME.dmg"
    mkdir "$fixture_dir"
    mkdir "$layout"
    /usr/bin/ditto "$source_app" "$layout/粘易.app"
    ln -s /Applications "$layout/Applications"
    create_dmg_from_directory "$layout" "$dmg"
    CREATED_DMG="$dmg"
}

app_digest() {
    "$REPO_ROOT/scripts/release-candidate-app-tree-digest.py" "$1"
}

verify_candidate() {
    local dmg="$1"
    local expected_digest="$2"
    "$VERIFIER" \
        --candidate-name "$CANDIDATE_NAME" \
        --expected-commit "$EXPECTED_COMMIT" \
        --expected-app-digest "$expected_digest" \
        "$dmg"
}

verify_candidate_with_attach_fault() {
    local fault="$1"
    local dmg="$2"
    local expected_digest="$3"
    MACPASTE_HISTORY_DMG_TEST_MODE=1 \
        MACPASTE_HISTORY_HDIUTIL="$FAULT_HDIUTIL" \
        MACPASTE_HISTORY_HDIUTIL_CALL_LOG="$HDIUTIL_CALL_LOG" \
        MACPASTE_HISTORY_DMG_ATTACH_FAULT="$fault" \
        verify_candidate "$dmg" "$expected_digest"
}

verify_candidate_with_detach_failure() {
    local dmg="$1"
    local expected_digest="$2"
    MACPASTE_HISTORY_DMG_TEST_MODE=1 \
        MACPASTE_HISTORY_HDIUTIL="$FAULT_HDIUTIL" \
        MACPASTE_HISTORY_HDIUTIL_CALL_LOG="$HDIUTIL_CALL_LOG" \
        MACPASTE_HISTORY_DMG_DETACH_FAULT=fail \
        verify_candidate "$dmg" "$expected_digest"
}

verify_candidate_with_stale_info() {
    local dmg="$1"
    local expected_digest="$2"
    local captured_info="$TEST_ROOT/stale-hdiutil-info.plist"
    local info_count_file="$TEST_ROOT/stale-info-count"
    : >"$captured_info"
    printf '0\n' >"$info_count_file"
    MACPASTE_HISTORY_DMG_TEST_MODE=1 \
        MACPASTE_HISTORY_HDIUTIL="$FAULT_HDIUTIL" \
        MACPASTE_HISTORY_HDIUTIL_CALL_LOG="$HDIUTIL_CALL_LOG" \
        MACPASTE_HISTORY_DMG_AFTER_INFO_FAULT=stale \
        MACPASTE_HISTORY_DMG_CAPTURED_INFO="$captured_info" \
        MACPASTE_HISTORY_DMG_INFO_COUNT_FILE="$info_count_file" \
        verify_candidate "$dmg" "$expected_digest"
}

verify_candidate_with_after_info_fault() {
    local fault="$1"
    local dmg="$2"
    local expected_digest="$3"
    local captured_info="$TEST_ROOT/after-info-$fault.plist"
    local info_count_file="$TEST_ROOT/after-info-$fault.count"
    : >"$captured_info"
    printf '0\n' >"$info_count_file"
    MACPASTE_HISTORY_DMG_TEST_MODE=1 \
        MACPASTE_HISTORY_HDIUTIL="$FAULT_HDIUTIL" \
        MACPASTE_HISTORY_HDIUTIL_CALL_LOG="$HDIUTIL_CALL_LOG" \
        MACPASTE_HISTORY_DMG_AFTER_INFO_FAULT="$fault" \
        MACPASTE_HISTORY_DMG_CAPTURED_INFO="$captured_info" \
        MACPASTE_HISTORY_DMG_INFO_COUNT_FILE="$info_count_file" \
        verify_candidate "$dmg" "$expected_digest"
}

verify_preserving_existing_mount() {
    local dmg="$1"
    local expected_digest="$2"
    local existing_mount="$TEST_ROOT/existing-mount"
    mkdir "$existing_mount"
    : >"$HDIUTIL_CALL_LOG"
    MACPASTE_HISTORY_DMG_TEST_MODE=1 \
        MACPASTE_HISTORY_HDIUTIL="$FAULT_HDIUTIL" \
        MACPASTE_HISTORY_HDIUTIL_CALL_LOG="$HDIUTIL_CALL_LOG" \
        MACPASTE_HISTORY_DMG_EXISTING_FIXTURE=1 \
        MACPASTE_HISTORY_DMG_EXISTING_IMAGE="$dmg" \
        MACPASTE_HISTORY_DMG_EXISTING_MOUNT="$existing_mount" \
        verify_candidate "$dmg" "$expected_digest" || return 1
    [[ -d "$existing_mount" ]] || return 1
    ! rg -q '^detach /dev/disk999998([[:space:]]|$)' "$HDIUTIL_CALL_LOG"
}

detach_all_mounts_for_dmg() {
    local dmg="$1"
    local devices=()
    while IFS= read -r device; do
        [[ -n "$device" ]] && devices+=("$device")
    done < <(/usr/bin/hdiutil info -plist | /usr/bin/python3 -c '
import os
import plistlib
import sys

expected = os.path.realpath(sys.argv[1])
data = plistlib.loads(sys.stdin.buffer.read())
for image in data.get("images", []):
    if os.path.realpath(image.get("image-path", "")) != expected:
        continue
    for entity in image.get("system-entities", []):
        device = entity.get("dev-entry", "")
        if entity.get("mount-point") and device.startswith("/dev/"):
            print(device)
' "$dmg")
    local device
    for device in "${devices[@]-}"; do
        /usr/bin/hdiutil detach "$device" -force >/dev/null 2>&1 || true
    done
}

assert_strict_checksum_variants_rejected() {
    local label_prefix="$1"
    local dmg="$2"
    local expected_digest="$3"
    local verifier_kind="${4:-dmg}"
    local checksum="$dmg.sha256"
    local canonical="$TEST_ROOT/canonical-checksum-$RANDOM"
    local digest basename
    digest="$(/usr/bin/shasum -a 256 "$dmg" | awk '{print $1}')"
    basename="$(basename "$dmg")"
    cp "$checksum" "$canonical"

    local variant
    for variant in blank-line trailing-space tab-separator extra-newline; do
        case "$variant" in
            blank-line) printf '%s  %s\n\n' "$digest" "$basename" >"$checksum" ;;
            trailing-space) printf '%s  %s \n' "$digest" "$basename" >"$checksum" ;;
            tab-separator) printf '%s\t%s\n' "$digest" "$basename" >"$checksum" ;;
            extra-newline) printf '%s  %s\n\n\n' "$digest" "$basename" >"$checksum" ;;
        esac
        if [[ "$verifier_kind" == "dmg" ]]; then
            expect_failure "$label_prefix $variant" verify_candidate "$dmg" "$expected_digest"
        else
            "$verifier_kind" "$label_prefix $variant"
        fi
    done
    mv "$canonical" "$checksum"
}

attached_mount_count_for_dmg() {
    local dmg="$1"
    /usr/bin/hdiutil info -plist | /usr/bin/python3 -c '
import os
import plistlib
import sys

expected = os.path.realpath(sys.argv[1])
data = plistlib.loads(sys.stdin.buffer.read())
print(sum(
    1
    for image in data.get("images", [])
    if os.path.realpath(image.get("image-path", "")) == expected
    for entity in image.get("system-entities", [])
    if entity.get("mount-point")
))
' "$dmg"
}

assert_no_mount_for_dmg() {
    local label="$1"
    local dmg="$2"
    local count
    count="$(attached_mount_count_for_dmg "$dmg")"
    [[ "$count" == "0" ]] || add_failure "$label: $count mounted DMG device(s) remain"
}

assert_builder_output() {
    local app="$1"
    local output="$2"
    local checksum="$output.sha256"
    [[ -s "$output" ]] || add_failure "one universal app and Applications link: DMG missing"
    [[ -s "$checksum" ]] || add_failure "one universal app and Applications link: checksum missing"
    if [[ -s "$checksum" ]]; then
        local line_count checksum_name
        line_count="$(awk 'NF {count++} END {print count + 0}' "$checksum")"
        checksum_name="$(awk 'NF {$1=""; sub(/^[ *]+/, ""); print; exit}' "$checksum")"
        [[ "$line_count" == "1" && "$checksum_name" == "$(basename "$output")" ]] \
            || add_failure "one universal app and Applications link: checksum does not name the adjacent DMG exactly"
    fi
    expect_success "one universal app and Applications link verifier" verify_candidate "$output" "$(app_digest "$app")"
}

[[ -x "$BUILDER" ]] || add_failure "builder script does not exist or is not executable"
[[ -x "$VERIFIER" ]] || add_failure "verifier script does not exist or is not executable"

if [[ -x "$BUILDER" && -x "$VERIFIER" && "${MACPASTE_HISTORY_DMG_TEST_CASE:-all}" != "package" ]]; then
    source_app="$TEST_ROOT/source/粘易.app"
    create_fixture_app "$source_app"
    candidate_output="$TEST_ROOT/MacPasteHistory-1.1.0-9-$CANDIDATE_NAME.dmg"
    expect_success "one universal app and Applications link" "$BUILDER" --app "$source_app" --output "$candidate_output"
    assert_builder_output "$source_app" "$candidate_output"

    existing_output="$TEST_ROOT/existing.dmg"
    printf '%s\n' immutable >"$existing_output"
    existing_digest="$(/usr/bin/shasum -a 256 "$existing_output")"
    expect_failure "existing output" "$BUILDER" --app "$source_app" --output "$existing_output"
    [[ "$(/usr/bin/shasum -a 256 "$existing_output")" == "$existing_digest" ]] \
        || add_failure "existing output: builder modified the existing target"

    symlink_source="$TEST_ROOT/symlink-source/粘易.app"
    mkdir -p "$(dirname "$symlink_source")"
    ln -s "$source_app" "$symlink_source"
    expect_failure "symlink source app" "$BUILDER" --app "$symlink_source" --output "$TEST_ROOT/symlink-source.dmg"

    multiple_fixture="$TEST_ROOT/dmg-multiple"
    multiple_layout="$multiple_fixture/layout"
    mkdir "$multiple_fixture"
    mkdir "$multiple_layout"
    /usr/bin/ditto "$source_app" "$multiple_layout/粘易.app"
    /usr/bin/ditto "$source_app" "$multiple_layout/Extra.app"
    multiple_dmg="$multiple_fixture/MacPasteHistory-1.1.0-9-$CANDIDATE_NAME.dmg"
    create_dmg_from_directory "$multiple_layout" "$multiple_dmg"
    expect_failure "multiple apps" verify_candidate "$multiple_dmg" "$(app_digest "$source_app")"

    unexpected_fixture="$TEST_ROOT/dmg-unexpected"
    unexpected_layout="$unexpected_fixture/layout"
    mkdir "$unexpected_fixture"
    mkdir "$unexpected_layout"
    /usr/bin/ditto "$source_app" "$unexpected_layout/粘易.app"
    printf '%s\n' unexpected >"$unexpected_layout/README.txt"
    unexpected_dmg="$unexpected_fixture/MacPasteHistory-1.1.0-9-$CANDIDATE_NAME.dmg"
    create_dmg_from_directory "$unexpected_layout" "$unexpected_dmg"
    expect_failure "unexpected regular file" verify_candidate "$unexpected_dmg" "$(app_digest "$source_app")"

    symlink_fixture="$TEST_ROOT/dmg-symlink"
    symlink_layout="$symlink_fixture/layout"
    mkdir "$symlink_fixture"
    mkdir "$symlink_layout"
    ln -s "$source_app" "$symlink_layout/粘易.app"
    symlink_dmg="$symlink_fixture/MacPasteHistory-1.1.0-9-$CANDIDATE_NAME.dmg"
    create_dmg_from_directory "$symlink_layout" "$symlink_dmg"
    expect_failure "symlink app" verify_candidate "$symlink_dmg" "$(app_digest "$source_app")"

    unsafe_link_fixture="$TEST_ROOT/dmg-unsafe-link"
    unsafe_link_layout="$unsafe_link_fixture/layout"
    mkdir "$unsafe_link_fixture"
    mkdir "$unsafe_link_layout"
    /usr/bin/ditto "$source_app" "$unsafe_link_layout/粘易.app"
    ln -s /tmp "$unsafe_link_layout/Applications"
    unsafe_link_dmg="$unsafe_link_fixture/MacPasteHistory-1.1.0-9-$CANDIDATE_NAME.dmg"
    create_dmg_from_directory "$unsafe_link_layout" "$unsafe_link_dmg"
    expect_failure "unsafe Applications symlink" verify_candidate "$unsafe_link_dmg" "$(app_digest "$source_app")"

    mismatch_bundle_app="$TEST_ROOT/mismatch-bundle/粘易.app"
    create_fixture_app "$mismatch_bundle_app" com.example.Wrong
    create_dmg_fixture mismatch-bundle "$mismatch_bundle_app"
    mismatch_bundle_dmg="$CREATED_DMG"
    expect_failure "bundle ID mismatch" verify_candidate "$mismatch_bundle_dmg" "$(app_digest "$mismatch_bundle_app")"

    mismatch_version_app="$TEST_ROOT/mismatch-version/粘易.app"
    create_fixture_app "$mismatch_version_app" "$EXPECTED_BUNDLE_ID" 1.1.1 10
    create_dmg_fixture mismatch-version "$mismatch_version_app"
    mismatch_version_dmg="$CREATED_DMG"
    expect_failure "version or build mismatch" verify_candidate "$mismatch_version_dmg" "$(app_digest "$mismatch_version_app")"

    thin_binary="$TEST_ROOT/thin-executable"
    /usr/bin/lipo /usr/bin/true -thin x86_64 -output "$thin_binary"
    nonuniversal_app="$TEST_ROOT/nonuniversal/粘易.app"
    create_fixture_app "$nonuniversal_app" "$EXPECTED_BUNDLE_ID" "$EXPECTED_VERSION" "$EXPECTED_BUILD" "$thin_binary"
    create_dmg_fixture nonuniversal "$nonuniversal_app"
    nonuniversal_dmg="$CREATED_DMG"
    expect_failure "non-universal executable" verify_candidate "$nonuniversal_dmg" "$(app_digest "$nonuniversal_app")"

    wrong_digest="$(printf '%064d' 0)"
    expect_failure "app tree digest mismatch" verify_candidate "$candidate_output" "$wrong_digest"

    cp "$candidate_output.sha256" "$TEST_ROOT/original-checksum"
    printf '%064d  %s\n' 0 "$(basename "$candidate_output")" >"$candidate_output.sha256"
    expect_failure "checksum mismatch" verify_candidate "$candidate_output" "$(app_digest "$source_app")"
    mv "$TEST_ROOT/original-checksum" "$candidate_output.sha256"

    assert_strict_checksum_variants_rejected \
        "strict DMG checksum rejects" "$candidate_output" "$(app_digest "$source_app")"

    expect_success \
        "verification preserves a pre-existing mount of the same DMG" \
        verify_preserving_existing_mount \
        "$candidate_output" \
        "$(app_digest "$source_app")"

    for attach_fault in malformed-plist multiple-mounted-entities invalid-entity-fields; do
        expect_failure \
            "post-attach $attach_fault" \
            verify_candidate_with_attach_fault \
            "$attach_fault" \
            "$candidate_output" \
            "$(app_digest "$source_app")"
        assert_no_mount_for_dmg "post-attach $attach_fault cleanup" "$candidate_output"
    done

    : >"$HDIUTIL_CALL_LOG"
    expect_failure \
        "successful verification rejects detach failure" \
        verify_candidate_with_detach_failure \
        "$candidate_output" \
        "$(app_digest "$source_app")"
    detach_all_mounts_for_dmg "$candidate_output"
    assert_no_mount_for_dmg "detach failure test cleanup" "$candidate_output"

    expect_failure \
        "successful verification rejects stale associated image state" \
        verify_candidate_with_stale_info \
        "$candidate_output" \
        "$(app_digest "$source_app")"
    assert_no_mount_for_dmg "stale info test cleanup" "$candidate_output"

    for after_info_fault in malformed-plist wrong-images-type malformed-entity; do
        expect_failure \
            "successful verification rejects after-info $after_info_fault" \
            verify_candidate_with_after_info_fault \
            "$after_info_fault" \
            "$candidate_output" \
            "$(app_digest "$source_app")"
        assert_no_mount_for_dmg "after-info $after_info_fault cleanup" "$candidate_output"
    done

    : >"$HDIUTIL_CALL_LOG"
    expect_failure \
        "post-attach unrelated device text remains diagnostic only" \
        verify_candidate_with_attach_fault \
        unrelated-device-text \
        "$candidate_output" \
        "$(app_digest "$source_app")"
    if rg -q '^detach /dev/disk999999([[:space:]]|$)' "$HDIUTIL_CALL_LOG"; then
        add_failure "unrelated raw plist device text was detached"
    fi
    assert_no_mount_for_dmg "unrelated device text cleanup" "$candidate_output"

    unsigned_app="$TEST_ROOT/unsigned/粘易.app"
    /usr/bin/ditto "$source_app" "$unsigned_app"
    printf '%s\n' tamper >>"$unsigned_app/Contents/MacOS/粘易"
    create_dmg_fixture unsigned "$unsigned_app"
    unsigned_dmg="$CREATED_DMG"
    expect_failure "strict code signature" verify_candidate "$unsigned_dmg" "$(app_digest "$unsigned_app")"

    no_sandbox_app="$TEST_ROOT/no-sandbox/粘易.app"
    create_fixture_app "$no_sandbox_app"
    /usr/bin/codesign --force --deep --sign - "$no_sandbox_app" >/dev/null
    create_dmg_fixture no-sandbox "$no_sandbox_app"
    no_sandbox_dmg="$CREATED_DMG"
    expect_failure "boolean sandbox" verify_candidate "$no_sandbox_dmg" "$(app_digest "$no_sandbox_app")"

    expect_failure "formal mode rejects ad-hoc RC" "$VERIFIER" --formal "$candidate_output"

    stale_partial="$TEST_ROOT/failure-output.dmg"
    expect_failure "builder rejects version mismatch" "$BUILDER" --app "$mismatch_version_app" --output "$stale_partial"
    [[ ! -e "$stale_partial" && ! -e "$stale_partial.sha256" ]] \
        || add_failure "builder failure left a partial DMG or checksum"
fi

if [[ -x "$BUILDER" && -x "$VERIFIER" ]]; then
    package_repo="$TEST_ROOT/package-repository"
    package_app="$TEST_ROOT/package-source/粘易.app"
    package_output="$TEST_ROOT/package-output"
    package_notes="$TEST_ROOT/V1.1-release-notes.md"
    mkdir -p "$package_repo/scripts" "$package_output"
    create_fixture_app "$package_app"
    printf '%s\n' '# V1.1 DMG integration fixture' >"$package_notes"
    cp \
        "$REPO_ROOT/scripts/package-v1-1-release-candidate.sh" \
        "$REPO_ROOT/scripts/build-release-dmg.sh" \
        "$REPO_ROOT/scripts/verify-release-dmg.sh" \
        "$REPO_ROOT/scripts/verify-exact-sha256-file.py" \
        "$REPO_ROOT/scripts/verify-release-qa-package.sh" \
        "$REPO_ROOT/scripts/verify-release-qa-manifest.sh" \
        "$REPO_ROOT/scripts/release-candidate-app-tree-digest.py" \
        "$package_repo/scripts/"
    chmod +x "$package_repo/scripts/"*
    git -C "$package_repo" init -q -b release/v1.1
    git -C "$package_repo" add scripts
    git -C "$package_repo" \
        -c user.name='MacPasteHistory Fixture' \
        -c user.email='fixture@example.invalid' \
        commit -q -m 'fixture: initialize DMG packaging repository'
    package_sha="$(git -C "$package_repo" rev-parse --short=12 HEAD)"
    package_candidate="rc.$package_sha"
    package_dmg="$package_output/MacPasteHistory-1.1.0-9-$package_candidate.dmg"
    package_zip="$package_output/MacPasteHistory-1.1.0-9-$package_candidate.zip"
    expect_success \
        "RC orchestration" \
        /bin/bash -c \
        "cd \"$package_repo\" && scripts/package-v1-1-release-candidate.sh --app \"$package_app\" --output-dir \"$package_output\" --release-notes \"$package_notes\""
    [[ -s "$package_dmg" && -s "$package_dmg.sha256" ]] \
        || add_failure "RC orchestration: commit-scoped DMG and checksum are missing"
    [[ -s "$package_zip" && -s "$package_zip.sha256" ]] \
        || add_failure "RC orchestration: commit-scoped ZIP and checksum are missing"
    if [[ -s "$package_dmg" ]]; then
        expect_success \
            "RC orchestration DMG verification" \
            "$package_repo/scripts/verify-release-dmg.sh" \
            --candidate-name "$package_candidate" \
            --expected-commit "$(git -C "$package_repo" rev-parse HEAD)" \
            --expected-app-digest "$(app_digest "$package_app")" \
            "$package_dmg"
    fi
    package_manifest="$package_output/release-candidate-manifest.md"
    if [[ -s "$package_manifest" ]]; then
        tampered_manifest="$package_output/tampered-dmg-manifest.md"
        cp "$package_manifest" "$tampered_manifest"
        perl -pi -e 's/^\| DMG app SHA-256 \| `[^`]+` \|$/| DMG app SHA-256 | `0000000000000000000000000000000000000000000000000000000000000000` |/' \
            "$tampered_manifest"
        expect_failure \
            "RC manifest rejects mismatched DMG app digest" \
            "$package_repo/scripts/verify-release-qa-manifest.sh" \
            --candidate-name "$package_candidate" \
            --expected-commit "$(git -C "$package_repo" rev-parse HEAD)" \
            "$tampered_manifest"

        bogus_checksum="$package_output/bogus-dmg-checksum.txt"
        bogus_checksum_manifest="$package_output/tampered-dmg-checksum-manifest.md"
        printf '%s\n' 'non-empty but unrelated checksum evidence' >"$bogus_checksum"
        cp "$package_manifest" "$bogus_checksum_manifest"
        perl -pi -e 's/^\| DMG SHA-256 file \| `[^`]+` \|$/| DMG SHA-256 file | `bogus-dmg-checksum.txt` |/' \
            "$bogus_checksum_manifest"
        expect_failure \
            "RC manifest rejects unrelated DMG checksum file" \
            "$package_repo/scripts/verify-release-qa-manifest.sh" \
            --candidate-name "$package_candidate" \
            --expected-commit "$(git -C "$package_repo" rev-parse HEAD)" \
            "$bogus_checksum_manifest"

        canonical_package_checksum="$TEST_ROOT/canonical-package-dmg-checksum"
        cp "$package_dmg.sha256" "$canonical_package_checksum"
        package_digest="$(/usr/bin/shasum -a 256 "$package_dmg" | awk '{print $1}')"
        for checksum_variant in blank-line trailing-space tab-separator extra-newline; do
            case "$checksum_variant" in
                blank-line) printf '%s  %s\n\n' "$package_digest" "$(basename "$package_dmg")" >"$package_dmg.sha256" ;;
                trailing-space) printf '%s  %s \n' "$package_digest" "$(basename "$package_dmg")" >"$package_dmg.sha256" ;;
                tab-separator) printf '%s\t%s\n' "$package_digest" "$(basename "$package_dmg")" >"$package_dmg.sha256" ;;
                extra-newline) printf '%s  %s\n\n\n' "$package_digest" "$(basename "$package_dmg")" >"$package_dmg.sha256" ;;
            esac
            expect_failure \
                "RC manifest rejects DMG checksum $checksum_variant" \
                "$package_repo/scripts/verify-release-qa-manifest.sh" \
                --candidate-name "$package_candidate" \
                --expected-commit "$(git -C "$package_repo" rev-parse HEAD)" \
                "$package_manifest"
        done
        mv "$canonical_package_checksum" "$package_dmg.sha256"
    else
        add_failure "RC orchestration: candidate manifest is missing"
    fi
fi

waived_final_dir="$TEST_ROOT/waived-final-dmg"
waived_final_app="$waived_final_dir/source/粘易.app"
waived_final_dmg="$waived_final_dir/out/MacPasteHistory-1.1.0-9.dmg"
mkdir -p "$waived_final_dir/source" "$waived_final_dir/out"
create_fixture_app "$waived_final_app"
waived_final_digest="$(app_digest "$waived_final_app")"
expect_failure \
    "final DMG builder without --allow-adhoc rejects ad-hoc app" \
    "$BUILDER" \
    --app "$waived_final_app" \
    --output "$waived_final_dmg"
expect_success \
    "final DMG builder with --allow-adhoc creates verified MacPasteHistory-1.1.0-9.dmg" \
    "$BUILDER" \
    --allow-adhoc \
    --app "$waived_final_app" \
    --output "$waived_final_dmg"
expect_failure \
    "formal DMG verifier still rejects ad-hoc final DMG" \
    "$VERIFIER" \
    --formal \
    "$waived_final_dmg"
expect_failure \
    "DMG verifier rejects --formal combined with --allow-adhoc" \
    "$VERIFIER" \
    --formal \
    --allow-adhoc \
    --expected-app-digest "$waived_final_digest" \
    "$waived_final_dmg"
expect_failure \
    "waived final DMG verifier rejects mismatched app digest" \
    "$VERIFIER" \
    --allow-adhoc \
    --expected-app-digest "0000000000000000000000000000000000000000000000000000000000000000" \
    "$waived_final_dmg"
expect_success \
    "waived final DMG verifier accepts matching app digest and layout" \
    "$VERIFIER" \
    --allow-adhoc \
    --expected-app-digest "$waived_final_digest" \
    "$waived_final_dmg"

remaining_mounts="$(/usr/bin/hdiutil info -plist | /usr/bin/python3 -c '
import plistlib
import sys
root = sys.argv[1]
data = plistlib.loads(sys.stdin.buffer.read())
print(sum(
    1
    for image in data.get("images", [])
    if image.get("image-path", "").startswith(root + "/")
    for entity in image.get("system-entities", [])
    if entity.get("mount-point")
))
' "$TEST_ROOT")"
[[ "$remaining_mounts" == "0" ]] \
    || add_failure "mount cleanup: $remaining_mounts Task 4 DMG mount(s) remain attached"

if [[ "${#FAILURES[@]}" -gt 0 ]]; then
    printf 'Release DMG tooling contract: FAIL (%s case(s))\n' "${#FAILURES[@]}" >&2
    printf ' - %s\n' "${FAILURES[@]}" >&2
    exit 1
fi

echo "Release DMG tooling contract: PASS"
