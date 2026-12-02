#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EXPECTED_BUNDLE_ID="com.peibin.MacPasteHistory"
EXPECTED_VERSION="1.1.2"
EXPECTED_BUILD="11"

app_path=""
output_path=""
allow_adhoc=0
stage_dir=""
published_files=()

usage() {
    cat <<'EOF'
Usage: scripts/build-release-dmg.sh \
  [--allow-adhoc] \
  --app /absolute/path/to/粘易.app \
  --output /absolute/path/to/MacPasteHistory-1.1.2-11-rc.<sha>.dmg

Build and verify an immutable V1.1 DMG. The app and output parent must be
physical paths. Neither the DMG nor its adjacent checksum may already exist.
Final MacPasteHistory-1.1.2-11.dmg output requires --formal verification by
default unless an explicit --allow-adhoc release waiver is supplied.
EOF
}

fail() {
    echo "$1" >&2
    exit 1
}

require_command() {
    command -v "$1" >/dev/null 2>&1 || fail "Missing required command: $1"
}

canonical_existing_path() {
    /usr/bin/python3 - "$1" <<'PY'
import os
import sys
print(os.path.realpath(sys.argv[1]))
PY
}

path_is_within() {
    /usr/bin/python3 - "$1" "$2" <<'PY'
import os
import sys
parent, child = map(os.path.realpath, sys.argv[1:])
try:
    raise SystemExit(0 if os.path.commonpath([parent, child]) == parent else 1)
except ValueError:
    raise SystemExit(1)
PY
}

plist_value() {
    /usr/libexec/PlistBuddy -c "Print :$2" "$1" 2>/dev/null || printf 'unknown'
}

cleanup_stage() {
    if [[ -n "$stage_dir" && -d "$stage_dir" ]]; then
        case "$stage_dir" in
            "$(dirname "$output_path")"/.macpastehistory-dmg-stage.*) rm -rf "$stage_dir" ;;
            *) echo "Refusing to remove unexpected DMG staging directory: $stage_dir" >&2 ;;
        esac
    fi
}

rollback_published() {
    local path
    for path in "${published_files[@]-}"; do
        rm -f "$path"
    done
    published_files=()
}

