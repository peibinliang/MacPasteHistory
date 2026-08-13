#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EXPECTED_BUNDLE_ID="com.peibin.MacPasteHistory"
EXPECTED_VERSION="1.1.0"
EXPECTED_BUILD="8"

dmg_path=""
candidate_name=""
expected_commit=""
expected_app_digest=""
formal=0
mount_dir=""
attached_devices=()
attach_plist=""
entitlements_path=""

usage() {
    cat <<'EOF'
Usage:
  scripts/verify-release-dmg.sh --candidate-name rc.<sha> \
    --expected-commit <sha> --expected-app-digest <sha256> <candidate.dmg>
  scripts/verify-release-dmg.sh --formal <final.dmg>

Candidate mode proves commit-scoped naming and app-tree identity but remains
Internal RC only. Formal mode requires Developer ID Application signing and
notarized Gatekeeper acceptance.
EOF
}

fail() {
    echo "$1" >&2
    exit 1
}

require_command() {
    command -v "$1" >/dev/null 2>&1 || fail "Missing required command: $1"
}

cleanup() {
    local device
    for device in "${attached_devices[@]-}"; do
        [[ -n "$device" ]] || continue
        /usr/bin/hdiutil detach "$device" >/dev/null 2>&1 \
            || /usr/bin/hdiutil detach "$device" -force >/dev/null 2>&1 \
            || echo "Failed to detach verified DMG device: $device" >&2
    done
    attached_devices=()
    if [[ -n "$mount_dir" && -d "$mount_dir" ]]; then
        case "$mount_dir" in
            "${TMPDIR:-/tmp}"/macpastehistory-dmg-mount.*) rmdir "$mount_dir" 2>/dev/null || true ;;
            *) echo "Refusing to remove unexpected DMG mount directory: $mount_dir" >&2 ;;
        esac
    fi
    [[ -z "$attach_plist" ]] || rm -f "$attach_plist"
    [[ -z "$entitlements_path" ]] || rm -f "$entitlements_path"
}
trap cleanup EXIT

