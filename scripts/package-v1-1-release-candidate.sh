#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EXPECTED_BUNDLE_ID="com.peibin.MacPasteHistory"
EXPECTED_VERSION="1.1.0"
EXPECTED_BUILD="8"

app_path=""
output_dir=""
release_notes=""
stage_dir=""
published_files=()

usage() {
    cat <<'EOF'
Usage: scripts/package-v1-1-release-candidate.sh \
  --app /absolute/path/to/粘易.app \
  --output-dir /absolute/path/to/empty-rc-directory \
  --release-notes /absolute/path/to/V1.1-release-notes.md

Package an immutable, internal-only V1.1 release candidate. The source
worktree must be clean on release/v1.1; the output directory must already
exist and be empty. Existing artifacts are never overwritten.
EOF
}

require_command() {
    local command_name="$1"
    command -v "$command_name" >/dev/null 2>&1 || {
        echo "Missing required command: $command_name" >&2
        exit 1
    }
}

canonical_path() {
    /usr/bin/python3 - "$1" <<'PY'
import os
import sys
print(os.path.realpath(sys.argv[1]))
PY
}

plist_value() {
    /usr/libexec/PlistBuddy -c "Print :$2" "$1" 2>/dev/null || printf 'unknown'
}

executable_architectures() {
    lipo -info "$1" 2>/dev/null | sed 's/^.*are: //; s/^.*architecture: //' | xargs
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

cleanup_stage() {
    if [[ -n "$stage_dir" && -d "$stage_dir" ]]; then
        case "$stage_dir" in
            "$output_dir"/.v1-1-rc-stage.*) rm -rf "$stage_dir" ;;
            *) echo "Refusing to remove unexpected staging directory: $stage_dir" >&2 ;;
        esac
    fi
}

rollback_published_files() {
    local published_file
    for published_file in "${published_files[@]-}"; do
        rm -f "$published_file"
    done
    published_files=()
}

test_hook() {
    local hook_name="$1"
    local archive_target="$2"

    [[ "${MACPASTE_HISTORY_RC_TEST_MODE:-}" == "1" ]] || return 0
    case "${MACPASTE_HISTORY_RC_TEST_HOOK:-}" in
        collision-before-publish)
            [[ "$hook_name" == "before-publish" ]] || return 0
            printf '%s\n' 'test collision sentinel' >"$archive_target"
            ;;
        fail-after-first-publish)
            [[ "$hook_name" == "after-first-publish" ]] || return 0
            return 1
            ;;
        "") ;;
        *)
            echo "Unsupported release-candidate test hook" >&2
            return 1
            ;;
    esac
}

