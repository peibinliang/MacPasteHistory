#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_ROOT="$(mktemp -d /private/tmp/macpastehistory-sparkle-artifacts.XXXXXX)"
EXPECTED_PUBLIC_KEY="$(
    /usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' \
        "$REPO_ROOT/MacPasteHistory/Resources/Info.plist"
)"
EXPECTED_URL="https://github.com/peibinliang/MacPasteHistory/releases/download/V1.0.2/MacPasteHistory-1.0.2-4.zip"
VALID_SIGNATURE_SHAPE="$(
    /bin/dd if=/dev/zero bs=64 count=1 2>/dev/null \
        | /usr/bin/base64 \
        | /usr/bin/tr -d '\r\n'
)"

case "$TEST_ROOT" in
    /private/tmp/macpastehistory-sparkle-artifacts.*) ;;
    *)
        echo "Unsafe temporary test directory: $TEST_ROOT" >&2
        exit 1
        ;;
esac

trap 'rm -rf "$TEST_ROOT"' EXIT

failures=()

add_failure() {
    failures+=("$1")
}

write_appcast() {
    local appcast_path="$1"
    local enclosure_url="$2"
    local enclosure_length="$3"
    local signature_attribute="$4"

    {
        printf '%s\n' '<?xml version="1.0" encoding="utf-8"?>'
        printf '%s\n' '<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" version="2.0">'
        printf '%s\n' '  <channel>'
        printf '%s\n' '    <title>Fixture updates</title>'
        printf '%s\n' '    <item>'
        printf '%s\n' '      <title>1.0.2</title>'
        printf '%s\n' '      <sparkle:shortVersionString>1.0.2</sparkle:shortVersionString>'
        printf '%s\n' '      <sparkle:version>4</sparkle:version>'
        printf '      <enclosure url="%s" length="%s" type="application/octet-stream"%s />\n' \
            "$enclosure_url" "$enclosure_length" "$signature_attribute"
        printf '%s\n' '    </item>'
        printf '%s\n' '  </channel>'
        printf '%s\n' '</rss>'
    } >"$appcast_path"
}

expect_failure_containing() {
    local label="$1"
    local expected_message="$2"
    shift 2
    local output=""

    if output="$("$@" 2>&1)"; then
        add_failure "$label: command unexpectedly passed."
        return
    fi
    if ! printf '%s\n' "$output" | grep -Fq "$expected_message"; then
        add_failure "$label: expected error '$expected_message', got '$output'."
    fi
}

expect_success() {
    local label="$1"
    shift
    local output=""

    if ! output="$("$@" 2>&1)"; then
        add_failure "$label: command failed with '$output'."
    fi
}

fixture_repo="$TEST_ROOT/repository"
release_dir="$fixture_repo/release"
archive_app="$TEST_ROOT/archive-root/粘易.app"
archive_path="$release_dir/MacPasteHistory-1.0.2-4.zip"
appcast_path="$release_dir/appcast.xml"
source_plist="$fixture_repo/MacPasteHistory/Resources/Info.plist"

mkdir -p \
    "$fixture_repo/scripts" \
    "$fixture_repo/docs" \
    "$fixture_repo/MacPasteHistory/Resources" \
    "$release_dir" \
    "$archive_app/Contents/MacOS"

cp "$REPO_ROOT/scripts/verify-sparkle-appcast.sh" "$fixture_repo/scripts/verify-sparkle-appcast.sh" 2>/dev/null || true
cp "$REPO_ROOT/scripts/verify-sparkle-ed-signature.swift" "$fixture_repo/scripts/verify-sparkle-ed-signature.swift"
cp "$REPO_ROOT/scripts/generate-sparkle-appcast.sh" "$fixture_repo/scripts/generate-sparkle-appcast.sh" 2>/dev/null || true
cp "$REPO_ROOT/MacPasteHistory/Resources/Info.plist" "$source_plist"

/usr/bin/plutil -create xml1 "$archive_app/Contents/Info.plist"
/usr/bin/plutil -insert CFBundleIdentifier -string com.peibin.MacPasteHistory "$archive_app/Contents/Info.plist"
/usr/bin/plutil -insert CFBundleShortVersionString -string 1.0.2 "$archive_app/Contents/Info.plist"
/usr/bin/plutil -insert CFBundleVersion -string 4 "$archive_app/Contents/Info.plist"
/usr/bin/plutil -insert SUPublicEDKey -string "$EXPECTED_PUBLIC_KEY" "$archive_app/Contents/Info.plist"
cp /usr/bin/true "$archive_app/Contents/MacOS/粘易"
chmod +x "$archive_app/Contents/MacOS/粘易"
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$archive_app" "$archive_path"
(
    cd "$release_dir"
    /usr/bin/shasum -a 256 "$(basename "$archive_path")" >"$(basename "$archive_path").sha256"
)
archive_length="$(/usr/bin/stat -f '%z' "$archive_path")"

write_appcast "$appcast_path" "$EXPECTED_URL" "$archive_length" ""
expect_failure_containing \
    "unsigned appcast" \
    "missing sparkle:edSignature" \
    "$fixture_repo/scripts/verify-sparkle-appcast.sh" \
    --appcast "$appcast_path" \
    --archive "$archive_path" \
    --expected-public-key "$EXPECTED_PUBLIC_KEY"

write_appcast \
    "$appcast_path" \
    "$EXPECTED_URL" \
    "$archive_length" \
    " sparkle:edSignature=\"$VALID_SIGNATURE_SHAPE\""
expect_success \
    "isolated valid-signature-shape appcast fixture" \
    "$fixture_repo/scripts/verify-sparkle-appcast.sh" \
    --appcast "$appcast_path" \
    --archive "$archive_path" \
    --expected-public-key "$EXPECTED_PUBLIC_KEY"
expect_failure_containing \
    "shape-only signature must fail cryptographic gate" \
    "sparkle:edSignature does not cryptographically verify" \
    "$fixture_repo/scripts/verify-sparkle-appcast.sh" \
    --appcast "$appcast_path" \
    --archive "$archive_path" \
    --expected-public-key "$EXPECTED_PUBLIC_KEY" \
    --require-cryptographic-signature

