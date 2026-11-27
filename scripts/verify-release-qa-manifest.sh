#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
manifest_path=""
candidate_name=""
expected_commit=""
checksum_log=""
baseline_log=""
candidate_package_log=""
candidate_dmg_log=""
archive_extract_dir=""

cleanup_manifest_temporary_files() {
    rm -f \
        "${checksum_log:-}" \
        "${baseline_log:-}" \
        "${candidate_package_log:-}" \
        "${candidate_dmg_log:-}"
    if [[ -n "$archive_extract_dir" && -d "$archive_extract_dir" ]]; then
        case "$archive_extract_dir" in
            "${TMPDIR:-/tmp}"/macpastehistory-candidate-manifest.*) rm -rf "$archive_extract_dir" ;;
            *) echo "Refusing to remove unexpected candidate manifest extraction directory" >&2 ;;
        esac
    fi
}
trap cleanup_manifest_temporary_files EXIT

required_fields=(
    "Git commit"
    "Version / build"
    "Source app"
    "Packaged app"
    "Zip"
    "SHA-256 file"
    "Architectures"
    "Signature"
    "Team identifier"
)

usage() {
    cat <<'EOF'
Usage: scripts/verify-release-qa-manifest.sh <manifest.md>

Verify that a Release QA package manifest contains package metadata, points to
existing package artifacts, has a valid SHA-256 file, and embeds a valid Release
QA baseline.

Options:
  --candidate-name NAME  Verify a commit-scoped internal RC manifest.
  --expected-commit SHA  Require this exact source commit (candidate mode).
  -h, --help  Show this help.
EOF
}

add_violation() {
    violations+=("$1")
}

table_value() {
    local file_path="$1"
    local field_name="$2"
    awk -F'|' -v field="$field_name" '
        function trim(value) {
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", value)
            gsub(/^`|`$/, "", value)
            return value
        }
        $2 {
            key = trim($2)
            if (key == field) {
                print trim($3)
                exit
            }
        }
    ' "$file_path"
}

