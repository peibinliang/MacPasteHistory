#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
record_path="$REPO_ROOT/docs/release/manual-qa-record.md"
allow_adhoc=0
require_v11_pass=0
candidate_context_fields=(
    "Package manifest" "Candidate DMG" "Candidate ZIP" "Isolated candidate appcast"
    "Upgrade evidence" "Supported macOS evidence" "Differential coverage evidence"
    "Focused XCTest evidence" "Complete XCTest evidence" "Debug arm64 build evidence"
    "Universal Release build evidence" "Search V2 scale evidence"
)
expected_reference_fields=()
expected_reference_paths=()

usage() {
    cat <<'EOF'
Usage: scripts/validate-manual-qa-record.sh [options] [record.md]

Validate that a manual Release QA record is filled before final approval.

Options:
  --allow-adhoc   Allow ad-hoc or missing Team ID values for internal QA.
  --require-v11-pass
                  Require every V1.1 feature and upgrade scenario to pass.
  --expected-reference FIELD=PATH
                  Bind a candidate or evidence field to the exact readiness input.
                  Pass all twelve candidate-context fields together.
  -h, --help      Show this help.
EOF
}

add_blocker() {
    blockers+=("$1")
}

require_section() {
    local section_name="$1"
    if ! grep -q "^## $section_name$" "$record_path"; then
        add_blocker "Missing required section: $section_name"
    fi
}

require_named_row() {
    local group_name="$1"
    local row_name="$2"
    local section_text
    section_text="$(
        awk -v section="$group_name" '
            $0 == "## " section { in_section = 1; next }
            in_section && /^## / { exit }
            in_section { print }
        ' "$record_path"
    )"
    if ! printf "%s\n" "$section_text" | awk -F'|' -v row="$row_name" '
        function trim(value) {
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", value)
            return value
        }
        $2 && trim($2) == row { found = 1 }
        END { exit found ? 0 : 1 }
    '; then
        add_blocker "Missing required $group_name row: $row_name"
    fi
}

require_build_field() {
    local field_name="$1"
    local section_text
    section_text="$(
        awk '
            $0 == "## Build Under Test" { in_section = 1; next }
            in_section && /^## / { exit }
            in_section { print }
        ' "$record_path"
    )"
    if ! printf "%s\n" "$section_text" | grep -qE "^\\|[[:space:]]*$field_name[[:space:]]*\\|"; then
        add_blocker "Missing required Build Under Test field: $field_name"
    fi
}

require_nonempty_build_value() {
    local field_name="$1"
    local value
    value="$(build_field_value "$field_name")"
    if [[ -z "$value" || "$value" =~ ^(TBD|TODO|PLACEHOLDER|Filled|Not[[:space:]]run|not[[:space:]]provided)$ ]]; then
        add_blocker "$field_name is missing or still a placeholder."
    fi
}

validate_result_rows() {
    local section_name="$1"
    if ! /usr/bin/python3 - "$record_path" "$section_name" <<'PY'
import sys

path, section = sys.argv[1:]
allowed = {"⬜ Not run", "✅ Pass", "❌ Fail", "⚠️ Blocked", "N/A"}
lines = open(path, encoding="utf-8").read().splitlines()
inside = False
header = None
for line_number, line in enumerate(lines, 1):
    if line == f"## {section}":
        inside = True
        continue
    if inside and line.startswith("## "):
        break
    if not inside or not line.startswith("|"):
        continue
    cells = [cell.strip() for cell in line.strip().strip("|").split("|")]
    if header is None and section == "Common App Copy Matrix" and "Text Copy" in cells:
        header = cells
        continue
    if header is None and "Result" in cells:
        header = cells
        continue
    if header is None or not cells or set(cells) <= {"", "-"}:
        continue
    if cells == header or all(set(cell) <= {"-", ":", " "} for cell in cells):
        continue
    if section == "Common App Copy Matrix":
        statuses = [header.index(name) for name in ("Text Copy", "Image Copy", "Restore Back")]
        for index in statuses:
            if len(cells) <= index or cells[index] not in allowed:
                print(f"{section} row {line_number} has invalid Result enum")
                raise SystemExit(1)
        notes_index = header.index("Notes")
        if len(cells) <= notes_index or cells[notes_index] in {"", "TBD", "TODO", "PLACEHOLDER", "Not run", "Filled"}:
            print(f"{section} row {line_number} has missing evidence reference")
            raise SystemExit(1)
        continue
    result_index = header.index("Result")
    if section == "Environment Coverage" and (len(cells) <= 1 or cells[1] in {"", "TBD", "TODO", "PLACEHOLDER"}):
        print(f"{section} row {line_number} has missing environment identity")
        raise SystemExit(1)
    if len(cells) <= result_index or cells[result_index] not in allowed:
        print(f"{section} row {line_number} has invalid Result enum: {cells[result_index] if len(cells) > result_index else 'empty'}")
        raise SystemExit(1)
    evidence_index = result_index + 1
    if len(cells) <= evidence_index or cells[evidence_index] in {"", "TBD", "TODO", "PLACEHOLDER", "Not run", "Filled"}:
        print(f"{section} row {line_number} has missing evidence reference")
        raise SystemExit(1)
if header is None:
    print(f"{section} result header is missing")
    raise SystemExit(1)
PY
    then
        add_blocker "${section_name} has an invalid result enum or missing evidence reference."
    fi
}