v103_release_dir="$fixture_repo/release-v1.0.3"
v103_archive_app="$TEST_ROOT/archive-v1.0.3/粘易.app"
v103_archive_path="$v103_release_dir/MacPasteHistory-1.0.3-5.zip"
v103_appcast_path="$v103_release_dir/appcast.xml"
v103_expected_url="https://github.com/peibinliang/MacPasteHistory/releases/download/v1.0.3/MacPasteHistory-1.0.3-5.zip"
mkdir -p "$v103_release_dir" "$(dirname "$v103_archive_app")"
/usr/bin/ditto "$archive_app" "$v103_archive_app"
/usr/libexec/PlistBuddy -c 'Set :CFBundleShortVersionString 1.0.3' \
    "$v103_archive_app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :CFBundleVersion 5' \
    "$v103_archive_app/Contents/Info.plist"
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$v103_archive_app" "$v103_archive_path"
(
    cd "$v103_release_dir"
    /usr/bin/shasum -a 256 "$(basename "$v103_archive_path")" >"$(basename "$v103_archive_path").sha256"
)
v103_archive_length="$(/usr/bin/stat -f '%z' "$v103_archive_path")"
{
    printf '%s\n' '<?xml version="1.0" encoding="utf-8"?>'
    printf '%s\n' '<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" version="2.0">'
    printf '%s\n' '  <channel>'
    printf '%s\n' '    <title>Fixture updates</title>'
    printf '%s\n' '    <item>'
    printf '%s\n' '      <title>1.0.3</title>'
    printf '%s\n' '      <sparkle:shortVersionString>1.0.3</sparkle:shortVersionString>'
    printf '%s\n' '      <sparkle:version>5</sparkle:version>'
    printf '      <enclosure url="%s" length="%s" type="application/octet-stream" sparkle:edSignature="%s" />\n' \
        "$v103_expected_url" "$v103_archive_length" "$VALID_SIGNATURE_SHAPE"
    printf '%s\n' '    </item>'
    printf '%s\n' '  </channel>'
    printf '%s\n' '</rss>'
} >"$v103_appcast_path"
expect_success \
    "parameterized V1.0.3 appcast fixture" \
    "$fixture_repo/scripts/verify-sparkle-appcast.sh" \
    --appcast "$v103_appcast_path" \
    --archive "$v103_archive_path" \
    --expected-public-key "$EXPECTED_PUBLIC_KEY" \
    --expected-version 1.0.3 \
    --expected-build 5 \
    --expected-url "$v103_expected_url"

write_appcast \
    "$appcast_path" \
    "$EXPECTED_URL" \
    "$archive_length" \
    ' sparkle:edSignature="SYNTHETIC_FIXTURE_SIGNATURE"'
expect_failure_containing \
    "synthetic text is not an Ed25519 signature" \
    "sparkle:edSignature must be strict Base64 for a 64-byte Ed25519 signature" \
    "$fixture_repo/scripts/verify-sparkle-appcast.sh" \
    --appcast "$appcast_path" \
    --archive "$archive_path" \
    --expected-public-key "$EXPECTED_PUBLIC_KEY"

write_appcast \
    "$appcast_path" \
    "$EXPECTED_URL" \
    "$archive_length" \
    " sparkle:edSignature=\"$VALID_SIGNATURE_SHAPE\""
perl -pi -e 's#http://www\.andymatuschak\.org/xml-namespaces/sparkle#https://evil.invalid/sparkle#' \
    "$appcast_path"
expect_failure_containing \
    "evil Sparkle namespace" \
    "latest item must use the Sparkle namespace URI" \
    "$fixture_repo/scripts/verify-sparkle-appcast.sh" \
    --appcast "$appcast_path" \
    --archive "$archive_path" \
    --expected-public-key "$EXPECTED_PUBLIC_KEY"

write_appcast \
    "$appcast_path" \
    "$EXPECTED_URL" \
    "$archive_length" \
    " sparkle:edSignature=\"$VALID_SIGNATURE_SHAPE\""

perl -pi -e 's/shortVersionString>1\.0\.2/shortVersionString>1.0.0/' "$appcast_path"
expect_failure_containing \
    "unexpected appcast short version" \
    "latest item short version is not 1.0.2" \
    "$fixture_repo/scripts/verify-sparkle-appcast.sh" \
    --appcast "$appcast_path" \
    --archive "$archive_path" \
    --expected-public-key "$EXPECTED_PUBLIC_KEY"

printf '%s\n' '<rss>' >"$appcast_path"
expect_failure_containing \
    "malformed appcast XML" \
    "appcast XML does not parse" \
    "$fixture_repo/scripts/verify-sparkle-appcast.sh" \
    --appcast "$appcast_path" \
    --archive "$archive_path" \
    --expected-public-key "$EXPECTED_PUBLIC_KEY"

wrong_url="https://example.invalid/MacPasteHistory-1.0.2-4.zip"
write_appcast \
    "$appcast_path" \
    "$wrong_url" \
    "$archive_length" \
    " sparkle:edSignature=\"$VALID_SIGNATURE_SHAPE\""
expect_failure_containing \
    "unexpected enclosure URL" \
    "enclosure URL does not match" \
    "$fixture_repo/scripts/verify-sparkle-appcast.sh" \
    --appcast "$appcast_path" \
    --archive "$archive_path" \
    --expected-public-key "$EXPECTED_PUBLIC_KEY"

write_appcast \
    "$appcast_path" \
    "$EXPECTED_URL" \
    "$((archive_length + 1))" \
    " sparkle:edSignature=\"$VALID_SIGNATURE_SHAPE\""
expect_failure_containing \
    "unexpected enclosure length" \
    "enclosure length does not match archive" \
    "$fixture_repo/scripts/verify-sparkle-appcast.sh" \
    --appcast "$appcast_path" \
    --archive "$archive_path" \
    --expected-public-key "$EXPECTED_PUBLIC_KEY"

write_appcast \
    "$appcast_path" \
    "$EXPECTED_URL" \
    "$archive_length" \
    " sparkle:edSignature=\"$VALID_SIGNATURE_SHAPE\""
cp "$archive_path.sha256" "$TEST_ROOT/original-checksum"
printf '%064d  %s\n' 0 "$(basename "$archive_path")" >"$archive_path.sha256"
expect_failure_containing \
    "archive checksum mismatch" \
    "archive SHA-256 does not match adjacent checksum file" \
    "$fixture_repo/scripts/verify-sparkle-appcast.sh" \
    --appcast "$appcast_path" \
    --archive "$archive_path" \
    --expected-public-key "$EXPECTED_PUBLIC_KEY"
cp "$TEST_ROOT/original-checksum" "$archive_path.sha256"

/usr/bin/plutil -replace CFBundleIdentifier -string com.example.invalid "$archive_app/Contents/Info.plist"
rm -f "$archive_path"
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$archive_app" "$archive_path"
(
    cd "$release_dir"
    /usr/bin/shasum -a 256 "$(basename "$archive_path")" >"$(basename "$archive_path").sha256"
)
archive_length="$(/usr/bin/stat -f '%z' "$archive_path")"
write_appcast \
    "$appcast_path" \
    "$EXPECTED_URL" \
    "$archive_length" \
    " sparkle:edSignature=\"$VALID_SIGNATURE_SHAPE\""
expect_failure_containing \
    "archive bundle identifier mismatch" \
    "archive bundle identifier is not com.peibin.MacPasteHistory" \
    "$fixture_repo/scripts/verify-sparkle-appcast.sh" \
    --appcast "$appcast_path" \
    --archive "$archive_path" \
    --expected-public-key "$EXPECTED_PUBLIC_KEY"