publish_no_clobber() {
    local source_path="$1"
    local target_path="$2"

    if ! ln "$source_path" "$target_path"; then
        echo "Refusing to overwrite existing release candidate artifact: $target_path" >&2
        return 1
    fi
    published_files+=("$target_path")
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --app)
            [[ $# -ge 2 ]] || { echo "--app requires a path" >&2; exit 2; }
            app_path="$2"
            shift
            ;;
        --output-dir)
            [[ $# -ge 2 ]] || { echo "--output-dir requires a path" >&2; exit 2; }
            output_dir="$2"
            shift
            ;;
        --release-notes)
            [[ $# -ge 2 ]] || { echo "--release-notes requires a path" >&2; exit 2; }
            release_notes="$2"
            shift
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

[[ -n "$app_path" && -n "$output_dir" && -n "$release_notes" ]] || {
    usage >&2
    exit 2
}
[[ "$app_path" = /* && "$output_dir" = /* && "$release_notes" = /* ]] || {
    echo "--app, --output-dir, and --release-notes must be absolute paths" >&2
    exit 2
}

for command_name in codesign cp ditto find git lipo ln mktemp plutil python3 shasum; do
    require_command "$command_name"
done

cd "$REPO_ROOT"
[[ "$(git branch --show-current)" == "release/v1.1" ]] || {
    echo "Release candidate packaging requires the release/v1.1 branch" >&2
    exit 1
}
[[ -z "$(git status --porcelain)" ]] || {
    echo "Release candidate packaging requires a clean source worktree" >&2
    exit 1
}

[[ -d "$app_path" && ! -L "$app_path" ]] || {
    echo "Release candidate app must be a physical directory, not a symbolic link" >&2
    exit 1
}
[[ -d "$output_dir" && ! -L "$output_dir" ]] || {
    echo "Release candidate output directory must be an existing physical directory" >&2
    exit 1
}
[[ -f "$release_notes" && ! -L "$release_notes" && -s "$release_notes" ]] || {
    echo "Release candidate release notes must be a physical, non-empty file" >&2
    exit 1
}

app_path="$(canonical_path "$app_path")"
output_dir="$(canonical_path "$output_dir")"
release_notes="$(canonical_path "$release_notes")"
[[ "$(basename "$app_path")" == "粘易.app" ]] || {
    echo "Release candidate app must be named 粘易.app" >&2
    exit 1
}
if path_is_within "$app_path" "$output_dir"; then
    echo "Release candidate output directory must not be the app bundle or inside it" >&2
    exit 1
fi
if path_is_within "$output_dir" "$app_path"; then
    echo "Release candidate app must not be inside the output directory" >&2
    exit 1
fi
[[ -z "$(find "$output_dir" -mindepth 1 -maxdepth 1 -print -quit)" ]] || {
    echo "Release candidate output directory must be empty" >&2
    exit 1
}

info_plist="$app_path/Contents/Info.plist"
executable_path="$app_path/Contents/MacOS/粘易"
[[ -f "$info_plist" && -x "$executable_path" ]] || {
    echo "Release candidate app is missing Info.plist or executable" >&2
    exit 1
}
version="$(plist_value "$info_plist" CFBundleShortVersionString)"
build_number="$(plist_value "$info_plist" CFBundleVersion)"
bundle_id="$(plist_value "$info_plist" CFBundleIdentifier)"
[[ "$version" == "$EXPECTED_VERSION" && "$build_number" == "$EXPECTED_BUILD" && "$bundle_id" == "$EXPECTED_BUNDLE_ID" ]] || {
    echo "Release candidate app must identify as $EXPECTED_BUNDLE_ID $EXPECTED_VERSION ($EXPECTED_BUILD)" >&2
    exit 1
}
architectures="$(executable_architectures "$executable_path")"
[[ "$architectures" == *x86_64* && "$architectures" == *arm64* ]] || {
    echo "Release candidate app executable must be universal (x86_64 and arm64)" >&2
    exit 1
}
codesign --verify --deep --strict "$app_path" >/dev/null

commit="$(git rev-parse HEAD)"
short_sha="$(git rev-parse --short=12 HEAD)"
candidate_name="rc.$short_sha"
archive_name="MacPasteHistory-$version-$build_number-$candidate_name.zip"
checksum_name="$archive_name.sha256"
dmg_name="MacPasteHistory-$version-$build_number-$candidate_name.dmg"
dmg_checksum_name="$dmg_name.sha256"
notes_name="MacPasteHistory-$version-$build_number-$candidate_name-release-notes.md"
manifest_name="release-candidate-manifest.md"
for output_name in \
    "$archive_name" "$checksum_name" "$dmg_name" "$dmg_checksum_name" \
    "$notes_name" "$manifest_name"; do
    [[ ! -e "$output_dir/$output_name" ]] || {
        echo "Refusing to overwrite existing release candidate artifact: $output_dir/$output_name" >&2
        exit 1
    }
done

stage_dir="$(mktemp -d "$output_dir/.v1-1-rc-stage.XXXXXX")"
trap 'rollback_published_files; cleanup_stage' EXIT
archive_path="$stage_dir/$archive_name"
checksum_path="$stage_dir/$checksum_name"
notes_path="$stage_dir/$notes_name"
manifest_path="$stage_dir/$manifest_name"
dmg_path="$stage_dir/$dmg_name"
dmg_checksum_path="$stage_dir/$dmg_checksum_name"

ditto -c -k --sequesterRsrc --keepParent "$app_path" "$archive_path"
(
    cd "$stage_dir"
    shasum -a 256 "$archive_name" >"$checksum_name"
)
cp "$release_notes" "$notes_path"
archive_extract_dir="$stage_dir/archive-extract"
mkdir "$archive_extract_dir"
ditto -x -k "$archive_path" "$archive_extract_dir"
archived_app="$archive_extract_dir/粘易.app"
[[ -d "$archived_app" && ! -L "$archived_app" ]] || {
    echo "Staged candidate archive does not contain one physical 粘易.app" >&2
    exit 1
}
app_checksum="$("$REPO_ROOT/scripts/release-candidate-app-tree-digest.py" "$archived_app")"
source_app_checksum="$("$REPO_ROOT/scripts/release-candidate-app-tree-digest.py" "$app_path")"
[[ "$app_checksum" == "$source_app_checksum" ]] || {
    echo "Staged candidate archive app digest does not match the source app" >&2
    exit 1
}
entitlements_checksum="$(codesign -d --entitlements :- "$app_path" 2>/dev/null | shasum -a 256 | awk '{print $1}')"
archived_entitlements_checksum="$(codesign -d --entitlements :- "$archived_app" 2>/dev/null | shasum -a 256 | awk '{print $1}')"
[[ "$entitlements_checksum" =~ ^[0-9a-f]{64}$ \
    && "$entitlements_checksum" != "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855" \
    && "$entitlements_checksum" == "$archived_entitlements_checksum" ]] || {
    echo "Candidate app entitlements are missing or differ between source and archive" >&2
    exit 1
}
"$REPO_ROOT/scripts/build-release-dmg.sh" --app "$app_path" --output "$dmg_path" >/dev/null
"$REPO_ROOT/scripts/verify-release-dmg.sh" \
    --candidate-name "$candidate_name" \
    --expected-commit "$commit" \
    --expected-app-digest "$source_app_checksum" \
    "$dmg_path" >/dev/null
archive_checksum="$(shasum -a 256 "$archive_path" | awk '{print $1}')"
dmg_checksum="$(shasum -a 256 "$dmg_path" | awk '{print $1}')"
codesign_output="$(codesign -dvvv "$app_path" 2>&1 || true)"
signature="$(printf '%s\n' "$codesign_output" | awk -F= '/^Signature=/ {print $2; exit}')"
authority="$(printf '%s\n' "$codesign_output" | awk -F= '/^Authority=/ {print $2; exit}')"
team_id="$(printf '%s\n' "$codesign_output" | awk -F= '/^TeamIdentifier=/ {print $2; exit}')"
[[ -n "$signature" ]] || signature="unknown"
[[ -n "$authority" ]] || authority="not available"
[[ -n "$team_id" ]] || team_id="not set"
if [[ "$signature" == "adhoc" || "$authority" != "Developer ID Application:"* || "$team_id" == "not set" ]]; then
    notarization="Not checked; non-distributable internal RC (ad-hoc or non-Developer ID signature)"
else
    notarization="Not checked; internal RC only"
fi

{
    printf '%s\n\n' '# V1.1 Release Candidate'
    printf '%s\n' '| Field | Value |'
    printf '%s\n' '|---|---|'
    printf '| Git commit | `%s` |\n' "$commit"
    printf '| Candidate name | `%s` |\n' "$candidate_name"
    printf '| Version / build | `%s (%s)` |\n' "$version" "$build_number"
    printf '| Bundle identifier | `%s` |\n' "$bundle_id"
    printf '| Source app | `%s` |\n' "$app_path"
    printf '| Zip | `%s` |\n' "$archive_name"
    printf '| SHA-256 file | `%s` |\n' "$checksum_name"
    printf '| DMG | `%s` |\n' "$dmg_name"
    printf '| DMG SHA-256 file | `%s` |\n' "$dmg_checksum_name"
    printf '| Release notes | `%s` |\n' "$notes_name"
    printf '| App SHA-256 | `%s` |\n' "$app_checksum"
    printf '| Source app SHA-256 | `%s` |\n' "$source_app_checksum"
    printf '| Archive SHA-256 | `%s` |\n' "$archive_checksum"
    printf '| DMG SHA-256 | `%s` |\n' "$dmg_checksum"
    printf '| DMG app SHA-256 | `%s` |\n' "$source_app_checksum"
    printf '| Architectures | `%s` |\n' "$architectures"
    printf '| Entitlements SHA-256 | `%s` |\n' "$entitlements_checksum"
    printf '| Signature | `%s` |\n' "$signature"
    printf '| Authority | `%s` |\n' "$authority"
    printf '| Team ID | `%s` |\n' "$team_id"
    printf '| Notarization | `%s` |\n' "$notarization"
    printf '%s\n' '| Distribution status | `Internal RC only` |'
    printf '| Packaging command | `scripts/package-v1-1-release-candidate.sh --app %s --output-dir %s --release-notes %s` |\n' "$app_path" "$output_dir" "$release_notes"
} >"$manifest_path"

"$REPO_ROOT/scripts/verify-release-qa-package.sh" --candidate-name "$candidate_name" "$archive_path" >/dev/null
"$REPO_ROOT/scripts/verify-release-qa-manifest.sh" \
    --candidate-name "$candidate_name" \
    --expected-commit "$commit" \
    "$manifest_path"

test_hook before-publish "$output_dir/$archive_name"
publish_no_clobber "$archive_path" "$output_dir/$archive_name"
if ! test_hook after-first-publish "$output_dir/$archive_name"; then
    echo "Release candidate test hook interrupted publication" >&2
    exit 1
fi
publish_no_clobber "$checksum_path" "$output_dir/$checksum_name"
publish_no_clobber "$dmg_path" "$output_dir/$dmg_name"
publish_no_clobber "$dmg_checksum_path" "$output_dir/$dmg_checksum_name"
publish_no_clobber "$notes_path" "$output_dir/$notes_name"
publish_no_clobber "$manifest_path" "$output_dir/$manifest_name"
published_files=()
rm -rf "$archive_extract_dir"
rm -f \
    "$archive_path" "$checksum_path" "$dmg_path" "$dmg_checksum_path" \
    "$notes_path" "$manifest_path"
rmdir "$stage_dir"
stage_dir=""

echo "Internal V1.1 release candidate artifacts created:"
echo "  Archive: $output_dir/$archive_name"
echo "  DMG: $output_dir/$dmg_name"
echo "  Manifest: $output_dir/$manifest_name"
echo "  Distribution status: Internal RC only"