publish_no_clobber() {
    local source_path="$1"
    local destination_path="$2"
    if ! ln "$source_path" "$destination_path"; then
        echo "Refusing to overwrite existing DMG artifact: $destination_path" >&2
        return 1
    fi
    published_files+=("$destination_path")
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --app)
            [[ $# -ge 2 ]] || { echo "--app requires a path" >&2; exit 2; }
            app_path="$2"
            shift
            ;;
        --output)
            [[ $# -ge 2 ]] || { echo "--output requires a path" >&2; exit 2; }
            output_path="$2"
            shift
            ;;
        --allow-adhoc)
            allow_adhoc=1
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
    shift
done

[[ -n "$app_path" && -n "$output_path" ]] || { usage >&2; exit 2; }
[[ "$app_path" = /* && "$output_path" = /* ]] \
    || fail "--app and --output must be absolute paths"

for command_name in codesign ditto find hdiutil lipo ln mktemp plutil python3 shasum; do
    require_command "$command_name"
done

[[ -d "$app_path" && ! -L "$app_path" ]] \
    || fail "DMG source app must be a physical directory, not a symbolic link"
output_parent="$(dirname "$output_path")"
[[ -d "$output_parent" && ! -L "$output_parent" ]] \
    || fail "DMG output parent must be an existing physical directory"
[[ "$(basename "$output_path")" == *.dmg ]] || fail "DMG output must end in .dmg"
[[ ! -e "$output_path" && ! -L "$output_path" ]] \
    || fail "Refusing to overwrite existing DMG: $output_path"
[[ ! -e "$output_path.sha256" && ! -L "$output_path.sha256" ]] \
    || fail "Refusing to overwrite existing DMG checksum: $output_path.sha256"

app_path="$(canonical_existing_path "$app_path")"
output_parent="$(canonical_existing_path "$output_parent")"
output_path="$output_parent/$(basename "$output_path")"
[[ "$(basename "$app_path")" == "粘易.app" ]] || fail "DMG source app must be named 粘易.app"
if path_is_within "$app_path" "$output_parent"; then
    fail "DMG output parent must not be the source app or inside it"
fi

info_plist="$app_path/Contents/Info.plist"
executable_path="$app_path/Contents/MacOS/粘易"
[[ -f "$info_plist" && ! -L "$info_plist" && -f "$executable_path" && -x "$executable_path" ]] \
    || fail "DMG source app is missing a physical Info.plist or executable"
version="$(plist_value "$info_plist" CFBundleShortVersionString)"
build="$(plist_value "$info_plist" CFBundleVersion)"
bundle_id="$(plist_value "$info_plist" CFBundleIdentifier)"
[[ "$version" == "$EXPECTED_VERSION" && "$build" == "$EXPECTED_BUILD" \
    && "$bundle_id" == "$EXPECTED_BUNDLE_ID" ]] \
    || fail "DMG source app must identify as $EXPECTED_BUNDLE_ID $EXPECTED_VERSION ($EXPECTED_BUILD)"
architectures="$(/usr/bin/lipo -archs "$executable_path" 2>/dev/null || true)"
[[ " $architectures " == *" x86_64 "* && " $architectures " == *" arm64"* ]] \
    || fail "DMG source executable must be universal (x86_64 and arm64)"
/usr/bin/codesign --verify --deep --strict "$app_path" >/dev/null \
    || fail "DMG source app failed strict code-signature verification"

entitlements_path="$(mktemp "${TMPDIR:-/tmp}/macpastehistory-dmg-entitlements.XXXXXX")"
trap 'rm -f "$entitlements_path"; rollback_published; cleanup_stage' EXIT
/usr/bin/codesign -d --entitlements :- "$app_path" >"$entitlements_path" 2>/dev/null || true
[[ "$(/usr/bin/plutil -type 'com\.apple\.security\.app-sandbox' "$entitlements_path" 2>/dev/null || true)" == "bool" \
    && "$(/usr/bin/plutil -extract 'com\.apple\.security\.app-sandbox' raw -o - "$entitlements_path" 2>/dev/null || true)" == "true" ]] \
    || fail "DMG source App Sandbox entitlement must be boolean true"

source_digest="$("$REPO_ROOT/scripts/release-candidate-app-tree-digest.py" "$app_path")"
stage_dir="$(mktemp -d "$output_parent/.macpastehistory-dmg-stage.XXXXXX")"
payload_dir="$stage_dir/payload"
staged_dmg="$stage_dir/$(basename "$output_path")"
staged_checksum="$staged_dmg.sha256"
mkdir "$payload_dir"
/usr/bin/ditto "$app_path" "$payload_dir/粘易.app"
ln -s /Applications "$payload_dir/Applications"
staged_digest="$("$REPO_ROOT/scripts/release-candidate-app-tree-digest.py" "$payload_dir/粘易.app")"
[[ "$staged_digest" == "$source_digest" ]] || fail "Staged DMG app digest does not match source app"

/usr/bin/hdiutil create -quiet -fs HFS+ -format UDZO -srcfolder "$payload_dir" "$staged_dmg"
staged_dmg_digest="$(/usr/bin/shasum -a 256 "$staged_dmg" | awk '{print $1}')"
printf '%s  %s\n' "$staged_dmg_digest" "$(basename "$staged_dmg")" >"$staged_checksum"
"$REPO_ROOT/scripts/verify-exact-sha256-file.py" "$staged_dmg" "$staged_checksum" >/dev/null

output_name="$(basename "$output_path")"
if [[ "$output_name" =~ ^MacPasteHistory-1\.1\.2-11-(rc\.([0-9a-f]{12}))\.dmg$ ]]; then
    [[ "$allow_adhoc" -eq 0 ]] || fail "--allow-adhoc is only valid for final MacPasteHistory-1.1.2-11.dmg output"
    candidate_name="${BASH_REMATCH[1]}"
    expected_commit="${BASH_REMATCH[2]}"
    "$REPO_ROOT/scripts/verify-release-dmg.sh" \
        --candidate-name "$candidate_name" \
        --expected-commit "$expected_commit" \
        --expected-app-digest "$source_digest" \
        "$staged_dmg" >/dev/null
elif [[ "$output_name" == "MacPasteHistory-1.1.2-11.dmg" ]]; then
    if [[ "$allow_adhoc" -eq 1 ]]; then
        "$REPO_ROOT/scripts/verify-release-dmg.sh" \
            --allow-adhoc \
            --expected-app-digest "$source_digest" \
            "$staged_dmg" >/dev/null
    else
        "$REPO_ROOT/scripts/verify-release-dmg.sh" --formal "$staged_dmg" >/dev/null
    fi
else
    fail "DMG output name must be a V1.1 commit-scoped candidate or final artifact name"
fi

publish_no_clobber "$staged_dmg" "$output_path"
publish_no_clobber "$staged_checksum" "$output_path.sha256"
published_files=()
rm -f "$entitlements_path" "$staged_dmg" "$staged_checksum"
rm -rf "$payload_dir"
rmdir "$stage_dir"
stage_dir=""

echo "Verified DMG created: $output_path"
echo "App tree SHA-256: $source_digest"