/usr/bin/plutil -replace CFBundleIdentifier -string com.peibin.MacPasteHistory "$archive_app/Contents/Info.plist"
rm -f "$archive_path"
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$archive_app" "$archive_path"
(
    cd "$release_dir"
    /usr/bin/shasum -a 256 "$(basename "$archive_path")" >"$(basename "$archive_path").sha256"
)
archive_length="$(/usr/bin/stat -f '%z' "$archive_path")"
write_appcast \
    "$appcast_path" \
    "$EXPECTED_URL" \
    "$archive_length" \
    " sparkle:edSignature=\"$VALID_SIGNATURE_SHAPE\""

wrong_public_key="AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="
expect_failure_containing \
    "source public key mismatch" \
    "expected public key does not match source Info.plist" \
    "$fixture_repo/scripts/verify-sparkle-appcast.sh" \
    --appcast "$appcast_path" \
    --archive "$archive_path" \
    --expected-public-key "$wrong_public_key"

cp "$archive_path" "$TEST_ROOT/normal-archive.zip"
cp "$archive_path.sha256" "$TEST_ROOT/normal-archive.zip.sha256"

/usr/bin/python3 - "$archive_path" "$archive_app" <<'PY'
import stat
import sys
import zipfile

archive_path, target = sys.argv[1:]
entry = zipfile.ZipInfo("粘易.app")
entry.create_system = 3
entry.external_attr = (stat.S_IFLNK | 0o777) << 16
with zipfile.ZipFile(archive_path, "w") as archive:
    archive.writestr(entry, target)
PY
(
    cd "$release_dir"
    /usr/bin/shasum -a 256 "$(basename "$archive_path")" >"$(basename "$archive_path").sha256"
)
archive_length="$(/usr/bin/stat -f '%z' "$archive_path")"
write_appcast \
    "$appcast_path" \
    "$EXPECTED_URL" \
    "$archive_length" \
    " sparkle:edSignature=\"$VALID_SIGNATURE_SHAPE\""
expect_failure_containing \
    "appcast verifier rejects symlink-only app archive" \
    "top-level application path must not be a symbolic link" \
    "$fixture_repo/scripts/verify-sparkle-appcast.sh" \
    --appcast "$appcast_path" \
    --archive "$archive_path" \
    --expected-public-key "$EXPECTED_PUBLIC_KEY"
expect_failure_containing \
    "formal package verifier rejects symlink-only app archive" \
    "top-level application path must not be a symbolic link" \
    "$REPO_ROOT/scripts/verify-release-qa-package.sh" \
    --formal-update \
    "$archive_path"

/usr/bin/python3 - "$archive_path" <<'PY'
import sys
import zipfile

with zipfile.ZipFile(sys.argv[1], "w") as archive:
    archive.writestr("../escaped.txt", "must not escape extraction root")
PY
(
    cd "$release_dir"
    /usr/bin/shasum -a 256 "$(basename "$archive_path")" >"$(basename "$archive_path").sha256"
)
archive_length="$(/usr/bin/stat -f '%z' "$archive_path")"
write_appcast \
    "$appcast_path" \
    "$EXPECTED_URL" \
    "$archive_length" \
    " sparkle:edSignature=\"$VALID_SIGNATURE_SHAPE\""
expect_failure_containing \
    "appcast verifier rejects zip-slip entry" \
    "unsafe archive entry path" \
    "$fixture_repo/scripts/verify-sparkle-appcast.sh" \
    --appcast "$appcast_path" \
    --archive "$archive_path" \
    --expected-public-key "$EXPECTED_PUBLIC_KEY"
expect_failure_containing \
    "formal package verifier rejects zip-slip entry" \
    "unsafe archive entry path" \
    "$REPO_ROOT/scripts/verify-release-qa-package.sh" \
    --formal-update \
    "$archive_path"

future_archive_path="$release_dir/MacPasteHistory-1.0.4-6.zip"
cp "$archive_path" "$future_archive_path"
(
    cd "$release_dir"
    /usr/bin/shasum -a 256 "$(basename "$future_archive_path")" >"$(basename "$future_archive_path").sha256"
)
expect_failure_containing \
    "formal package verifier accepts future version naming before content validation" \
    "unsafe archive entry path" \
    "$REPO_ROOT/scripts/verify-release-qa-package.sh" \
    --formal-update \
    "$future_archive_path"

unknown_archive_path="$release_dir/MacPasteHistory-unknown-unknown.zip"
unknown_archive_root="$TEST_ROOT/unknown-archive-root"
unknown_app="$unknown_archive_root/粘易.app"
mkdir -p "$unknown_archive_root"
/usr/bin/ditto "$archive_app" "$unknown_app"
/usr/bin/plutil -remove CFBundleShortVersionString "$unknown_app/Contents/Info.plist"
/usr/bin/plutil -remove CFBundleVersion "$unknown_app/Contents/Info.plist"
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$unknown_app" "$unknown_archive_path"
(
    cd "$release_dir"
    /usr/bin/shasum -a 256 "$(basename "$unknown_archive_path")" >"$(basename "$unknown_archive_path").sha256"
)
expect_failure_containing \
    "formal package verifier rejects missing version metadata" \
    "version and build metadata" \
    "$REPO_ROOT/scripts/verify-release-qa-package.sh" \
    --formal-update \
    "$unknown_archive_path"

/usr/bin/python3 - "$archive_path" <<'PY'
import sys
import zipfile

with zipfile.ZipFile(sys.argv[1], "w") as archive:
    archive.writestr("/absolute-escape.txt", "must not use an absolute extraction path")
PY
(
    cd "$release_dir"
    /usr/bin/shasum -a 256 "$(basename "$archive_path")" >"$(basename "$archive_path").sha256"
)
archive_length="$(/usr/bin/stat -f '%z' "$archive_path")"
write_appcast \
    "$appcast_path" \
    "$EXPECTED_URL" \
    "$archive_length" \
    " sparkle:edSignature=\"$VALID_SIGNATURE_SHAPE\""
expect_failure_containing \
    "appcast verifier rejects absolute archive entry" \
    "unsafe archive entry path" \
    "$fixture_repo/scripts/verify-sparkle-appcast.sh" \
    --appcast "$appcast_path" \
    --archive "$archive_path" \
    --expected-public-key "$EXPECTED_PUBLIC_KEY"
expect_failure_containing \
    "formal package verifier rejects absolute archive entry" \
    "unsafe archive entry path" \
    "$REPO_ROOT/scripts/verify-release-qa-package.sh" \
    --formal-update \
    "$archive_path"