while [[ $# -gt 0 ]]; do
    case "$1" in
        --candidate-name)
            [[ $# -ge 2 ]] || { echo "--candidate-name requires a value" >&2; exit 2; }
            candidate_name="$2"
            shift
            ;;
        --expected-commit)
            [[ $# -ge 2 ]] || { echo "--expected-commit requires a value" >&2; exit 2; }
            expected_commit="$2"
            shift
            ;;
        --expected-app-digest)
            [[ $# -ge 2 ]] || { echo "--expected-app-digest requires a value" >&2; exit 2; }
            expected_app_digest="$2"
            shift
            ;;
        --formal)
            formal=1
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        -*)
            echo "Unknown option: $1" >&2
            usage >&2
            exit 2
            ;;
        *)
            [[ -z "$dmg_path" ]] || { echo "Only one DMG may be provided" >&2; exit 2; }
            dmg_path="$1"
            ;;
    esac
    shift
done

[[ -n "$dmg_path" ]] || { usage >&2; exit 2; }
[[ "$dmg_path" = /* ]] || fail "DMG path must be absolute"
if [[ "$formal" -eq 1 ]]; then
    [[ -z "$candidate_name" && -z "$expected_commit" && -z "$expected_app_digest" ]] \
        || fail "Formal mode cannot be combined with candidate arguments"
else
    [[ "$candidate_name" =~ ^rc\.([0-9a-f]{12})$ ]] \
        || fail "Candidate name must be rc.<12 lowercase hexadecimal characters>"
    candidate_short_sha="${BASH_REMATCH[1]}"
    [[ "$expected_commit" =~ ^[0-9a-f]{12,40}$ && "${expected_commit:0:12}" == "$candidate_short_sha" ]] \
        || fail "Expected commit does not match the candidate name"
    [[ "$expected_app_digest" =~ ^[0-9a-f]{64}$ ]] \
        || fail "Expected app digest must be a lowercase SHA-256 digest"
fi

for command_name in codesign find hdiutil lipo mktemp plutil python3 shasum spctl; do
    require_command "$command_name"
done

[[ -f "$dmg_path" && ! -L "$dmg_path" ]] || fail "DMG must be a physical regular file"
dmg_path="$(cd "$(dirname "$dmg_path")" && pwd)/$(basename "$dmg_path")"
checksum_path="$dmg_path.sha256"
[[ -f "$checksum_path" && ! -L "$checksum_path" && -s "$checksum_path" ]] \
    || fail "Adjacent physical DMG checksum is required"
checksum_lines="$(awk 'NF {count++} END {print count + 0}' "$checksum_path")"
checksum_name="$(awk 'NF {$1=""; sub(/^[ *]+/, ""); print; exit}' "$checksum_path")"
[[ "$checksum_lines" == "1" && "$checksum_name" == "$(basename "$dmg_path")" ]] \
    || fail "DMG checksum must contain exactly the adjacent DMG filename"
(
    cd "$(dirname "$dmg_path")"
    /usr/bin/shasum -a 256 -c "$(basename "$checksum_path")" >/dev/null
) || fail "DMG checksum verification failed"

if [[ "$formal" -eq 1 ]]; then
    [[ "$(basename "$dmg_path")" == "MacPasteHistory-$EXPECTED_VERSION-$EXPECTED_BUILD.dmg" ]] \
        || fail "Formal DMG filename does not match $EXPECTED_VERSION ($EXPECTED_BUILD)"
else
    [[ "$(basename "$dmg_path")" == "MacPasteHistory-$EXPECTED_VERSION-$EXPECTED_BUILD-$candidate_name.dmg" ]] \
        || fail "Candidate DMG filename does not match version, build, and commit"
fi

mount_dir="$(mktemp -d "${TMPDIR:-/tmp}/macpastehistory-dmg-mount.XXXXXX")"
attach_plist="$(mktemp "${TMPDIR:-/tmp}/macpastehistory-dmg-attach.XXXXXX")"
hdiutil_command="/usr/bin/hdiutil"
if [[ "${MACPASTE_HISTORY_DMG_TEST_MODE:-}" == "1" \
    && -n "${MACPASTE_HISTORY_HDIUTIL:-}" ]]; then
    hdiutil_command="$MACPASTE_HISTORY_HDIUTIL"
fi
"$hdiutil_command" attach -readonly -nobrowse -mountpoint "$mount_dir" -plist "$dmg_path" >"$attach_plist"

while IFS= read -r device; do
    [[ -n "$device" ]] && attached_devices+=("$device")
done < <(/usr/bin/python3 - "$attach_plist" <<'PY'
import re
import sys

payload = open(sys.argv[1], "rb").read()
devices = sorted(set(match.decode("ascii") for match in re.findall(rb"/dev/disk[0-9]+(?:s[0-9]+)*", payload)))
for device in devices:
    print(device)
PY
)
[[ "${#attached_devices[@]}" -gt 0 ]] \
    || fail "hdiutil attach succeeded but returned no safely recoverable device identifiers"

mounted_entity_output="$(/usr/bin/python3 - "$attach_plist" <<'PY'
import plistlib
import re
import sys

with open(sys.argv[1], "rb") as source:
    data = plistlib.load(source)
entities = data.get("system-entities", [])
if not isinstance(entities, list) or not all(isinstance(entity, dict) for entity in entities):
    raise SystemExit(1)
matching = [
    (entity.get("dev-entry", ""), entity.get("mount-point", ""))
    for entity in entities
    if entity.get("mount-point")
]
if len(matching) != 1:
    raise SystemExit(1)
device, mountpoint = matching[0]
if not isinstance(device, str) or not re.fullmatch(r"/dev/disk[0-9]+(?:s[0-9]+)*", device):
    raise SystemExit(1)
if not isinstance(mountpoint, str) or not mountpoint.startswith("/"):
    raise SystemExit(1)
print(device)
print(mountpoint)
PY
)" || fail "Could not parse one valid mounted entity from hdiutil plist output"
mounted_entity=()
while IFS= read -r value; do
    mounted_entity+=("$value")
done <<<"$mounted_entity_output"
[[ "${#mounted_entity[@]}" -eq 2 ]] \
    || fail "Could not parse one valid mounted entity from hdiutil plist output"
attached_device="${mounted_entity[0]}"
mounted_path="${mounted_entity[1]}"
device_is_recoverable=0
for device in "${attached_devices[@]}"; do
    [[ "$device" == "$attached_device" ]] && device_is_recoverable=1
done
[[ "$device_is_recoverable" -eq 1 ]] \
    || fail "Mounted device is not present in the recoverable hdiutil device set"
[[ "$(cd "$mounted_path" && pwd -P)" == "$(cd "$mount_dir" && pwd -P)" ]] \
    || fail "hdiutil mounted the DMG at an unexpected path"

root_entries=()
while IFS= read -r -d '' entry; do
    root_entries+=("$entry")
done < <(/usr/bin/find "$mount_dir" -mindepth 1 -maxdepth 1 -print0)
[[ "${#root_entries[@]}" -ge 1 && "${#root_entries[@]}" -le 2 ]] \
    || fail "DMG root must contain only 粘易.app and optional Applications symlink"

app_path="$mount_dir/粘易.app"
applications_link="$mount_dir/Applications"
[[ -d "$app_path" && ! -L "$app_path" ]] || fail "DMG must contain one physical 粘易.app"
for entry in "${root_entries[@]}"; do
    case "$(basename "$entry")" in
        粘易.app) [[ "$entry" -ef "$app_path" ]] || fail "DMG contains an ambiguous application entry" ;;
        Applications)
            [[ -L "$applications_link" && "$(readlink "$applications_link")" == "/Applications" ]] \
                || fail "Applications entry must be a symlink to /Applications"
            ;;
        *) fail "DMG contains an unexpected root entry: $(basename "$entry")" ;;
    esac
done

info_plist="$app_path/Contents/Info.plist"
executable_path="$app_path/Contents/MacOS/粘易"
[[ -f "$info_plist" && ! -L "$info_plist" && -f "$executable_path" && -x "$executable_path" ]] \
    || fail "DMG application is missing a physical Info.plist or executable"
bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$info_plist" 2>/dev/null || true)"
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$info_plist" 2>/dev/null || true)"
build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$info_plist" 2>/dev/null || true)"
[[ "$bundle_id" == "$EXPECTED_BUNDLE_ID" ]] || fail "DMG app bundle identifier mismatch"
[[ "$version" == "$EXPECTED_VERSION" && "$build" == "$EXPECTED_BUILD" ]] \
    || fail "DMG app version/build mismatch"

architectures="$(/usr/bin/lipo -archs "$executable_path" 2>/dev/null || true)"
[[ " $architectures " == *" x86_64 "* && " $architectures " == *" arm64"* ]] \
    || fail "DMG app executable must be universal (x86_64 and arm64)"
/usr/bin/codesign --verify --deep --strict "$app_path" >/dev/null 2>&1 \
    || fail "DMG app failed strict code-signature verification"

entitlements_path="$(mktemp "${TMPDIR:-/tmp}/macpastehistory-dmg-entitlements.XXXXXX")"
/usr/bin/codesign -d --entitlements :- "$app_path" >"$entitlements_path" 2>/dev/null || true
[[ "$(/usr/bin/plutil -type 'com\.apple\.security\.app-sandbox' "$entitlements_path" 2>/dev/null || true)" == "bool" \
    && "$(/usr/bin/plutil -extract 'com\.apple\.security\.app-sandbox' raw -o - "$entitlements_path" 2>/dev/null || true)" == "true" ]] \
    || fail "DMG app Sandbox entitlement must be boolean true"

app_digest="$("$REPO_ROOT/scripts/release-candidate-app-tree-digest.py" "$app_path")"
if [[ "$formal" -eq 0 ]]; then
    [[ "$app_digest" == "$expected_app_digest" ]] || fail "DMG app tree digest does not match expected app"
fi

codesign_output="$(/usr/bin/codesign -dvvv "$app_path" 2>&1 || true)"
signature="$(printf '%s\n' "$codesign_output" | awk -F= '/^Signature=/ {print $2; exit}')"
authority="$(printf '%s\n' "$codesign_output" | awk -F= '/^Authority=/ {print $2; exit}')"
team_id="$(printf '%s\n' "$codesign_output" | awk -F= '/^TeamIdentifier=/ {print $2; exit}')"
signature="${signature:-unknown}"
authority="${authority:-not available}"
team_id="${team_id:-not set}"
notarization="not checked; Internal RC only"
distribution_status="Internal RC only"

if [[ "$formal" -eq 1 ]]; then
    [[ "$signature" != "adhoc" && "$authority" == "Developer ID Application:"* && "$team_id" != "not set" ]] \
        || fail "Formal DMG requires a Developer ID Application signature"
    set +e
    spctl_output="$(/usr/sbin/spctl --assess --type execute --verbose=4 "$app_path" 2>&1)"
    spctl_status=$?
    set -e
    [[ "$spctl_status" -eq 0 && "$spctl_output" == *"source=Notarized Developer ID"* ]] \
        || fail "Formal DMG is not accepted as a notarized Developer ID application"
    notarization="accepted (Notarized Developer ID)"
    distribution_status="Formal distribution checks passed"
fi

verified_device="$attached_device"
if ! /usr/bin/hdiutil detach "$attached_device" >/dev/null 2>&1; then
    fail "Failed to detach verified DMG device: $attached_device"
fi
remaining_devices=()
for device in "${attached_devices[@]}"; do
    [[ "$device" != "$attached_device" ]] && remaining_devices+=("$device")
done
attached_devices=("${remaining_devices[@]-}")

echo "# Release DMG Verification"
echo
echo "| Field | Value |"
echo "|---|---|"
echo "| DMG | \`$dmg_path\` |"
echo "| Mounted device | \`$verified_device\` |"
echo "| Bundle identifier | \`$bundle_id\` |"
echo "| Version / build | \`$version ($build)\` |"
echo "| Architectures | \`$architectures\` |"
echo "| App tree SHA-256 | \`$app_digest\` |"
echo "| Signature | \`$signature\` |"
echo "| Authority | \`$authority\` |"
echo "| Team ID | \`$team_id\` |"
echo "| App Sandbox entitlement | \`boolean true\` |"
echo "| Notarization | \`$notarization\` |"
echo "| Distribution status | \`$distribution_status\` |"