build_field_value() {
    local field_name="$1"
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
    ' "$record_path"
}

markdown_table_value() {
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

summary_field_value() {
    local summary="$1"
    local field_name="$2"
    printf "%s\n" "$summary" | sed -n "s/^.*$field_name=\([^;|]*\).*$/\1/p" | awk '
        {
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", $0)
            print
            exit
        }
    '
}

normalized_path() {
    local path_value="$1"
    local path_dir
    local path_base

    if [[ -d "$path_value" ]]; then
        (cd "$path_value" && pwd -P)
    else
        path_dir="$(dirname "$path_value")"
        path_base="$(basename "$path_value")"
        if [[ -d "$path_dir" ]]; then
            printf "%s/%s" "$(cd "$path_dir" && pwd -P)" "$path_base"
        else
            printf "%s" "$path_value"
        fi
    fi
}

resolve_record_path() {
    local raw_path="$1"
    local record_dir
    record_dir="$(cd "$(dirname "$record_path")" && pwd)"

    if [[ "$raw_path" = /* ]]; then
        printf "%s" "$raw_path"
    elif [[ -e "$REPO_ROOT/$raw_path" ]]; then
        printf "%s" "$REPO_ROOT/$raw_path"
    else
        printf "%s" "$record_dir/$raw_path"
    fi
}

resolve_manifest_path() {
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
        --allow-adhoc)
            allow_adhoc=1
            ;;
        --require-v11-pass)
            require_v11_pass=1
            ;;
        --expected-reference)
            [[ $# -ge 2 && "$2" == *=* ]] || { usage >&2; exit 2; }
            reference_field="${2%%=*}"
            reference_path="${2#*=}"
            known_field=0
            for allowed_field in "${candidate_context_fields[@]}"; do
                [[ "$reference_field" != "$allowed_field" ]] || known_field=1
            done
            [[ "$known_field" -eq 1 && -n "$reference_path" ]] || { usage >&2; exit 2; }
            for existing_field in "${expected_reference_fields[@]-}"; do
                [[ "$reference_field" != "$existing_field" ]] || { echo "Duplicate expected reference: $reference_field" >&2; exit 2; }
            done
            expected_reference_fields+=("$reference_field")
            expected_reference_paths+=("$reference_path")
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
            record_path="$1"
            ;;
    esac
    shift
done

if [[ "${#expected_reference_fields[@]}" -gt 0 \
    && "${#expected_reference_fields[@]}" -ne "${#candidate_context_fields[@]}" ]]; then
    echo "All twelve candidate-context references are required together." >&2
    exit 2
fi

if [[ ! -f "$record_path" ]]; then
    echo "Manual QA record not found: $record_path" >&2
    exit 1
fi

blockers=()
manifest_status="not checked"
candidate_manifest_mode=0
package_sha_status="not checked"
package_verification_status="not checked"
fixture_status="not checked"
app_path_status="not checked"
manifest_worktree_status="not checked"
git_commit_status="not checked"
version_build_status="not checked"
signing_identity_status="not checked"
rm -f /tmp/macpastehistory-manual-record-manifest.log
rm -f /tmp/macpastehistory-manual-record-fixtures.log
required_sections=(
    "Build Under Test"
    "Environment Coverage"
    "Release App Workflow"
    "Common App Copy Matrix"
    "Privacy And Safety Checks"
    "V1.1 Application Rules"
    "V1.1 Tags And Smart Collections"
    "V1.1 FTS5 Search V2"
    "V1.0.5 → V1.1.0 Upgrade Evidence"
    "Decision"
)

required_workflow_rows=(
    "First launch"
    "Open history"
    "Quit and relaunch"
    "Restart persistence"
    "Restore text"
    "Double-click paste"
    "Restore image"
    "Pinned Slots empty state"
    "Pin History text/image"
    "Custom Pinned text"
    "Occupied replacement"
    "Pinned copy"
    "Pinned Automatic Paste"
    "Pinned local number keys"
    "Pinned global shortcuts"
    "Pinned cleanup isolation"
    "Clear one Pinned Slot"
    "Clear all data"
    "Launch at login"
)

required_environment_rows=(
    "Apple Silicon"
    "Intel Mac"
    "macOS 14.x"
    "macOS 15.x"
    "Current macOS"
)

required_common_app_rows=(
    "Google Chrome"
    "Safari"
    "VS Code"
    "WeChat"
    "DingTalk"
)

required_privacy_rows=(
    "Pause recording"
    "Sensitive text"
    "Application Rules privacy gate"
    "Logs"
    "Local storage"
)

required_application_rule_rows=(
    "Fresh install default Record"
    "Enabled Don't Record"
    "Enabled Record"
    "Missing and disabled rules"
    "Pause overrides Record"
    "Sensitive filter overrides Record"
    "Content-type gates after Record"
    "Enabled legacy migration"
    "Disabled legacy migration"
    "Migration idempotence and later edits"
    "Malformed new rules fail safe"
    "Add and normalize a manual rule"
    "Edit, enable, disable, and remove"
    "Last external app while Settings is frontmost"
    "Two external applications"
    "Rapid focus change around copy"
    "Unavailable external identity"
    "Three localized Privacy interfaces"
)

required_tag_collection_rows=(
    "Tag entry points"
    "Create, reuse, attach, and detach"
    "Tag validation and limit"
    "Rename and confirmed delete"
    "Tag structured search"
    "Create and open Smart Collection"
    "Collection validation and failure"
    "Edit, reorder, relaunch, and delete"
    "Organization cleanup boundaries"
    "Organization localization and accessibility"
)

required_fts_rows=(
    "Old-record indexed recall"
    "Structured-filter intersections"
    "Compatibility query classes"
    "Rapid query replacement"
    "OCR and derived updates"
    "Delete and cleanup"
    "Clear All Data"
    "V6 to V7 upgrade"
    "Detected missing/stale/extra state"
    "Successful rebuild"
    "Failed or cancelled rebuild"
    "Unsupported FTS capability"
    "Common-result memory and scrolling"
)

required_upgrade_rows=(
    "V1.0.5 baseline captured"
    "Manual update check"
    "Automatic update prompt"
    "Download, install, and restart"
    "History and favorites preserved"
    "Settings and shortcut preserved"
    "Network unavailable"
    "HTTP 404"
    "Malformed appcast"
    "Invalid EdDSA signature"
    "Invalid code signature"
    "User cancellation"
)

required_v11_workflow_rows=(
    "Pinned Slots empty state"
    "Pin History text/image"
    "Custom Pinned text"
    "Occupied replacement"
    "Pinned copy"
    "Pinned Automatic Paste"
    "Pinned local number keys"
    "Pinned global shortcuts"
    "Pinned cleanup isolation"
    "Clear one Pinned Slot"
    "Clear all data"
)

required_decision_rows=(
    "Ready for distribution?"
    "Blocking issues"
    "Follow-up issues"
    "Approver"
)

required_build_fields=(
    "Date"
    "Tester"
    "Git commit"
    "App path"
    "Version / build"
    "Signing identity"
    "Package SHA-256"
    "Package manifest"
    "Package verification"
    "Candidate DMG"
    "Candidate ZIP"
    "Isolated candidate appcast"
    "Upgrade evidence"
    "Supported macOS evidence"
    "Differential coverage evidence"
    "Focused XCTest evidence"
    "Complete XCTest evidence"
    "Debug arm64 build evidence"
    "Universal Release build evidence"
    "Search V2 scale evidence"
    "Fixture directory"
    "Notes"
)

for section_name in "${required_sections[@]}"; do
    require_section "$section_name"
done

for field_name in "${required_build_fields[@]}"; do
    require_build_field "$field_name"
done

for field_name in \
    "Date" "Tester" "Git commit" "App path" "Signing identity" \
    "Package SHA-256" "Package manifest" "Package verification" \
    "Candidate DMG" "Candidate ZIP" "Isolated candidate appcast" \
    "Upgrade evidence" "Supported macOS evidence" \
    "Differential coverage evidence" "Focused XCTest evidence" "Complete XCTest evidence" \
    "Debug arm64 build evidence" "Universal Release build evidence" \
    "Search V2 scale evidence" "Fixture directory"; do
    require_nonempty_build_value "$field_name"
done

for result_section in \
    "Environment Coverage" "Release App Workflow" "Common App Copy Matrix" \
    "Privacy And Safety Checks" "V1.1 Application Rules" \
    "V1.1 Tags And Smart Collections" "V1.1 FTS5 Search V2" \
    "V1.0.5 → V1.1.0 Upgrade Evidence"; do
    validate_result_rows "$result_section"
done

for scenario_name in "${required_workflow_rows[@]}"; do
    require_named_row "Release App Workflow" "$scenario_name"
done

for row_name in "${required_environment_rows[@]}"; do
    require_named_row "Environment Coverage" "$row_name"
done

for row_name in "${required_common_app_rows[@]}"; do
    require_named_row "Common App Copy Matrix" "$row_name"
done

for row_name in "${required_privacy_rows[@]}"; do
    require_named_row "Privacy And Safety Checks" "$row_name"
done

for row_name in "${required_application_rule_rows[@]}"; do
    require_named_row "V1.1 Application Rules" "$row_name"
done

for row_name in "${required_tag_collection_rows[@]}"; do
    require_named_row "V1.1 Tags And Smart Collections" "$row_name"
done

for row_name in "${required_fts_rows[@]}"; do
    require_named_row "V1.1 FTS5 Search V2" "$row_name"
done

for row_name in "${required_upgrade_rows[@]}"; do
    require_named_row "V1.0.5 → V1.1.0 Upgrade Evidence" "$row_name"
done

for row_name in "${required_decision_rows[@]}"; do
    require_named_row "Decision" "$row_name"
done

if [[ "$require_v11_pass" -eq 1 ]]; then
    required_outcome_pairs=()
    for row_name in "${required_v11_workflow_rows[@]}"; do
        required_outcome_pairs+=("Release App Workflow" "$row_name")
    done
    required_outcome_pairs+=("Privacy And Safety Checks" "Application Rules privacy gate")
    for row_name in "${required_application_rule_rows[@]}"; do
        required_outcome_pairs+=("V1.1 Application Rules" "$row_name")
    done
    for row_name in "${required_tag_collection_rows[@]}"; do
        required_outcome_pairs+=("V1.1 Tags And Smart Collections" "$row_name")
    done
    for row_name in "${required_fts_rows[@]}"; do
        required_outcome_pairs+=("V1.1 FTS5 Search V2" "$row_name")
    done
    for row_name in "${required_upgrade_rows[@]}"; do
        required_outcome_pairs+=("V1.0.5 → V1.1.0 Upgrade Evidence" "$row_name")
    done
    if ! /usr/bin/python3 - "$record_path" "${required_outcome_pairs[@]}" <<'PY'
import sys

path, *pairs = sys.argv[1:]
if len(pairs) % 2:
    raise SystemExit("manual outcome row pairs are malformed")
sections = {}
section = None
for line in open(path, encoding="utf-8"):
    line = line.rstrip("\n")
    if line.startswith("## "):
        section = line[3:]
        sections.setdefault(section, [])
    elif section is not None and line.startswith("|"):
        sections[section].append([cell.strip() for cell in line.strip("|").split("|")])

failed = False
for group, row in zip(pairs[::2], pairs[1::2]):
    table = sections.get(group, [])
    headers = [cells for cells in table if "Result" in cells]
    matches = [cells for cells in table if cells and cells[0] == row]
    result_indexes = {cells.index("Result") for cells in headers}
    result_index = result_indexes.pop() if len(result_indexes) == 1 else -1
    if len(matches) != 1 or result_index < 0 or len(matches[0]) <= result_index \
            or matches[0][result_index] != "✅ Pass":
        print(f"{group} / {row} requires ✅ Pass exactly once")
        failed = True
if failed:
    raise SystemExit(1)
PY
    then
        add_blocker "V1.1 manual feature or upgrade outcomes are not all direct passes."
    fi
fi

placeholder_lines="$(grep -nE '^\|.*(TBD|Not run|Filled)' "$record_path" || true)"
if [[ -n "$placeholder_lines" ]]; then
    add_blocker "Record still contains TBD, Not run, or Filled placeholders."
fi

if grep -qE 'Ready for distribution\?[[:space:]]*\|[[:space:]]*.*No' "$record_path"; then
    add_blocker "Decision still says the release is not ready for distribution."
fi

if [[ "$allow_adhoc" -eq 0 ]]; then
    unsigned_lines="$(grep -nEi 'Signing identity[[:space:]]*\|[[:space:]]*(adhoc|not set|none)|Signature[[:space:]]*[=:][[:space:]]*adhoc|Team identifier[[:space:]]*[=:|][[:space:]]*not set' "$record_path" || true)"
    if [[ -n "$unsigned_lines" ]]; then
        add_blocker "Record contains ad-hoc signing or missing Team ID values. Use --allow-adhoc only for internal QA."
    fi
else
    unsigned_lines=""
fi

manifest_value="$(build_field_value "Package manifest")"
if [[ -z "$manifest_value" || "$manifest_value" =~ ^(TBD|TODO|PLACEHOLDER|not[[:space:]]provided)$ ]]; then
    manifest_status="missing"
else
    manifest_path="$(resolve_record_path "$manifest_value")"
    if [[ ! -s "$manifest_path" ]]; then
        manifest_status="missing"
        add_blocker "Package manifest file is missing or empty: $manifest_value"
    else
        manifest_args=(scripts/verify-release-qa-manifest.sh)
        if grep -qxF '# V1.1 Release Candidate' "$manifest_path"; then
            candidate_manifest_mode=1
            manifest_candidate_name="$(markdown_table_value "$manifest_path" "Candidate name")"
            manifest_candidate_commit="$(markdown_table_value "$manifest_path" "Git commit")"
            manifest_args+=(--candidate-name "$manifest_candidate_name" --expected-commit "$manifest_candidate_commit")
        fi
        manifest_args+=("$manifest_path")
        if "${manifest_args[@]}" >/tmp/macpastehistory-manual-record-manifest.log 2>&1; then
            manifest_status="passed"
        else
            manifest_status="failed"
            add_blocker "Package manifest verification failed: $manifest_value"
        fi
    fi
fi

if [[ "$manifest_status" == "passed" ]]; then
    if [[ "$candidate_manifest_mode" -eq 1 ]]; then
        manifest_worktree_status="passed"
    else
        manifest_worktree_value="$(markdown_table_value "$manifest_path" "Git worktree")"
        if [[ "$manifest_worktree_value" == "Clean" ]]; then
            manifest_worktree_status="passed"
        else
            manifest_worktree_status="dirty"
            add_blocker "Package manifest baseline was generated from a dirty git worktree."
        fi
    fi
fi

if [[ "$manifest_status" == "passed" ]]; then
    record_git_commit="$(build_field_value "Git commit")"
    manifest_git_commit="$(markdown_table_value "$manifest_path" "Git commit")"
    if [[ -z "$record_git_commit" || "$record_git_commit" =~ ^(TBD|TODO|PLACEHOLDER|not[[:space:]]provided)$ ]]; then
        git_commit_status="missing"
        add_blocker "Git commit is missing from the record."
    elif [[ -z "$manifest_git_commit" || "$manifest_git_commit" =~ ^(TBD|TODO|PLACEHOLDER|not[[:space:]]provided)$ ]]; then
        git_commit_status="missing manifest"
        add_blocker "Package manifest does not list a Git commit."
    elif [[ "$record_git_commit" != "$manifest_git_commit" ]]; then
        git_commit_status="mismatch"
        add_blocker "Git commit does not match the package manifest."
    else
        git_commit_status="passed"
    fi
fi

if [[ "$manifest_status" == "passed" ]]; then
    record_version_build="$(build_field_value "Version / build")"
    manifest_version_build="$(markdown_table_value "$manifest_path" "Version / build")"
    if [[ -z "$record_version_build" || "$record_version_build" =~ ^(TBD|TODO|PLACEHOLDER|not[[:space:]]provided)$ ]]; then
        version_build_status="missing"
        add_blocker "Version / build is missing from the record."
    elif [[ -z "$manifest_version_build" || "$manifest_version_build" =~ ^(TBD|TODO|PLACEHOLDER|not[[:space:]]provided)$ ]]; then
        version_build_status="missing manifest"
        add_blocker "Package manifest does not list a Version / build value."
    elif [[ "$record_version_build" != "$manifest_version_build" ]]; then
        version_build_status="mismatch"
        add_blocker "Version / build does not match the package manifest."
    else
        version_build_status="passed"
    fi
fi

if [[ "$manifest_status" == "passed" ]]; then
    signing_identity_value="$(build_field_value "Signing identity")"
    expected_signature="$(markdown_table_value "$manifest_path" "Signature")"
    if [[ "$candidate_manifest_mode" -eq 1 ]]; then
        expected_team="$(markdown_table_value "$manifest_path" "Team ID")"
    else
        expected_team="$(markdown_table_value "$manifest_path" "Team identifier")"
    fi
    signing_signature="$(summary_field_value "$signing_identity_value" "Signature")"
    signing_team="$(summary_field_value "$signing_identity_value" "Team")"
    signing_sandbox="$(summary_field_value "$signing_identity_value" "Sandbox")"

    if [[ -z "$signing_identity_value" || "$signing_identity_value" =~ ^(TBD|TODO|PLACEHOLDER|not[[:space:]]provided)$ ]]; then
        signing_identity_status="missing"
        add_blocker "Signing identity is missing from the record."
    elif [[ -z "$signing_signature" || "$signing_signature" != "$expected_signature" ]]; then
        signing_identity_status="mismatch"
        add_blocker "Signing identity Signature value does not match the manifest."
    elif [[ -z "$signing_team" || "$signing_team" != "$expected_team" ]]; then
        signing_identity_status="mismatch"
        add_blocker "Signing identity Team value does not match the manifest."
    elif [[ "$signing_sandbox" != "present" ]]; then
        signing_identity_status="mismatch"
        add_blocker "Signing identity Sandbox value is not present."
    else
        signing_identity_status="passed"
    fi
fi

if [[ "$manifest_status" == "passed" ]]; then
    app_path_value="$(build_field_value "App path")"
    if [[ "$candidate_manifest_mode" -eq 1 ]]; then
        packaged_app_value="$(markdown_table_value "$manifest_path" "Source app")"
    else
        packaged_app_value="$(markdown_table_value "$manifest_path" "Packaged app")"
    fi
    if [[ -z "$app_path_value" || "$app_path_value" =~ ^(TBD|TODO|PLACEHOLDER|not[[:space:]]provided)$ ]]; then
        app_path_status="missing"
        add_blocker "App path is missing from the record."
    else
        app_path="$(resolve_record_path "$app_path_value")"
        packaged_app_path="$(resolve_manifest_path "$packaged_app_value" "$(cd "$(dirname "$manifest_path")" && pwd)")"
        if [[ ! -d "$app_path" ]]; then
            app_path_status="missing"
            add_blocker "App path does not exist or is not a directory: $app_path_value"
        elif [[ "$app_path" != *.app ]]; then
            app_path_status="invalid"
            add_blocker "App path does not point to a .app bundle: $app_path_value"
        elif [[ "$(normalized_path "$app_path")" != "$(normalized_path "$packaged_app_path")" ]]; then
            app_path_status="mismatch"
            add_blocker "App path does not match the Packaged app in the manifest."
        else
            app_path_status="passed"
        fi
    fi
fi

if [[ "$manifest_status" == "passed" ]]; then
    package_sha_value="$(build_field_value "Package SHA-256" | tr '[:upper:]' '[:lower:]')"
    checksum_value="$(markdown_table_value "$manifest_path" "SHA-256 file")"
    if [[ -z "$checksum_value" || "$checksum_value" =~ ^(TBD|TODO|PLACEHOLDER|not[[:space:]]provided)$ ]]; then
        package_sha_status="missing checksum"
        add_blocker "Package manifest does not list a SHA-256 file."
    else
        checksum_path="$(resolve_manifest_path "$checksum_value" "$(cd "$(dirname "$manifest_path")" && pwd)")"
        if [[ ! -s "$checksum_path" ]]; then
            package_sha_status="missing checksum"
            add_blocker "Package SHA-256 checksum file is missing or empty: $checksum_value"
        else
            expected_package_sha="$(awk 'NF {print tolower($1); exit}' "$checksum_path")"
            if [[ -z "$package_sha_value" || -z "$expected_package_sha" ]]; then
                package_sha_status="missing"
                add_blocker "Package SHA-256 value is missing from the record or checksum file."
            elif [[ "$package_sha_value" == "$expected_package_sha" ]]; then
                package_sha_status="passed"
            else
                package_sha_status="mismatch"
                add_blocker "Package SHA-256 does not match the manifest checksum file."
            fi
        fi
    fi
fi

if [[ "$manifest_status" == "passed" ]]; then
    package_verification_value="$(build_field_value "Package verification")"
    expected_signature="$(markdown_table_value "$manifest_path" "Signature")"
    if [[ "$candidate_manifest_mode" -eq 1 ]]; then
        expected_team="$(markdown_table_value "$manifest_path" "Team ID")"
    else
        expected_team="$(markdown_table_value "$manifest_path" "Team identifier")"
    fi
    verification_signature="$(summary_field_value "$package_verification_value" "Signature")"
    verification_team="$(summary_field_value "$package_verification_value" "Team")"
    verification_sandbox="$(summary_field_value "$package_verification_value" "Sandbox")"

    if [[ -z "$package_verification_value" || "$package_verification_value" =~ ^(TBD|TODO|PLACEHOLDER|not[[:space:]]provided)$ ]]; then
        package_verification_status="missing"
        add_blocker "Package verification summary is missing from the record."
    elif ! printf "%s\n" "$package_verification_value" | grep -q ": OK"; then
        package_verification_status="failed"
        add_blocker "Package verification summary does not include a successful checksum result."
    elif [[ -z "$verification_signature" || "$verification_signature" != "$expected_signature" ]]; then
        package_verification_status="mismatch"
        add_blocker "Package verification signature does not match the manifest."
    elif [[ -z "$verification_team" || "$verification_team" != "$expected_team" ]]; then
        package_verification_status="mismatch"
        add_blocker "Package verification Team value does not match the manifest."
    elif [[ "$verification_sandbox" != "present" ]]; then
        package_verification_status="mismatch"
        add_blocker "Package verification Sandbox value is not present."
    else
        package_verification_status="passed"
    fi
fi

fixture_value="$(build_field_value "Fixture directory")"
if [[ -z "$fixture_value" || "$fixture_value" =~ ^(TBD|TODO|PLACEHOLDER|not[[:space:]]provided)$ ]]; then
    fixture_status="missing"
    add_blocker "Fixture directory is missing from the record."
else
    fixture_path="$(resolve_record_path "$fixture_value")"
    if [[ ! -d "$fixture_path" ]]; then
        fixture_status="missing"
        add_blocker "Fixture directory does not exist: $fixture_value"
    elif scripts/verify-manual-qa-fixtures.sh --fixture-dir "$fixture_path" >/tmp/macpastehistory-manual-record-fixtures.log 2>&1; then
        fixture_status="passed"
    else
        fixture_status="failed"
        add_blocker "Fixture directory verification failed: $fixture_value"
    fi
fi

validate_candidate_reference() {
    local field_name="$1"
    local expected_kind="$2"
    local raw_value resolved
    raw_value="$(build_field_value "$field_name")"
    resolved="$(resolve_record_path "$raw_value")"
    if [[ "$expected_kind" == "file" && ( ! -f "$resolved" || -L "$resolved" ) ]]; then
        add_blocker "$field_name does not reference a physical file: $raw_value"
    elif [[ "$expected_kind" == "directory" && ( ! -d "$resolved" || -L "$resolved" ) ]]; then
        add_blocker "$field_name does not reference a physical directory: $raw_value"
    elif [[ "$field_name" == "Isolated candidate appcast" \
        && "$(normalized_path "$resolved")" == "$(normalized_path "$REPO_ROOT/docs/appcast.xml")" ]]; then
        add_blocker "Isolated candidate appcast must not reference the public docs/appcast.xml."
    fi
}

for candidate_field in \
    "Candidate DMG" "Candidate ZIP" "Isolated candidate appcast" \
    "Supported macOS evidence" "Differential coverage evidence" \
    "Focused XCTest evidence" "Complete XCTest evidence" "Debug arm64 build evidence" \
    "Universal Release build evidence" "Search V2 scale evidence"; do
    validate_candidate_reference "$candidate_field" file
done
validate_candidate_reference "Upgrade evidence" directory

if [[ "${#expected_reference_fields[@]}" -gt 0 ]]; then
    if [[ "$candidate_manifest_mode" -ne 1 ]]; then
        add_blocker "Readiness candidate context requires a V1.1 candidate manifest."
    fi
    for index in "${!expected_reference_fields[@]}"; do
        field_name="${expected_reference_fields[$index]}"
        expected_path="${expected_reference_paths[$index]}"
        recorded_path="$(resolve_record_path "$(build_field_value "$field_name")")"
        if [[ "$expected_path" != /* ]]; then
            add_blocker "$field_name readiness candidate context must use an absolute path."
        elif [[ "$field_name" == "Upgrade evidence" ]]; then
            if [[ ! -d "$expected_path" || -L "$expected_path" ]]; then
                add_blocker "$field_name readiness candidate context is not a physical directory."
            fi
        elif [[ ! -f "$expected_path" || -L "$expected_path" ]]; then
            add_blocker "$field_name readiness candidate context is not a physical file."
        fi
        if [[ "$(normalized_path "$recorded_path")" != "$(normalized_path "$expected_path")" ]]; then
            add_blocker "$field_name does not match the readiness candidate context."
        fi
    done
fi

echo "# Manual QA Record Validation"
echo
echo "| Field | Value |"
echo "|---|---|"
echo "| Record | \`$record_path\` |"
echo "| Required sections | \`${#required_sections[@]}\` |"
echo "| Required build fields | \`${#required_build_fields[@]}\` |"
echo "| Required workflow rows | \`${#required_workflow_rows[@]}\` |"
echo "| Required environment rows | \`${#required_environment_rows[@]}\` |"
echo "| Required common app rows | \`${#required_common_app_rows[@]}\` |"
echo "| Required privacy rows | \`${#required_privacy_rows[@]}\` |"
echo "| Required Application Rules rows | \`${#required_application_rule_rows[@]}\` |"
echo "| Required Tags / Collections rows | \`${#required_tag_collection_rows[@]}\` |"
echo "| Required Search V2 rows | \`${#required_fts_rows[@]}\` |"
echo "| Required V1.0.5 → V1.1.0 rows | \`${#required_upgrade_rows[@]}\` |"
echo "| Required decision rows | \`${#required_decision_rows[@]}\` |"
echo "| Placeholder lines | \`$(printf "%s\n" "$placeholder_lines" | sed '/^$/d' | wc -l | tr -d ' ')\` |"
echo "| Package manifest verification | \`$manifest_status\` |"
echo "| Package manifest worktree | \`$manifest_worktree_status\` |"
echo "| Git commit match | \`$git_commit_status\` |"
echo "| Version / build match | \`$version_build_status\` |"
echo "| Signing identity match | \`$signing_identity_status\` |"
echo "| App path verification | \`$app_path_status\` |"
echo "| Package SHA-256 match | \`$package_sha_status\` |"
echo "| Package verification summary | \`$package_verification_status\` |"
echo "| Fixture directory verification | \`$fixture_status\` |"
echo "| Ad-hoc allowed | \`$([[ "$allow_adhoc" -eq 1 ]] && printf "yes" || printf "no")\` |"
echo

if [[ "${#blockers[@]}" -eq 0 ]]; then
    echo "Status: PASS"
    echo
    echo "The manual QA record has no obvious placeholders or final-approval blockers."
    exit 0
fi

echo "Status: FAIL"
echo
echo "## Blockers"
echo
for blocker in "${blockers[@]}"; do
    echo "- $blocker"
done

if [[ -n "$placeholder_lines" ]]; then
    echo
    echo "## Placeholder Lines"
    echo
    printf "%s\n" "$placeholder_lines" | sed 's/^/- /'
fi

if [[ -n "${unsigned_lines:-}" ]]; then
    echo
    echo "## Signing Lines"
    echo
    printf "%s\n" "$unsigned_lines" | sed 's/^/- /'
fi

if [[ -s /tmp/macpastehistory-manual-record-manifest.log ]]; then
    echo
    echo "## Package Manifest Output"
    echo
    echo '```text'
    cat /tmp/macpastehistory-manual-record-manifest.log
    echo '```'
fi

if [[ -s /tmp/macpastehistory-manual-record-fixtures.log ]]; then
    echo
    echo "## Fixture Verification Output"
    echo
    echo '```text'
    cat /tmp/macpastehistory-manual-record-fixtures.log
    echo '```'
fi

exit 1