cp "$TEST_ROOT/normal-archive.zip" "$archive_path"
cp "$TEST_ROOT/normal-archive.zip.sha256" "$archive_path.sha256"
outside_target="$TEST_ROOT/outside-target"
echo "outside extraction root" >"$outside_target"
ln -s "$outside_target" "$archive_app/Contents/EscapeLink"
rm -f "$archive_path"
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$archive_app" "$archive_path"
(
    cd "$release_dir"
    /usr/bin/shasum -a 256 "$(basename "$archive_path")" >"$(basename "$archive_path").sha256"
)
archive_length="$(/usr/bin/stat -f '%z' "$archive_path")"
write_appcast \
    "$appcast_path" \
    "$EXPECTED_URL" \
    "$archive_length" \
    " sparkle:edSignature=\"$VALID_SIGNATURE_SHAPE\""
expect_failure_containing \
    "appcast verifier rejects escaping bundle symlink" \
    "bundle symlink escapes application bundle" \
    "$fixture_repo/scripts/verify-sparkle-appcast.sh" \
    --appcast "$appcast_path" \
    --archive "$archive_path" \
    --expected-public-key "$EXPECTED_PUBLIC_KEY"
expect_failure_containing \
    "formal package verifier rejects escaping bundle symlink" \
    "bundle symlink escapes application bundle" \
    "$REPO_ROOT/scripts/verify-release-qa-package.sh" \
    --formal-update \
    "$archive_path"

rm "$archive_app/Contents/EscapeLink"
outside_app_staging="$TEST_ROOT/outside-app-staging"
mkdir -p "$outside_app_staging/__MACOSX"
/usr/bin/ditto "$archive_app" "$outside_app_staging/粘易.app"
echo "outside the application bundle" >"$outside_app_staging/__MACOSX/target"
ln -s "../../__MACOSX/target" "$outside_app_staging/粘易.app/Contents/EscapeLink"
rm -f "$archive_path"
/usr/bin/ditto -c -k --sequesterRsrc "$outside_app_staging" "$archive_path"
(
    cd "$release_dir"
    /usr/bin/shasum -a 256 "$(basename "$archive_path")" >"$(basename "$archive_path").sha256"
)
archive_length="$(/usr/bin/stat -f '%z' "$archive_path")"
write_appcast \
    "$appcast_path" \
    "$EXPECTED_URL" \
    "$archive_length" \
    " sparkle:edSignature=\"$VALID_SIGNATURE_SHAPE\""
expect_failure_containing \
    "appcast verifier rejects bundle symlink outside app" \
    "bundle symlink escapes application bundle" \
    "$fixture_repo/scripts/verify-sparkle-appcast.sh" \
    --appcast "$appcast_path" \
    --archive "$archive_path" \
    --expected-public-key "$EXPECTED_PUBLIC_KEY"

ln -s "Info.plist" "$archive_app/Contents/InternalInfoLink"
rm -f "$archive_path"
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$archive_app" "$archive_path"
(
    cd "$release_dir"
    /usr/bin/shasum -a 256 "$(basename "$archive_path")" >"$(basename "$archive_path").sha256"
)
archive_length="$(/usr/bin/stat -f '%z' "$archive_path")"
write_appcast \
    "$appcast_path" \
    "$EXPECTED_URL" \
    "$archive_length" \
    " sparkle:edSignature=\"$VALID_SIGNATURE_SHAPE\""
expect_success \
    "appcast verifier allows internal bundle symlink" \
    "$fixture_repo/scripts/verify-sparkle-appcast.sh" \
    --appcast "$appcast_path" \
    --archive "$archive_path" \
    --expected-public-key "$EXPECTED_PUBLIC_KEY"
rm "$archive_app/Contents/InternalInfoLink"

cp "$TEST_ROOT/normal-archive.zip" "$archive_path"
cp "$TEST_ROOT/normal-archive.zip.sha256" "$archive_path.sha256"
archive_length="$(/usr/bin/stat -f '%z' "$archive_path")"
write_appcast \
    "$appcast_path" \
    "$EXPECTED_URL" \
    "$archive_length" \
    " sparkle:edSignature=\"$VALID_SIGNATURE_SHAPE\""

sparkle_bin="$TEST_ROOT/fake-sparkle-bin"
sparkle_args_record="$TEST_ROOT/generate-appcast-args.txt"
formal_gate_record="$TEST_ROOT/formal-gate-args.txt"
mkdir -p "$sparkle_bin"
cat >"$fixture_repo/scripts/verify-release-qa-package.sh" <<'FAKE_FORMAL_GATE'
#!/usr/bin/env bash
set -euo pipefail

: "${FORMAL_GATE_RECORD:?}"
printf '%s\n' "$@" >"$FORMAL_GATE_RECORD"
if [[ "$#" -eq 2 ]]; then
    [[ "$1" == "--formal-update" && -f "$2" ]]
elif [[ "$#" -eq 1 ]]; then
    [[ -f "$1" ]]
else
    exit 1
fi
FAKE_FORMAL_GATE
chmod +x "$fixture_repo/scripts/verify-release-qa-package.sh"
cat >"$sparkle_bin/generate_appcast" <<'FAKE_GENERATE_APPCAST'
#!/usr/bin/env bash
set -euo pipefail

: "${SPARKLE_ARGS_RECORD:?}"
printf '%s\n' "$@" >"$SPARKLE_ARGS_RECORD"
release_directory=""
download_url_prefix=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --download-url-prefix)
            download_url_prefix="$2"
            shift 2
            ;;
        --maximum-versions)
            shift 2
            ;;
        *)
            release_directory="$1"
            shift
            ;;
    esac
done
archive_path="$release_directory/MacPasteHistory-1.0.2-4.zip"
if [[ ! -f "$archive_path" ]]; then
    archive_path="$(find "$release_directory" -maxdepth 1 -type f -name 'MacPasteHistory-*.zip' -print -quit)"
fi
archive_name="$(basename "$archive_path")"
version_build="${archive_name#MacPasteHistory-}"
version_build="${version_build%.zip}"
build="${version_build##*-}"
version="${version_build%-$build}"
archive_length="$(/usr/bin/stat -f '%z' "$archive_path")"
valid_signature_shape="$(
    if [[ -n "${SPARKLE_FIXTURE_SIGNATURE:-}" ]]; then
        printf '%s' "$SPARKLE_FIXTURE_SIGNATURE"
    else
        /bin/dd if=/dev/zero bs=64 count=1 2>/dev/null \
            | /usr/bin/base64 \
            | /usr/bin/tr -d '\r\n'
    fi
)"
if [[ "${SPARKLE_MUTATE_STAGED_ARCHIVE:-0}" == "1" ]]; then
    [[ "$release_directory" == /private/tmp/macpastehistory-isolated-appcast.* ]] || exit 1
    : "${SPARKLE_FIXTURE_PRIVATE_KEY:?}"
    /usr/bin/python3 - "$archive_path" <<'PY'