resolve_path() {
    local raw_path="$1"
    local manifest_dir="$2"

    if [[ "$raw_path" = /* ]]; then
        printf "%s" "$raw_path"
    elif [[ -e "$REPO_ROOT/$raw_path" ]]; then
        printf "%s" "$REPO_ROOT/$raw_path"
    else
        printf "%s" "$manifest_dir/$raw_path"
    fi
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --candidate-name)
            if [[ $# -lt 2 ]]; then
                echo "--candidate-name requires a value" >&2
                exit 2
            fi
            candidate_name="$2"
            shift
            ;;
        --expected-commit)
            if [[ $# -lt 2 ]]; then
                echo "--expected-commit requires a value" >&2
                exit 2
            fi
            expected_commit="$2"
            shift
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
            if [[ -n "$manifest_path" ]]; then
                echo "Only one manifest may be provided" >&2
                exit 2
            fi
            manifest_path="$1"
            ;;
    esac
    shift
done

if [[ -z "$manifest_path" ]]; then
    usage >&2
    exit 2
fi

if [[ -n "$candidate_name" && ! "$candidate_name" =~ ^rc\.[0-9a-f]{12}$ ]]; then
    echo "Candidate name must be rc.<12 lowercase hexadecimal characters>" >&2
    exit 2
fi
if [[ -n "$expected_commit" && -z "$candidate_name" ]]; then
    echo "--expected-commit requires --candidate-name" >&2
    exit 2
fi

violations=()

if [[ ! -s "$manifest_path" ]]; then
    echo "# Release QA Manifest Verification"
    echo
    echo "Status: FAIL"
    echo
    echo "## Violations"
    echo
    echo "- Manifest file is missing or empty: $manifest_path"
    exit 1
fi

require_command() {
    local command_name="$1"
    if ! command -v "$command_name" >/dev/null 2>&1; then
        echo "Missing required command: $command_name" >&2
        exit 1
    fi
}

require_command awk
require_command grep
require_command mktemp
require_command shasum
require_command ditto
require_command python3
require_command rm
if [[ -n "$candidate_name" ]]; then
    require_command codesign
fi

checksum_log="$(mktemp "${TMPDIR:-/tmp}/macpastehistory-manifest-checksum.XXXXXX")"
baseline_log="$(mktemp "${TMPDIR:-/tmp}/macpastehistory-manifest-baseline.XXXXXX")"
candidate_package_log="$(mktemp "${TMPDIR:-/tmp}/macpastehistory-manifest-package.XXXXXX")"
candidate_dmg_log="$(mktemp "${TMPDIR:-/tmp}/macpastehistory-manifest-dmg.XXXXXX")"

manifest_dir="$(cd "$(dirname "$manifest_path")" && pwd)"

if [[ -n "$candidate_name" ]]; then
    required_fields=(
        "Git commit"
        "Candidate name"
        "Version / build"
        "Source app"
        "Zip"
        "SHA-256 file"
        "DMG"
        "DMG SHA-256 file"
        "App SHA-256"
        "Source app SHA-256"
        "Archive SHA-256"
        "DMG SHA-256"
        "DMG app SHA-256"
        "Architectures"
        "Entitlements SHA-256"
        "Signature"
        "Team ID"
        "Notarization"
        "Distribution status"
    )
fi

if [[ -n "$candidate_name" ]]; then
    if ! grep -qxF "# V1.1 Release Candidate" "$manifest_path"; then
        add_violation "Manifest header is missing: # V1.1 Release Candidate"
    fi
else
    if ! grep -qxF "# Release QA Package" "$manifest_path"; then
        add_violation "Manifest header is missing: # Release QA Package"
    fi
    if ! grep -qxF "## Baseline" "$manifest_path"; then
        add_violation "Manifest is missing embedded baseline section."
    fi
fi

for field in "${required_fields[@]}"; do
    value="$(table_value "$manifest_path" "$field")"
    if [[ -z "$value" ]]; then
        add_violation "Missing required field: $field"
    elif [[ "$value" =~ ^(unknown|TBD|TODO|PLACEHOLDER)$ ]]; then
        add_violation "Field contains placeholder value: $field=$value"
    fi
done

packaged_app="$(table_value "$manifest_path" "Packaged app")"
source_app="$(table_value "$manifest_path" "Source app")"
bundle_identifier="$(table_value "$manifest_path" "Bundle identifier")"
zip_path="$(table_value "$manifest_path" "Zip")"
checksum_path="$(table_value "$manifest_path" "SHA-256 file")"
dmg_path="$(table_value "$manifest_path" "DMG")"
dmg_checksum_path="$(table_value "$manifest_path" "DMG SHA-256 file")"
architectures="$(table_value "$manifest_path" "Architectures")"
version_build="$(table_value "$manifest_path" "Version / build")"

packaged_app_resolved=""
zip_resolved=""
checksum_resolved=""
dmg_resolved=""
dmg_checksum_resolved=""
if [[ -n "$packaged_app" ]]; then
    packaged_app_resolved="$(resolve_path "$packaged_app" "$manifest_dir")"
fi
if [[ -n "$candidate_name" ]]; then
    source_app_resolved="$(resolve_path "$source_app" "$manifest_dir")"
    [[ -d "$source_app_resolved" && ! -L "$source_app_resolved" ]] || add_violation "Source app does not exist or is not physical: $source_app"
fi
if [[ -n "$zip_path" ]]; then
    zip_resolved="$(resolve_path "$zip_path" "$manifest_dir")"
fi
if [[ -n "$checksum_path" ]]; then
    checksum_resolved="$(resolve_path "$checksum_path" "$manifest_dir")"
fi
if [[ -n "$dmg_path" ]]; then
    dmg_resolved="$(resolve_path "$dmg_path" "$manifest_dir")"
fi
if [[ -n "$dmg_checksum_path" ]]; then
    dmg_checksum_resolved="$(resolve_path "$dmg_checksum_path" "$manifest_dir")"
fi

if [[ -z "$candidate_name" ]]; then
    [[ -n "$packaged_app_resolved" && -d "$packaged_app_resolved" ]] || add_violation "Packaged app does not exist: $packaged_app"
fi
[[ -n "$zip_resolved" && -s "$zip_resolved" ]] || add_violation "Zip does not exist or is empty: $zip_path"
[[ -n "$checksum_resolved" && -s "$checksum_resolved" ]] || add_violation "SHA-256 file does not exist or is empty: $checksum_path"
if [[ -n "$candidate_name" ]]; then
    [[ -n "$dmg_resolved" && -s "$dmg_resolved" && ! -L "$dmg_resolved" ]] \
        || add_violation "DMG does not exist, is empty, or is not physical: $dmg_path"
    [[ -n "$dmg_checksum_resolved" && -s "$dmg_checksum_resolved" && ! -L "$dmg_checksum_resolved" ]] \
        || add_violation "DMG SHA-256 file does not exist, is empty, or is not physical: $dmg_checksum_path"
fi

if [[ -n "$checksum_resolved" && -s "$checksum_resolved" ]]; then
    checksum_dir="$(cd "$(dirname "$checksum_resolved")" && pwd)"
    checksum_file="$(basename "$checksum_resolved")"
    if ! (cd "$checksum_dir" && shasum -a 256 -c "$checksum_file" >"$checksum_log" 2>&1); then
        add_violation "Manifest SHA-256 verification failed."
    fi
fi

if [[ ! "$architectures" =~ arm64 ]]; then
    add_violation "Architectures should include arm64."
fi
if [[ ! "$version_build" =~ ^[0-9]+\.[0-9]+\.[0-9]+[[:space:]]\([0-9]+\)$ ]]; then
    add_violation "Version / build does not look like 'x.y.z (n)': $version_build"
fi

if [[ -n "$candidate_name" ]]; then
    manifest_candidate_name="$(table_value "$manifest_path" "Candidate name")"
    manifest_commit="$(table_value "$manifest_path" "Git commit")"
    app_checksum="$(table_value "$manifest_path" "App SHA-256")"
    source_app_checksum="$(table_value "$manifest_path" "Source app SHA-256")"
    archive_checksum="$(table_value "$manifest_path" "Archive SHA-256")"
    dmg_checksum="$(table_value "$manifest_path" "DMG SHA-256")"
    dmg_app_checksum="$(table_value "$manifest_path" "DMG app SHA-256")"
    entitlements_checksum="$(table_value "$manifest_path" "Entitlements SHA-256")"
    distribution_status="$(table_value "$manifest_path" "Distribution status")"
    manifest_version="${version_build%% *}"
    manifest_build="${version_build#*(}"
    manifest_build="${manifest_build%)}"
    [[ "$manifest_candidate_name" == "$candidate_name" ]] || add_violation "Candidate name does not match: $manifest_candidate_name"
    [[ -z "$expected_commit" || "$manifest_commit" == "$expected_commit" ]] || add_violation "Git commit does not match expected commit."
    [[ "$app_checksum" =~ ^[0-9a-f]{64}$ ]] || add_violation "App SHA-256 is not a SHA-256 digest."
    [[ "$source_app_checksum" =~ ^[0-9a-f]{64}$ ]] || add_violation "Source app SHA-256 is not a SHA-256 digest."
    [[ "$archive_checksum" =~ ^[0-9a-f]{64}$ ]] || add_violation "Archive SHA-256 is not a SHA-256 digest."
    [[ "$dmg_checksum" =~ ^[0-9a-f]{64}$ ]] || add_violation "DMG SHA-256 is not a SHA-256 digest."
    [[ "$dmg_app_checksum" =~ ^[0-9a-f]{64}$ ]] || add_violation "DMG app SHA-256 is not a SHA-256 digest."
    [[ "$entitlements_checksum" =~ ^[0-9a-f]{64}$ \
        && "$entitlements_checksum" != "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855" ]] \
        || add_violation "Entitlements SHA-256 is not a non-empty entitlement digest."
    [[ "$(shasum -a 256 "$zip_resolved" | awk '{print $1}')" == "$archive_checksum" ]] \
        || add_violation "Archive SHA-256 does not match the zip."
    expected_zip_checksum_name="$(basename "$zip_path").sha256"
    if [[ "$(basename "$checksum_path")" != "$expected_zip_checksum_name" \
        || "$(dirname "$checksum_resolved")" != "$(dirname "$zip_resolved")" ]]; then
        add_violation "SHA-256 file must be the adjacent <ZIP basename>.sha256 file."
    elif [[ -s "$checksum_resolved" ]]; then
        verified_zip_checksum="$("$REPO_ROOT/scripts/verify-exact-sha256-file.py" \
            "$zip_resolved" "$checksum_resolved" 2>/dev/null || true)"
        if [[ "$verified_zip_checksum" != "$archive_checksum" ]]; then
            add_violation "SHA-256 file bytes or digest do not match the canonical manifest contract."
        fi
    fi
    if [[ -s "$dmg_resolved" ]]; then
        [[ "$(shasum -a 256 "$dmg_resolved" | awk '{print $1}')" == "$dmg_checksum" ]] \
            || add_violation "DMG SHA-256 does not match the disk image."
    fi
    [[ "$dmg_app_checksum" == "$source_app_checksum" ]] \
        || add_violation "DMG app SHA-256 does not match source app SHA-256."
    expected_dmg_checksum_name="$(basename "$dmg_path").sha256"
    if [[ "$(basename "$dmg_checksum_path")" != "$expected_dmg_checksum_name" \
        || "$(dirname "$dmg_checksum_resolved")" != "$(dirname "$dmg_resolved")" ]]; then
        add_violation "DMG SHA-256 file must be the adjacent <DMG basename>.sha256 file."
    elif [[ -s "$dmg_checksum_resolved" ]]; then
        verified_dmg_checksum="$("$REPO_ROOT/scripts/verify-exact-sha256-file.py" \
            "$dmg_resolved" "$dmg_checksum_resolved" 2>/dev/null || true)"
        if [[ "$verified_dmg_checksum" != "$dmg_checksum" ]]; then
            add_violation "DMG SHA-256 file bytes or digest do not match the canonical manifest contract."
        fi
    fi
    candidate_package_verified=0
    if "$REPO_ROOT/scripts/verify-release-qa-package.sh" \
        --candidate-name "$candidate_name" "$zip_resolved" \
        >"$candidate_package_log" 2>&1; then
        candidate_package_verified=1
    else
        add_violation "Candidate archive package verification failed."
    fi
    if [[ -d "$source_app_resolved" && ! -L "$source_app_resolved" ]]; then
        [[ "$("$REPO_ROOT/scripts/release-candidate-app-tree-digest.py" "$source_app_resolved")" == "$source_app_checksum" ]] \
            || add_violation "Source app SHA-256 does not match the source app tree."
        source_entitlements_checksum="$(codesign -d --entitlements :- "$source_app_resolved" 2>/dev/null | shasum -a 256 | awk '{print $1}')"
        [[ "$source_entitlements_checksum" == "$entitlements_checksum" ]] \
            || add_violation "Entitlements SHA-256 does not match the source app."
    fi
    if [[ -s "$dmg_resolved" && -s "$dmg_checksum_resolved" \
        && "$dmg_app_checksum" =~ ^[0-9a-f]{64}$ ]]; then
        if ! "$REPO_ROOT/scripts/verify-release-dmg.sh" \
            --candidate-name "$candidate_name" \
            --expected-commit "$manifest_commit" \
            --expected-app-digest "$dmg_app_checksum" \
            "$dmg_resolved" \
            >"$candidate_dmg_log" 2>&1; then
            add_violation "Candidate DMG verification failed."
        fi
    fi
    if [[ "$candidate_package_verified" -eq 1 ]]; then
        archive_extract_dir="$(mktemp -d "${TMPDIR:-/tmp}/macpastehistory-candidate-manifest.XXXXXX")"
    fi
    if [[ "$candidate_package_verified" -eq 1 ]] \
        && ditto -x -k "$zip_resolved" "$archive_extract_dir" >/dev/null 2>&1; then
        archived_app="$archive_extract_dir/粘易.app"
        if [[ -d "$archived_app" && ! -L "$archived_app" ]]; then
            archived_app_digest="$("$REPO_ROOT/scripts/release-candidate-app-tree-digest.py" "$archived_app" 2>/dev/null || true)"
            [[ "$archived_app_digest" == "$app_checksum" ]] \
                || add_violation "App SHA-256 does not match the archived app tree."
            [[ "$app_checksum" == "$source_app_checksum" ]] \
                || add_violation "Archived app SHA-256 does not match source app SHA-256."
            archived_entitlements_checksum="$(codesign -d --entitlements :- "$archived_app" 2>/dev/null | shasum -a 256 | awk '{print $1}')"
            [[ "$archived_entitlements_checksum" == "$entitlements_checksum" ]] \
                || add_violation "Entitlements SHA-256 does not match the archived app."
        else
            add_violation "Candidate archive does not contain one physical 粘易.app."
        fi
    elif [[ "$candidate_package_verified" -eq 1 ]]; then
        add_violation "Candidate archive could not be extracted for app-tree verification."
    fi
    [[ "$manifest_version" == "1.1.0" && "$manifest_build" == "9" ]] \
        || add_violation "Candidate manifest must identify as version 1.1.0 build 9."
    [[ "$architectures" == *x86_64* && "$architectures" == *arm64* ]] \
        || add_violation "Candidate architectures must include x86_64 and arm64."
    [[ "$distribution_status" == "Internal RC only" ]] || add_violation "Distribution status must be Internal RC only."
    [[ "$bundle_identifier" == "com.peibin.MacPasteHistory" ]] \
        || add_violation "Candidate manifest has an unexpected bundle identifier."
    [[ "$(basename "$zip_path")" == "MacPasteHistory-$manifest_version-$manifest_build-$candidate_name.zip" ]] \
        || add_violation "Zip name does not match version/build and candidate name."
    [[ "$(basename "$dmg_path")" == "MacPasteHistory-$manifest_version-$manifest_build-$candidate_name.dmg" ]] \
        || add_violation "DMG name does not match version/build and candidate name."
fi

baseline_status="not applicable"
if [[ -z "$candidate_name" ]]; then
    baseline_tmp="$(mktemp "${TMPDIR:-/tmp}/macpastehistory-manifest-baseline.XXXXXX")"
    awk 'found { print } /^# Release QA Baseline$/ { found=1; print }' "$manifest_path" >"$baseline_tmp"

    baseline_status="not checked"
    if [[ -s "$baseline_tmp" ]]; then
        if scripts/verify-release-qa-baseline.sh "$baseline_tmp" >"$baseline_log" 2>&1; then
            baseline_status="passed"
        else
            baseline_status="failed"
            add_violation "Embedded Release QA baseline verification failed."
        fi
    else
        add_violation "Embedded Release QA baseline content is missing."
    fi

    rm -f "$baseline_tmp"
fi

echo "# Release QA Manifest Verification"
echo
echo "| Field | Value |"
echo "|---|---|"
echo "| Manifest | \`$manifest_path\` |"
echo "| Packaged app | \`$packaged_app\` |"
echo "| Zip | \`$zip_path\` |"
echo "| SHA-256 file | \`$checksum_path\` |"
echo "| Embedded baseline verification | \`$baseline_status\` |"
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

if [[ -s "$checksum_log" ]]; then
    echo
    echo "## Checksum Output"
    echo
    echo '```text'
    cat "$checksum_log"
    echo '```'
fi

if [[ -s "$baseline_log" ]]; then
    echo
    echo "## Baseline Output"
    echo
    echo '```text'
    cat "$baseline_log"
    echo '```'
fi

if [[ -s "$candidate_dmg_log" ]]; then
    echo
    echo "## Candidate DMG Output"
    echo
    echo '```text'
    cat "$candidate_dmg_log"
    echo '```'
fi

exit 1