import sys
import zipfile

with zipfile.ZipFile(sys.argv[1], "a") as archive:
    archive.writestr("粘易.app/Contents/staged-only-fixture.txt", "staged mutation")
PY
    (
        cd "$release_directory"
        /usr/bin/shasum -a 256 "$archive_name" >"$archive_name.sha256"
    )
    valid_signature_shape="$(/usr/bin/swift -e '
import CryptoKit
import Foundation
let key = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
let archive = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]))
print(try key.signature(for: archive).base64EncodedString())
' "$SPARKLE_FIXTURE_PRIVATE_KEY" "$archive_path")"
    archive_length="$(/usr/bin/stat -f '%z' "$archive_path")"
fi
signature_attribute=" sparkle:edSignature=\"$valid_signature_shape\""
if [[ "${SPARKLE_UNSIGNED_FIXTURE:-0}" == "1" ]]; then
    signature_attribute=""
fi
cat >"$release_directory/appcast.xml" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" version="2.0">
  <channel>
    <item>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:version>$build</sparkle:version>
      <enclosure url="$download_url_prefix$archive_name" length="$archive_length"$signature_attribute />
    </item>
  </channel>
</rss>
EOF
FAKE_GENERATE_APPCAST
chmod +x "$sparkle_bin/generate_appcast"
rm -f "$release_dir/appcast.xml" "$fixture_repo/docs/appcast.xml"
export SPARKLE_ARGS_RECORD="$sparkle_args_record"
export FORMAL_GATE_RECORD="$formal_gate_record"
expect_failure_containing \
    "appcast generator rejects shape-only signature" \
    "sparkle:edSignature does not cryptographically verify" \
    "$fixture_repo/scripts/generate-sparkle-appcast.sh" \
    --release-directory "$release_dir" \
    --sparkle-bin-directory "$sparkle_bin"
if [[ -e "$fixture_repo/docs/appcast.xml" ]]; then
    add_failure "appcast generator copied shape-only XML to docs/appcast.xml."
fi

umask 077
fixture_private_key="$TEST_ROOT/fixture-private-key"
fixture_public_key="$(/usr/bin/swift -e '
import CryptoKit
import Foundation
let key = Curve25519.Signing.PrivateKey()
try key.rawRepresentation.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
print(key.publicKey.rawRepresentation.base64EncodedString())
' "$fixture_private_key")"
/usr/libexec/PlistBuddy -c "Set :SUPublicEDKey $fixture_public_key" "$source_plist"
/usr/libexec/PlistBuddy -c "Set :SUPublicEDKey $fixture_public_key" "$archive_app/Contents/Info.plist"
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$archive_app" "$archive_path"
(
    cd "$release_dir"
    /usr/bin/shasum -a 256 "$(basename "$archive_path")" >"$(basename "$archive_path").sha256"
)
export SPARKLE_FIXTURE_SIGNATURE="$(/usr/bin/swift -e '
import CryptoKit
import Foundation
let key = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
let archive = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]))
print(try key.signature(for: archive).base64EncodedString())
' "$fixture_private_key" "$archive_path")"
expect_success \
    "appcast generator verifies real signature before copying" \
    "$fixture_repo/scripts/generate-sparkle-appcast.sh" \
    --release-directory "$release_dir" \
    --sparkle-bin-directory "$sparkle_bin"
expect_success \
    "integrated cryptographic appcast verification" \
    "$fixture_repo/scripts/verify-sparkle-appcast.sh" \
    --appcast "$release_dir/appcast.xml" \
    --archive "$archive_path" \
    --expected-public-key "$fixture_public_key" \
    --require-cryptographic-signature
unset SPARKLE_ARGS_RECORD FORMAL_GATE_RECORD

if [[ ! -f "$fixture_repo/docs/appcast.xml" ]]; then
    add_failure "appcast generator did not copy verified XML to docs/appcast.xml."
elif ! cmp -s "$release_dir/appcast.xml" "$fixture_repo/docs/appcast.xml"; then
    add_failure "copied docs/appcast.xml differs from the verified generated XML."
fi
expected_arguments="$TEST_ROOT/expected-generate-appcast-args.txt"
{
    echo "--download-url-prefix"
    echo "https://github.com/peibinliang/MacPasteHistory/releases/download/V1.0.2/"
    echo "--maximum-versions"
    echo "10"
    echo "$release_dir"
} >"$expected_arguments"
if ! cmp -s "$expected_arguments" "$sparkle_args_record"; then
    add_failure "generate_appcast did not receive the fixed prefix and maximum version arguments."
fi
if [[ "$(sed -n '1p' "$formal_gate_record")" != "--formal-update" \
    || "$(sed -n '2p' "$formal_gate_record")" != "$archive_path" ]]; then
    add_failure "generator did not verify the explicit archive through the formal update gate."
fi

export SPARKLE_ARGS_RECORD="$sparkle_args_record"
export FORMAL_GATE_RECORD="$formal_gate_record"
expect_success \
    "appcast generator supports an explicit ad-hoc waiver" \
    "$fixture_repo/scripts/generate-sparkle-appcast.sh" \
    --release-directory "$release_dir" \
    --sparkle-bin-directory "$sparkle_bin" \
    --allow-adhoc
unset SPARKLE_ARGS_RECORD FORMAL_GATE_RECORD
if [[ "$(wc -l <"$formal_gate_record" | tr -d '[:space:]')" != "1" \
    || "$(sed -n '1p' "$formal_gate_record")" != "$archive_path" ]]; then
    add_failure "ad-hoc waiver did not use the non-formal package verifier path."
fi

future_release_dir="$fixture_repo/future-release"
future_archive_root="$TEST_ROOT/future-archive-root"
future_app="$future_archive_root/粘易.app"
mkdir -p "$future_release_dir" "$future_archive_root"
/usr/bin/ditto "$archive_app" "$future_app"
/usr/bin/plutil -replace CFBundleShortVersionString -string 1.0.4 "$future_app/Contents/Info.plist"
/usr/bin/plutil -replace CFBundleVersion -string 6 "$future_app/Contents/Info.plist"
future_archive="$future_release_dir/MacPasteHistory-1.0.4-6.zip"
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$future_app" "$future_archive"
(
    cd "$future_release_dir"
    /usr/bin/shasum -a 256 "$(basename "$future_archive")" >"$(basename "$future_archive").sha256"
)
export SPARKLE_FIXTURE_SIGNATURE="$(/usr/bin/swift -e '
import CryptoKit
import Foundation
let key = try Curve25519.Signing.PrivateKey(rawRepresentation: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
let archive = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]))
print(try key.signature(for: archive).base64EncodedString())
' "$fixture_private_key" "$future_archive")"
export SPARKLE_ARGS_RECORD="$sparkle_args_record"
export FORMAL_GATE_RECORD="$formal_gate_record"
expect_success \
    "appcast generator supports an explicit future version" \
    "$fixture_repo/scripts/generate-sparkle-appcast.sh" \
    --release-directory "$future_release_dir" \
    --sparkle-bin-directory "$sparkle_bin" \
    --expected-version 1.0.4 \
    --expected-build 6 \
    --download-url-prefix https://github.com/peibinliang/MacPasteHistory/releases/download/v1.0.4/

isolated_release_dir="$fixture_repo/isolated-input"
isolated_output_dir="$TEST_ROOT/isolated-output"
isolated_output="$isolated_output_dir/appcast.xml"
isolated_url_prefix="https://127.0.0.1:18443/updates/"
mkdir -p "$isolated_release_dir" "$isolated_output_dir"
cp "$future_archive" "$future_archive.sha256" "$isolated_release_dir/"
isolated_input_sha="$(/usr/bin/shasum -a 256 "$isolated_release_dir/$(basename "$future_archive")" | awk '{print $1}')"
cp "$fixture_repo/docs/appcast.xml" "$TEST_ROOT/public-appcast-before-isolated.xml"

expect_failure_containing \
    "isolated appcast rejects an empty explicit output path" \
    "isolated output path must not be empty" \
    "$fixture_repo/scripts/generate-sparkle-appcast.sh" \
    --release-directory "$isolated_release_dir" \
    --sparkle-bin-directory "$sparkle_bin" \
    --expected-version 1.0.4 \
    --expected-build 6 \
    --isolated-output-path "" \
    --download-url-prefix "$isolated_url_prefix" \
    --allow-adhoc
expect_failure_containing \
    "isolated appcast requires explicit loopback HTTPS URL" \
    "isolated mode requires an explicit loopback HTTPS download URL prefix" \
    "$fixture_repo/scripts/generate-sparkle-appcast.sh" \
    --release-directory "$isolated_release_dir" \
    --sparkle-bin-directory "$sparkle_bin" \
    --expected-version 1.0.4 \
    --expected-build 6 \
    --isolated-output-path "$isolated_output" \
    --allow-adhoc
expect_failure_containing \
    "isolated appcast rejects remote host" \
    "isolated download URL prefix must be loopback HTTPS" \
    "$fixture_repo/scripts/generate-sparkle-appcast.sh" \
    --release-directory "$isolated_release_dir" \
    --sparkle-bin-directory "$sparkle_bin" \
    --expected-version 1.0.4 \
    --expected-build 6 \
    --isolated-output-path "$isolated_output" \
    --download-url-prefix "https://example.invalid/updates/" \
    --allow-adhoc
expect_failure_containing \
    "isolated appcast rejects HTTP" \
    "isolated download URL prefix must be loopback HTTPS" \
    "$fixture_repo/scripts/generate-sparkle-appcast.sh" \
    --release-directory "$isolated_release_dir" \
    --sparkle-bin-directory "$sparkle_bin" \
    --expected-version 1.0.4 \
    --expected-build 6 \
    --isolated-output-path "$isolated_output" \
    --download-url-prefix "http://127.0.0.1:18443/updates/" \
    --allow-adhoc
expect_failure_containing \
    "isolated appcast rejects URL path traversal" \
    "isolated download URL prefix must be loopback HTTPS" \
    "$fixture_repo/scripts/generate-sparkle-appcast.sh" \
    --release-directory "$isolated_release_dir" \
    --sparkle-bin-directory "$sparkle_bin" \
    --expected-version 1.0.4 \
    --expected-build 6 \
    --isolated-output-path "$isolated_output" \
    --download-url-prefix "https://127.0.0.1:18443/../updates/" \
    --allow-adhoc
expect_failure_containing \
    "isolated appcast rejects repository output" \
    "isolated output must be outside the repository and release directory" \
    "$fixture_repo/scripts/generate-sparkle-appcast.sh" \
    --release-directory "$isolated_release_dir" \
    --sparkle-bin-directory "$sparkle_bin" \
    --expected-version 1.0.4 \
    --expected-build 6 \
    --isolated-output-path "$fixture_repo/docs/appcast.xml" \
    --download-url-prefix "$isolated_url_prefix" \
    --allow-adhoc
expect_failure_containing \
    "isolated appcast rejects release directory output" \
    "isolated output must be outside the repository and release directory" \
    "$fixture_repo/scripts/generate-sparkle-appcast.sh" \
    --release-directory "$isolated_release_dir" \
    --sparkle-bin-directory "$sparkle_bin" \
    --expected-version 1.0.4 \
    --expected-build 6 \
    --isolated-output-path "$isolated_release_dir/appcast.xml" \
    --download-url-prefix "$isolated_url_prefix" \
    --allow-adhoc

valid_isolated_signature="$SPARKLE_FIXTURE_SIGNATURE"
export SPARKLE_FIXTURE_SIGNATURE="$VALID_SIGNATURE_SHAPE"
expect_failure_containing \
    "isolated appcast refuses an invalid signature before publication" \
    "sparkle:edSignature does not cryptographically verify" \
    "$fixture_repo/scripts/generate-sparkle-appcast.sh" \
    --release-directory "$isolated_release_dir" \
    --sparkle-bin-directory "$sparkle_bin" \
    --expected-version 1.0.4 \
    --expected-build 6 \
    --isolated-output-path "$isolated_output" \
    --download-url-prefix "$isolated_url_prefix" \
    --allow-adhoc
if [[ -e "$isolated_output" || -e "$isolated_release_dir/appcast.xml" ]]; then
    add_failure "invalid isolated signature produced an output or mutated the input directory."
fi
export SPARKLE_FIXTURE_SIGNATURE="$valid_isolated_signature"

mutated_output="$isolated_output_dir/mutated-appcast.xml"
export SPARKLE_MUTATE_STAGED_ARCHIVE=1
export SPARKLE_FIXTURE_PRIVATE_KEY="$fixture_private_key"
expect_failure_containing \
    "isolated appcast rejects a staged-only archive mutation and signature" \
    "sparkle:edSignature does not cryptographically verify" \
    "$fixture_repo/scripts/generate-sparkle-appcast.sh" \
    --release-directory "$isolated_release_dir" \
    --sparkle-bin-directory "$sparkle_bin" \
    --expected-version 1.0.4 \
    --expected-build 6 \
    --isolated-output-path "$mutated_output" \
    --download-url-prefix "$isolated_url_prefix" \
    --allow-adhoc
unset SPARKLE_MUTATE_STAGED_ARCHIVE SPARKLE_FIXTURE_PRIVATE_KEY
if [[ -e "$mutated_output" || -e "$isolated_release_dir/appcast.xml" ]]; then
    add_failure "staged-only archive mutation produced an isolated appcast or altered the input directory."
fi
if [[ "$(/usr/bin/shasum -a 256 "$isolated_release_dir/$(basename "$future_archive")" | awk '{print $1}')" != "$isolated_input_sha" ]]; then
    add_failure "staged-only mutation changed the immutable input archive."
fi

expect_success \
    "isolated appcast uses a staged copy and leaves public feed untouched" \
    "$fixture_repo/scripts/generate-sparkle-appcast.sh" \
    --release-directory "$isolated_release_dir" \
    --sparkle-bin-directory "$sparkle_bin" \
    --expected-version 1.0.4 \
    --expected-build 6 \
    --isolated-output-path "$isolated_output" \
    --download-url-prefix "$isolated_url_prefix" \
    --allow-adhoc
if [[ ! -f "$isolated_output" || -e "$isolated_release_dir/appcast.xml" ]]; then
    add_failure "isolated generation did not create only the output appcast."
fi
if [[ "$(sed -n '2p' "$sparkle_args_record")" != "$isolated_url_prefix" \
    || "$(sed -n '5p' "$sparkle_args_record")" != /private/tmp/macpastehistory-isolated-appcast.* ]]; then
    add_failure "isolated generation did not invoke Sparkle in a temporary stage with the loopback URL."
fi
if ! cmp -s "$fixture_repo/docs/appcast.xml" "$TEST_ROOT/public-appcast-before-isolated.xml"; then
    add_failure "isolated generation changed the public appcast."
fi
if [[ "$(/usr/bin/shasum -a 256 "$isolated_release_dir/$(basename "$future_archive")" | awk '{print $1}')" != "$isolated_input_sha" ]]; then
    add_failure "isolated generation changed the input archive."
fi
expect_success \
    "isolated appcast verifies exact local URL and cryptographic signature" \
    "$fixture_repo/scripts/verify-sparkle-appcast.sh" \
    --appcast "$isolated_output" \
    --archive "$isolated_release_dir/$(basename "$future_archive")" \
    --expected-public-key "$fixture_public_key" \
    --expected-version 1.0.4 \
    --expected-build 6 \
    --expected-url "$isolated_url_prefix$(basename "$future_archive")" \
    --require-cryptographic-signature
expect_failure_containing \
    "isolated appcast rejects output overwrite" \
    "isolated output path already exists" \
    "$fixture_repo/scripts/generate-sparkle-appcast.sh" \
    --release-directory "$isolated_release_dir" \
    --sparkle-bin-directory "$sparkle_bin" \
    --expected-version 1.0.4 \
    --expected-build 6 \
    --isolated-output-path "$isolated_output" \
    --download-url-prefix "$isolated_url_prefix" \
    --allow-adhoc

symlink_output="$TEST_ROOT/symlink-appcast.xml"
ln -s "$TEST_ROOT/nonexistent-appcast.xml" "$symlink_output"
expect_failure_containing \
    "isolated appcast rejects dangling symlink output" \
    "isolated output path already exists" \
    "$fixture_repo/scripts/generate-sparkle-appcast.sh" \
    --release-directory "$isolated_release_dir" \
    --sparkle-bin-directory "$sparkle_bin" \
    --expected-version 1.0.4 \
    --expected-build 6 \
    --isolated-output-path "$symlink_output" \
    --download-url-prefix "$isolated_url_prefix" \
    --allow-adhoc

ln -s "$isolated_output_dir" "$TEST_ROOT/isolated-output-link"
expect_failure_containing \
    "isolated appcast rejects symlink parent" \
    "isolated output path must have a physical parent directory" \
    "$fixture_repo/scripts/generate-sparkle-appcast.sh" \
    --release-directory "$isolated_release_dir" \
    --sparkle-bin-directory "$sparkle_bin" \
    --expected-version 1.0.4 \
    --expected-build 6 \
    --isolated-output-path "$TEST_ROOT/isolated-output-link/new.xml" \
    --download-url-prefix "$isolated_url_prefix" \
    --allow-adhoc

expect_failure_containing \
    "isolated appcast rejects nonabsolute output" \
    "isolated output path must be absolute" \
    "$fixture_repo/scripts/generate-sparkle-appcast.sh" \
    --release-directory "$isolated_release_dir" \
    --sparkle-bin-directory "$sparkle_bin" \
    --expected-version 1.0.4 \
    --expected-build 6 \
    --isolated-output-path "relative-appcast.xml" \
    --download-url-prefix "$isolated_url_prefix" \
    --allow-adhoc
unset SPARKLE_ARGS_RECORD FORMAL_GATE_RECORD SPARKLE_FIXTURE_SIGNATURE

if [[ -f "$fixture_repo/docs/appcast.xml" ]]; then
    cp "$fixture_repo/docs/appcast.xml" "$TEST_ROOT/verified-docs-appcast.xml"
else
    add_failure "verified docs appcast was unavailable for the unsigned regression fixture."
    : >"$TEST_ROOT/verified-docs-appcast.xml"
fi
export SPARKLE_ARGS_RECORD="$sparkle_args_record"
export FORMAL_GATE_RECORD="$formal_gate_record"
export SPARKLE_UNSIGNED_FIXTURE=1
expect_failure_containing \
    "generator refuses unsigned appcast" \
    "missing sparkle:edSignature" \
    "$fixture_repo/scripts/generate-sparkle-appcast.sh" \
    --release-directory "$release_dir" \
    --sparkle-bin-directory "$sparkle_bin"
unset SPARKLE_ARGS_RECORD FORMAL_GATE_RECORD SPARKLE_UNSIGNED_FIXTURE
if ! cmp -s "$fixture_repo/docs/appcast.xml" "$TEST_ROOT/verified-docs-appcast.xml"; then
    add_failure "generator changed docs/appcast.xml after unsigned verification failed."
fi

package_fixture="$TEST_ROOT/package-fixture"
package_fake_bin="$package_fixture/fake-bin"
package_app="$package_fixture/input/粘易.app"
package_output="$package_fixture/output"
package_verify_record="$package_fixture/package-verify-args.txt"
package_release_notes="$package_fixture/release-notes.md"
mkdir -p "$package_fixture/scripts" "$package_fake_bin" "$package_fixture/input"
cp "$REPO_ROOT/scripts/package-release-qa-build.sh" "$package_fixture/scripts/package-release-qa-build.sh"
/usr/bin/ditto "$archive_app" "$package_app"
echo "Synthetic fixture release notes." >"$package_release_notes"

cat >"$package_fake_bin/codesign" <<'FAKE_CODESIGN'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-}" == "-dvvv" ]]; then
    {
        echo "Signature size=9000"
        echo "Authority=Developer ID Application: Synthetic Fixture (TESTTEAM01)"
        echo "TeamIdentifier=TESTTEAM01"
    } >&2
fi
exit 0
FAKE_CODESIGN
cat >"$package_fake_bin/spctl" <<'FAKE_SPCTL'
#!/usr/bin/env bash
set -euo pipefail
echo "synthetic fixture: accepted"
echo "source=Notarized Developer ID"
FAKE_SPCTL
cat >"$package_fixture/scripts/verify-sparkle-release-bundle.sh" <<'FAKE_BUNDLE_VERIFY'
#!/usr/bin/env bash
set -euo pipefail
[[ "$#" -eq 1 && -d "$1" ]]
FAKE_BUNDLE_VERIFY
cat >"$package_fixture/scripts/verify-release-qa-package.sh" <<'FAKE_PACKAGE_VERIFY'
#!/usr/bin/env bash
set -euo pipefail
: "${PACKAGE_VERIFY_RECORD:?}"
[[ "$#" -eq 2 && "$1" == "--formal-update" && -f "$2" && -f "$2.sha256" ]]
printf '%s\n' "$@" >"$PACKAGE_VERIFY_RECORD"
FAKE_PACKAGE_VERIFY
chmod +x \
    "$package_fake_bin/codesign" \
    "$package_fake_bin/spctl" \
    "$package_fixture/scripts/verify-sparkle-release-bundle.sh" \
    "$package_fixture/scripts/verify-release-qa-package.sh"

expect_failure_containing \
    "formal packaging rejects output inside app" \
    "formal output directory must not be the app bundle or inside it" \
    env PATH="$package_fake_bin:$PATH" \
    "$package_fixture/scripts/package-release-qa-build.sh" \
    --formal-update \
    --app "$package_app" \
    --output-dir "$package_app/Contents/ReleaseOutput"

mkdir -p "$package_app/Contents/AliasedReleaseOutput"
package_output_alias="$package_fixture/output-alias"
ln -s "$package_app/Contents/AliasedReleaseOutput" "$package_output_alias"
expect_failure_containing \
    "formal packaging canonicalizes output symlink into app" \
    "formal output directory must not be the app bundle or inside it" \
    env PATH="$package_fake_bin:$PATH" \
    "$package_fixture/scripts/package-release-qa-build.sh" \
    --formal-update \
    --app "$package_app" \
    --output-dir "$package_output_alias"

package_app_link="$package_fixture/input/AppLink.app"
ln -s "$package_app" "$package_app_link"
expect_failure_containing \
    "formal packaging rejects symlink app input" \
    "formal update app path must not be a symbolic link" \
    env PATH="$package_fake_bin:$PATH" \
    "$package_fixture/scripts/package-release-qa-build.sh" \
    --formal-update \
    --app "$package_app_link" \
    --output-dir "$package_output"
expect_failure_containing \
    "formal packaging rejects symlink app input with trailing slash" \
    "formal update app path must not be a symbolic link" \
    env PATH="$package_fake_bin:$PATH" \
    "$package_fixture/scripts/package-release-qa-build.sh" \
    --formal-update \
    --app "$package_app_link/" \
    --output-dir "$package_output"

export PACKAGE_VERIFY_RECORD="$package_verify_record"
expect_success \
    "formal packaging verifies staged archive before success" \
    env PATH="$package_fake_bin:$PATH" \
    "$package_fixture/scripts/package-release-qa-build.sh" \
    --formal-update \
    --app "$package_app" \
    --output-dir "$package_output" \
    --release-notes "$package_release_notes"
unset PACKAGE_VERIFY_RECORD
if [[ ! -f "$package_output/MacPasteHistory-1.0.2-4.zip" \
    || ! -f "$package_output/MacPasteHistory-1.0.2-4.zip.sha256" \
    || ! -f "$package_output/MacPasteHistory-1.0.2-4-release-notes.md" ]]; then
    add_failure "formal packaging did not produce all three expected artifacts."
fi
if [[ ! -f "$package_verify_record" \
    || "$(sed -n '1p' "$package_verify_record")" != "--formal-update" ]]; then
    add_failure "formal packaging did not verify the staged archive before success."
fi

formal_app="$TEST_ROOT/formal/粘易.app"
mkdir -p "$formal_app/Contents"
cp "$archive_app/Contents/Info.plist" "$formal_app/Contents/Info.plist"
expect_failure_containing \
    "formal packaging rejects unsigned application" \
    "Developer ID Application signature is required" \
    "$REPO_ROOT/scripts/package-release-qa-build.sh" \
    --formal-update \
    --app "$formal_app" \
    --output-dir "$TEST_ROOT/formal-output"

expect_failure_containing \
    "formal archive verifier rejects unsigned application" \
    "Developer ID Application signature is required" \
    "$REPO_ROOT/scripts/verify-release-qa-package.sh" \
    --formal-update \
    "$archive_path"

candidate_archive="$TEST_ROOT/MacPasteHistory-1.1.0-8-rc.0123456789ab.zip"
candidate_root="$TEST_ROOT/candidate-root"
candidate_app="$candidate_root/粘易.app"
mkdir -p "$candidate_root"
/usr/bin/ditto "$archive_app" "$candidate_app"
/usr/bin/plutil -create xml1 "$TEST_ROOT/candidate-entitlements.plist"
/usr/libexec/PlistBuddy -c 'Add :com.apple.security.app-sandbox bool true' \
    "$TEST_ROOT/candidate-entitlements.plist"
/usr/bin/codesign --force --deep --sign - \
    --entitlements "$TEST_ROOT/candidate-entitlements.plist" \
    "$candidate_app" >/dev/null
/usr/bin/plutil -replace CFBundleShortVersionString -string 1.1.0 "$candidate_app/Contents/Info.plist"
/usr/bin/plutil -replace CFBundleVersion -string 8 "$candidate_app/Contents/Info.plist"
/usr/bin/codesign --force --deep --sign - \
    --entitlements "$TEST_ROOT/candidate-entitlements.plist" \
    "$candidate_app" >/dev/null
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$candidate_app" "$candidate_archive"
(
    cd "$(dirname "$candidate_archive")"
    /usr/bin/shasum -a 256 "$(basename "$candidate_archive")" \
        >"$(basename "$candidate_archive").sha256"
)
expect_success \
    "candidate verifier accepts exact commit-scoped internal name" \
    "$REPO_ROOT/scripts/verify-release-qa-package.sh" \
    --candidate-name rc.0123456789ab \
    "$candidate_archive"
expect_failure_containing \
    "candidate archive cannot pass formal update mode" \
    "Developer ID Application signature is required" \
    "$REPO_ROOT/scripts/verify-release-qa-package.sh" \
    --formal-update \
    "$candidate_archive"

echo "# Sparkle Release Artifact Tooling Self-Test"
echo
echo "| Field | Value |"
echo "|---|---|"
echo "| Unsigned fixture | \`expected failure\` |"
echo "| Isolated signed-shape fixture | \`expected pass; not a formal EdDSA release\` |"
echo "| Appcast generation fixture | \`expected verified copy\` |"
echo "| Formal unsigned app fixture | \`expected failure\` |"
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
