#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
manual_record="$REPO_ROOT/docs/release/manual-qa-record.md"
qa_session=""
output_path=""
json_output_path=""
allow_adhoc=0
skip_xcodegen=0
skip_install_preflight=0
skip_release_smoke=0
strict_final=0
formal_update_archive=""
appcast_path=""
previous_release_app=""
expected_team_id=""
openspec_change="add-local-ai-credentials-and-translation"
readiness_extract_dir=""
formal_app_path=""
formal_archive_verified=0
report_stage_path=""
json_stage_path=""
candidate_manifest=""
candidate_dmg=""
candidate_zip=""
candidate_appcast=""
upgrade_evidence=""
supported_macos_evidence=""
coverage_evidence=""
scale_evidence=""
full_xctest_evidence=""
debug_build_evidence=""
universal_release_evidence=""
candidate_name=""
candidate_commit=""
candidate_app_digest=""
candidate_zip_digest=""
candidate_dmg_digest=""
candidate_manifest_verified=0
candidate_zip_verified=0
candidate_dmg_verified=0
v11_changes=(
    "add-v1-1-pinned-slots"
    "add-v1-1-tags-and-smart-collections"
    "add-v1-1-application-rules"
    "add-v1-1-fts5-search-v2"
    "prepare-v1-1-release-candidate"
)

usage() {
    cat <<'EOF'
Usage: scripts/release-readiness-report.sh [options]

Generate a Markdown release-readiness report from automated checks and
manual QA evidence.

Options:
  --manual-record PATH  Manual QA record to validate.
  --qa-session PATH     Validate a generated manual QA session directory.
  --output PATH         Write the report to PATH as well as stdout.
  --json-output PATH    Write a machine-readable readiness summary to PATH.
  --allow-adhoc         Allow ad-hoc or missing signing for internal QA only.
  --skip-xcodegen       Validate the existing Xcode project without regenerating it.
  --skip-install-preflight
                        Skip launching a copied Release app during readiness checks.
  --skip-release-smoke  Skip the synthetic Release smoke test during readiness checks.
  --formal-update-archive PATH
                        Verify an explicit version/build-matched formal update ZIP.
  --appcast PATH        Verify an explicit appcast against the formal update archive.
  --candidate-manifest PATH
                        Verify the exact commit-scoped V1.1 RC manifest.
  --candidate-dmg PATH  Verify the exact commit-scoped V1.1 RC DMG.
  --candidate-zip PATH  Verify the exact commit-scoped V1.1 RC ZIP.
  --candidate-appcast PATH
                        Verify an isolated local V1.1 appcast; never publishes it.
  --upgrade-evidence PATH
                        Verify an attested V1.0.5 to V1.1.0 evidence directory.
  --supported-macos-evidence PATH
                        Consume direct macOS 14 and macOS 15 evidence.
  --coverage-evidence PATH
                        Consume retained differential-coverage evidence.
  --scale-evidence PATH Consume retained Search V2 10k/50k/100k evidence.
  --full-xctest-evidence PATH
                        Consume a retained complete XCTest result bundle.
  --debug-build-evidence PATH
                        Consume an attested Debug arm64 application build.
  --universal-release-evidence PATH
                        Consume an attested Universal Release application build.
  --previous-release-app PATH
                        Compare the prior public app identity with the candidate.
  --expected-team-id ID Expected Apple Developer Team ID for both releases.
  --openspec-change NAME
                        Read progress from openspec/changes/NAME/tasks.md.
                        Defaults to add-local-ai-credentials-and-translation.
  --strict-final        Treat warnings as blockers for final distribution approval.
  -h, --help            Show this help.
EOF
}

require_command() {
    local command_name="$1"
    if ! command -v "$command_name" >/dev/null 2>&1; then
        echo "Missing required command: $command_name" >&2
        exit 1
    fi
}

escape_table_cell() {
    printf "%s" "$1" | tr '\n' ' ' | sed 's/|/\\|/g'
}

add_blocker() {
    blockers+=("$1")
}

add_warning() {
    warnings+=("$1")
}

cleanup() {
    if [[ -n "$readiness_extract_dir" && -d "$readiness_extract_dir" ]]; then
        rm -rf "$readiness_extract_dir"
    fi
    [[ -z "$report_stage_path" || ! -e "$report_stage_path" ]] || rm -f "$report_stage_path"
    [[ -z "$json_stage_path" || ! -e "$json_stage_path" ]] || rm -f "$json_stage_path"
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --manual-record)
            if [[ $# -lt 2 ]]; then
                echo "--manual-record requires a path" >&2
                exit 2
            fi
            manual_record="$2"
            shift
            ;;
        --qa-session)
            if [[ $# -lt 2 ]]; then
                echo "--qa-session requires a path" >&2
                exit 2
            fi
            qa_session="$2"
            shift
            ;;
        --output)
            if [[ $# -lt 2 ]]; then
                echo "--output requires a path" >&2
                exit 2
            fi
            output_path="$2"
            shift
            ;;
        --json-output)
            if [[ $# -lt 2 ]]; then
                echo "--json-output requires a path" >&2
                exit 2
            fi
            json_output_path="$2"
            shift
            ;;
        --allow-adhoc)
            allow_adhoc=1
            ;;
        --skip-xcodegen)
            skip_xcodegen=1
            ;;
        --skip-install-preflight)
            skip_install_preflight=1
            ;;
        --skip-release-smoke)
            skip_release_smoke=1
            ;;
        --formal-update-archive)
            if [[ $# -lt 2 ]]; then
                echo "--formal-update-archive requires a path" >&2
                exit 2
            fi
            formal_update_archive="$2"
            shift
            ;;
        --appcast)
            if [[ $# -lt 2 ]]; then
                echo "--appcast requires a path" >&2
                exit 2
            fi
            appcast_path="$2"
            shift
            ;;
        --candidate-manifest|--candidate-dmg|--candidate-zip|--candidate-appcast|--upgrade-evidence|--supported-macos-evidence|--coverage-evidence|--scale-evidence|--full-xctest-evidence|--debug-build-evidence|--universal-release-evidence)
            if [[ $# -lt 2 ]]; then
                echo "$1 requires a path" >&2
                exit 2
            fi
            case "$1" in
                --candidate-manifest) candidate_manifest="$2" ;;
                --candidate-dmg) candidate_dmg="$2" ;;
                --candidate-zip) candidate_zip="$2" ;;
                --candidate-appcast) candidate_appcast="$2" ;;
                --upgrade-evidence) upgrade_evidence="$2" ;;
                --supported-macos-evidence) supported_macos_evidence="$2" ;;
                --coverage-evidence) coverage_evidence="$2" ;;
                --scale-evidence) scale_evidence="$2" ;;
                --full-xctest-evidence) full_xctest_evidence="$2" ;;
                --debug-build-evidence) debug_build_evidence="$2" ;;
                --universal-release-evidence) universal_release_evidence="$2" ;;
            esac
            shift
            ;;
        --previous-release-app)
            if [[ $# -lt 2 ]]; then
                echo "--previous-release-app requires a path" >&2
                exit 2
            fi
            previous_release_app="$2"
            shift
            ;;
        --expected-team-id)
            if [[ $# -lt 2 ]]; then
                echo "--expected-team-id requires a value" >&2
                exit 2
            fi
            expected_team_id="$2"
            shift
            ;;
        --openspec-change)
            if [[ $# -lt 2 ]]; then
                echo "--openspec-change requires a change name" >&2
                exit 2
            fi
            openspec_change="$2"
            shift
            ;;
        --strict-final)
            strict_final=1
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

validate_output_path() {
    local target="$1"
    local option="$2"
    local parent canonical_parent
    [[ -z "$target" ]] && return 0
    [[ "$target" = /* ]] || { echo "$option must be an absolute path" >&2; return 1; }
    [[ ! -e "$target" && ! -L "$target" ]] \
        || { echo "$option refuses an existing output" >&2; return 1; }
    parent="$(dirname "$target")"
    [[ -d "$parent" && ! -L "$parent" ]] \
        || { echo "$option parent must be an existing physical directory" >&2; return 1; }
    canonical_parent="$(cd "$parent" && pwd -P)"
    case "$canonical_parent/" in
        "$REPO_ROOT/"|"$REPO_ROOT/"*)
            echo "$option must stay outside the repository" >&2
            return 1
            ;;
    esac
}

validate_output_path "$output_path" "--output"
validate_output_path "$json_output_path" "--json-output"
if [[ -n "$output_path" && -n "$json_output_path" \
    && "$(cd "$(dirname "$output_path")" && pwd -P)" != "$(cd "$(dirname "$json_output_path")" && pwd -P)" ]]; then
    echo "--output and --json-output must use the same physical directory for atomic publication" >&2
    exit 2
fi

if [[ ! "$openspec_change" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]; then
    echo "--openspec-change must be a single safe change directory name" >&2
    exit 2
fi

require_command date
require_command git
require_command grep
require_command mktemp
require_command python3
require_command security
require_command sw_vers
require_command uname
require_command xcode-select
require_command xcodebuild

trap cleanup EXIT

cd "$REPO_ROOT"

blockers=()
warnings=()
detailed_sections=()
check_rows=()
check_names=()
check_statuses=()
check_notes=()
openspec_progress_total=0
openspec_progress_complete=0
openspec_progress_remaining=0
openspec_remaining_tasks=()
upgrade_evidence_verified=0
cleanup_ownership_attested=0
complete_xctest_verified=0

add_check_row() {
    local check_name="$1"
    local check_status="$2"
    local note_text="$3"

    check_names+=("$check_name")
    check_statuses+=("$check_status")
    check_notes+=("$note_text")
    check_rows+=("| $check_name | $check_status | $(escape_table_cell "$note_text") |")
}

run_capture() {
    local check_name="$1"
    shift
    local tmp_file
    tmp_file="$(mktemp)"

    set +e
    "$@" >"$tmp_file" 2>&1
    local status=$?
    set -e

    local output
    output="$(cat "$tmp_file")"
    rm -f "$tmp_file"

    local summary
    summary="$(printf "%s\n" "$output" | awk '/^Status:/ {sub(/^Status:[[:space:]]*/, ""); print; found=1} END {if (!found) print "See detailed output."}' | tail -1)"
    local label
    case "$summary" in
        PASS|WARN|SKIP|FAIL)
            label="$summary"
            ;;
        *)
            if [[ "$status" -eq 0 ]]; then
                label="PASS"
            else
                label="FAIL"
            fi
            ;;
    esac
    add_check_row "$check_name" "$label" "$summary"

    detailed_sections+=("## $check_name"$'\n\n```text\n'"$output"$'\n```')
    return "$status"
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
        $2 && trim($2) == field { print trim($3); exit }
    ' "$file_path"
}

add_failed_gate() {
    local name="$1"
    local note="$2"
    local blocker="$3"
    add_check_row "$name" "FAIL" "$note"
    add_blocker "$blocker"
}

require_physical_absolute_input() {
    local path_value="$1"
    local expected_kind="$2"
    [[ "$path_value" = /* ]] || return 1
    [[ ! -L "$path_value" ]] || return 1
    case "$expected_kind" in
        file) [[ -f "$path_value" && -s "$path_value" ]] ;;
        directory) [[ -d "$path_value" ]] ;;
        *) return 1 ;;
    esac
}

collect_v11_openspec_gates() {
    local change tasks_file summary total complete remaining status note
    openspec_progress_by_change=()
    openspec_remaining_tasks=()
    openspec_progress_total=0
    openspec_progress_complete=0
    openspec_progress_remaining=0

    for change in "${v11_changes[@]}"; do
        tasks_file="$REPO_ROOT/openspec/changes/$change/tasks.md"
        if [[ ! -f "$tasks_file" ]]; then
            add_failed_gate \
                "OpenSpec $change" \
                "Tasks file is missing." \
                "OpenSpec change $change is missing its task file."
            openspec_progress_by_change+=("$change" "0" "0" "0")
            continue
        fi

        summary="$(python3 - "$tasks_file" <<'PY'
import re
import sys

pattern = re.compile(r"^- \[([ xX])\] ([0-9]+(?:\.[0-9]+)+) (.+)$")
tasks = []
marker = None
marker_len = 0
for raw in open(sys.argv[1], encoding="utf-8"):
    line = raw.rstrip("\r\n")
    if marker:
        if re.match(rf"^ {{0,3}}{re.escape(marker)}{{{marker_len},}}[ \t]*$", line):
            marker = None
        continue
    fence = re.match(r"^ {0,3}((?:\x60){3,}|~{3,})", line)
    if fence:
        marker = fence.group(1)[0]
        marker_len = len(fence.group(1))
        continue
    match = pattern.match(line)
    if match:
        tasks.append((match.group(1).lower() == "x", match.group(2), match.group(3)))
print(len(tasks), sum(done for done, _, _ in tasks))
for done, task_id, description in tasks:
    if not done:
        print(f"{task_id}\t{description}")
PY
)"
        read -r total complete <<<"$(printf '%s\n' "$summary" | head -1)"
        total="${total:-0}"
        complete="${complete:-0}"
        remaining=$((total - complete))
        openspec_progress_by_change+=("$change" "$complete" "$total" "$remaining")
        openspec_progress_total=$((openspec_progress_total + total))
        openspec_progress_complete=$((openspec_progress_complete + complete))
        openspec_progress_remaining=$((openspec_progress_remaining + remaining))
        while IFS= read -r line; do
            [[ -n "$line" ]] && openspec_remaining_tasks+=("$change:$line")
        done < <(printf '%s\n' "$summary" | tail -n +2)

        status="PASS"
        note="$complete/$total tasks complete."
        if [[ "$total" -eq 0 || "$remaining" -gt 0 ]]; then
            status="FAIL"
            add_blocker "OpenSpec change $change has $remaining incomplete Definition of Done task(s)."
        fi

        local openspec_cli=( )
        if command -v openspec >/dev/null 2>&1; then
            openspec_cli=(openspec)
        elif [[ -f /Users/peibin/.npm/_npx/abab5bd700860149/node_modules/@fission-ai/openspec/bin/openspec.js ]]; then
            openspec_cli=(node /Users/peibin/.npm/_npx/abab5bd700860149/node_modules/@fission-ai/openspec/bin/openspec.js)
        fi
        if [[ "${#openspec_cli[@]}" -eq 0 ]]; then
            status="FAIL"
            note+=" Strict validator is unavailable."
            add_blocker "Strict OpenSpec validation is unavailable for $change."
        elif ! "${openspec_cli[@]}" validate "$change" --strict >/dev/null 2>&1; then
            status="FAIL"
            note+=" Strict validation failed."
            add_blocker "Strict OpenSpec validation failed for $change."
        else
            note+=" Strict validation passed."
        fi
        add_check_row "OpenSpec $change" "$status" "$note"
    done

    if [[ "$openspec_progress_remaining" -gt 0 ]]; then
        add_failed_gate \
            "Definition of Done" \
            "$openspec_progress_remaining V1.1 task checkbox(es) remain incomplete and are not covered by a named waiver." \
            "Definition of Done has unchecked non-waived V1.1 tasks."
    else
        add_check_row "Definition of Done" "PASS" "Every V1.1 task checkbox is complete."
    fi
}

decision_status() {
    local decision_id="$1"
    awk -F'|' -v id="$decision_id" '
            function trim(v) { gsub(/^[[:space:]]+|[[:space:]]+$/, "", v); return v }
            trim($2) == id { print trim($3); exit }
        ' "$REPO_ROOT/docs/planning/PENDING_DECISIONS.md"
}

verify_decision_scope() {
    local decision_id="$1"
    local requested_scope="$2"
    local expected_scope status
    case "$decision_id" in
        PD-014) expected_scope="search-v2-memory-semantics" ;;
        PD-015) expected_scope="v1.1-feature-manual-qa" ;;
        PD-016) expected_scope="application-rule-removal-semantics" ;;
        PD-017) expected_scope="historical-tdd-chronology" ;;
        PD-018) expected_scope="supported-macos-14-15" ;;
        PD-019) return 1 ;; # Cleanup ownership and attested XCTest evidence are security/evidence gates, not waivable here.
        *) return 1 ;;
    esac
    [[ "$requested_scope" == "$expected_scope" ]] || return 1
    status="$(decision_status "$decision_id")"
    [[ "$status" == "已豁免（$expected_scope）" ]]
}

collect_product_decision_gates() {
    local decision_id status expected_scope
    for decision_id in PD-014 PD-015 PD-016 PD-017 PD-018 PD-019; do
        status="$(decision_status "$decision_id")"
        case "$decision_id" in
            PD-014) expected_scope="search-v2-memory-semantics" ;;
            PD-015) expected_scope="v1.1-feature-manual-qa" ;;
            PD-016) expected_scope="application-rule-removal-semantics" ;;
            PD-017) expected_scope="historical-tdd-chronology" ;;
            PD-018) expected_scope="supported-macos-14-15" ;;
            PD-019) expected_scope="non-waivable-security-and-attestation" ;;
        esac
        if [[ -z "$status" ]]; then
            add_failed_gate "Product decision $decision_id" "Decision row is missing." "$decision_id is missing from the pending-decision register."
        elif [[ "$status" == "待决策" ]]; then
            add_failed_gate "Product decision $decision_id" "Status is unresolved: 待决策." "$decision_id remains unresolved."
        elif [[ "$decision_id" != "PD-019" ]] && verify_decision_scope "$decision_id" "$expected_scope"; then
            add_check_row "Product decision $decision_id" "PASS" "Exact scoped waiver recorded: $expected_scope."
        elif [[ "$decision_id" == "PD-019" && "$status" == "已解决" \
            && "$upgrade_evidence_verified" -eq 1 \
            && "$cleanup_ownership_attested" -eq 1 \
            && "$complete_xctest_verified" -eq 1 ]]; then
            add_check_row \
                "Product decision PD-019" \
                "PASS" \
                "已解决 is accepted only with independent upgrade, cleanup-ownership, and attested XCTest evidence."
        elif [[ "$decision_id" == "PD-019" ]]; then
            add_failed_gate \
                "Product decision PD-019" \
                "PD-019 is a non-waivable security and attestation gate; status/evidence are incomplete (${status:-empty})." \
                "PD-019 remains unresolved until independent upgrade, cleanup-ownership, and attested XCTest evidence are all present."
        elif [[ "$status" == 已豁免* ]]; then
            add_failed_gate "Product decision $decision_id" "Waiver scope is absent, wrong, or forbidden: $status." "$decision_id does not have its exact permitted scoped waiver."
        elif [[ "$status" == "已决策" || "$status" == "已解决" ]]; then
            add_check_row "Product decision $decision_id" "PASS" "Status is $status."
        else
            add_failed_gate "Product decision $decision_id" "Unrecognized status: ${status:-empty}." "$decision_id has no structurally recognized decision or exact waiver."
        fi
    done
}

verify_developer_id_app() {
    local app_path="$1"
    local codesign_output authority signature team_identifier

    codesign_output="$(codesign -dvvv "$app_path" 2>&1 || true)"
    authority="$(printf '%s\n' "$codesign_output" | awk -F= '/^Authority=/ {print $2; exit}')"
    signature="$(printf '%s\n' "$codesign_output" | awk -F= '/^Signature=/ {print $2; exit}')"
    team_identifier="$(printf '%s\n' "$codesign_output" | awk -F= '/^TeamIdentifier=/ {print $2; exit}')"

    if [[ "$signature" == "adhoc" || "$authority" != "Developer ID Application:"* \
        || -z "$team_identifier" || "$team_identifier" == "not set" ]]; then
        echo "Developer ID Application signature is missing or invalid."
        echo "Status: FAIL"
        return 1
    fi
    if ! codesign --verify --deep --strict "$app_path" >/dev/null 2>&1; then
        echo "Strict code-signature verification failed."
        echo "Status: FAIL"
        return 1
    fi

    echo "Developer ID Application signature and Team ID verified."
    echo "Status: PASS"
}

verify_notarized_app() {
    local app_path="$1"
    local output command_status

    set +e
    output="$(spctl --assess --type execute --verbose=4 "$app_path" 2>&1)"
    command_status=$?
    set -e
    if [[ "$command_status" -ne 0 ]] \
        || ! printf '%s\n' "$output" | grep -Fq 'source=Notarized Developer ID'; then
        echo "spctl did not accept the app as Notarized Developer ID."
        echo "Status: FAIL"
        return 1
    fi

    echo "spctl accepted the app as Notarized Developer ID."
    echo "Status: PASS"
}

verify_upgrade_evidence() {
    local record_path="$1"
    local section_text scenario
    local required_scenarios=(
        "V1.0.5 baseline captured"
        "Manual update check"
        "Automatic update prompt"
        "Download, install, and restart"
        "History and favorites preserved"
        "Settings and shortcut preserved"
    )

    if [[ ! -f "$record_path" ]]; then
        echo "Upgrade evidence record is missing."
        echo "Status: WARN"
        return 1
    fi
    section_text="$(awk '
        /^## V1\.0\.5 → V1\.1\.0 Upgrade Evidence$/ {in_section=1; next}
        in_section && /^## / {exit}
        in_section {print}
    ' "$record_path")"
    if [[ -z "$section_text" ]]; then
        echo "Upgrade evidence section is missing."
        echo "Status: WARN"
        return 1
    fi

    for scenario in "${required_scenarios[@]}"; do
        if ! printf '%s\n' "$section_text" \
            | grep -F "| $scenario |" \
            | grep -Fq '| ✅ Pass |'; then
            echo "Upgrade evidence is incomplete for: $scenario"
            echo "Status: WARN"
            return 1
        fi
    done

    echo "All required V1.0.5 → V1.1.0 upgrade scenarios contain direct pass evidence."
    echo "Status: PASS"
}

verify_cleanup_ownership_evidence() {
    local evidence_dir="$1"
    local attestation="$evidence_dir/cleanup-ownership-attestation.json"
    local metadata="$evidence_dir/upgrade-evidence.plist"
    local producer="$evidence_dir/.upgrade-evidence-produced"
    require_physical_absolute_input "$attestation" file || return 1
    require_physical_absolute_input "$metadata" file || return 1
    require_physical_absolute_input "$producer" file || return 1
    /usr/bin/python3 - "$attestation" "$candidate_commit" <<'PY'
import json
import re
import sys

path, expected_commit = sys.argv[1:]
try:
    with open(path, encoding="utf-8") as source:
        payload = json.load(source)
except (OSError, UnicodeDecodeError, json.JSONDecodeError):
    raise SystemExit(1)
required = {
    "schemaVersion", "candidateCommit", "status", "owner", "stagePath",
    "stageDevice", "createdInode", "removedOnlyOwnedPath", "replacementRejected",
    "evidenceRunID", "producerMarkerSha256", "attachment", "attachmentTreeSha256",
    "replacementFixtureSha256", "testIdentifier"
}
if set(payload) != required \
        or payload["schemaVersion"] != 1 \
        or payload["candidateCommit"] != expected_commit \
        or payload["status"] != "PASS" \
        or not isinstance(payload["owner"], str) or not payload["owner"] \
        or not isinstance(payload["stagePath"], str) or not payload["stagePath"].startswith("/private/tmp/") \
        or not isinstance(payload["stageDevice"], int) or isinstance(payload["stageDevice"], bool) or payload["stageDevice"] <= 0 \
        or not isinstance(payload["createdInode"], int) or isinstance(payload["createdInode"], bool) \
        or payload["createdInode"] <= 0 \
        or payload["removedOnlyOwnedPath"] is not True \
        or payload["replacementRejected"] is not True \
        or not isinstance(payload["evidenceRunID"], str) or not payload["evidenceRunID"] \
        or not isinstance(payload["producerMarkerSha256"], str) or not re.fullmatch(r"[0-9a-f]{64}", payload["producerMarkerSha256"]) \
        or not isinstance(payload["attachment"], str) or payload["attachment"] != "focused-upgrade-tests.xcresult" \
        or not isinstance(payload["attachmentTreeSha256"], str) or not re.fullmatch(r"[0-9a-f]{64}", payload["attachmentTreeSha256"]) \
        or not isinstance(payload["replacementFixtureSha256"], str) or not re.fullmatch(r"[0-9a-f]{64}", payload["replacementFixtureSha256"]) \
        or not isinstance(payload["testIdentifier"], str) or "cleanup" not in payload["testIdentifier"].casefold() or "race" not in payload["testIdentifier"].casefold():
    raise SystemExit(1)
PY
    local expected_run_id producer_digest attachment_path
    expected_run_id="$(/usr/bin/plutil -extract evidenceRunID raw -o - -- "$metadata" 2>/dev/null || true)"
    [[ -n "$expected_run_id" ]] || return 1
    producer_digest="$(/usr/bin/shasum -a 256 "$producer" | awk '{print $1}')"
    attachment_path="$evidence_dir/focused-upgrade-tests.xcresult"
    [[ -d "$attachment_path" && ! -L "$attachment_path" ]] || return 1
    /usr/bin/python3 - "$attestation" "$expected_run_id" "$producer_digest" "$attachment_path" "$REPO_ROOT/scripts/release-candidate-app-tree-digest.py" <<'PY'
import hashlib
import json
import os
import subprocess
import sys

attestation, expected_run, expected_producer, attachment, digest_tool = sys.argv[1:]
payload = json.load(open(attestation, encoding="utf-8"))
if payload["evidenceRunID"] != expected_run or payload["producerMarkerSha256"] != expected_producer:
    raise SystemExit(1)
actual_tree = subprocess.check_output([digest_tool, attachment], text=True).strip()
if payload["attachmentTreeSha256"] != actual_tree:
    raise SystemExit(1)
PY
}

collect_openspec_progress() {
    local tasks_file="$REPO_ROOT/openspec/changes/$openspec_change/tasks.md"
    local cli_output cli_error cli_note="" check_status="PASS"

    if [[ ! -f "$tasks_file" ]]; then
        add_check_row "OpenSpec progress" "FAIL" "Tasks file is missing for change $openspec_change."
        add_blocker "OpenSpec tasks file is missing for selected change $openspec_change."
        return
    fi

    openspec_summary=()
    while IFS= read -r line; do
        openspec_summary+=("$line")
    done < <(python3 - "$tasks_file" <<'PY'
import re
import sys

task_pattern = re.compile(r"^- \[([ xX])\] ([0-9]+(?:\.[0-9]+)+) (.+)$")
tasks = []
fence_marker = None
fence_length = 0
with open(sys.argv[1], encoding="utf-8") as handle:
    for raw_line in handle:
        line = raw_line.rstrip("\r\n")
        if fence_marker is not None:
            closing_pattern = rf"^ {{0,3}}{re.escape(fence_marker)}{{{fence_length},}}[ \t]*$"
            if re.match(closing_pattern, line):
                fence_marker = None
                fence_length = 0
            continue

        fence_match = re.match(r"^ {0,3}((?:\x60){3,}|~{3,})(.*)$", line)
        if fence_match:
            marker_run = fence_match.group(1)
            fence_marker = marker_run[0]
            fence_length = len(marker_run)
            continue

        match = task_pattern.match(line)
        if match:
            tasks.append(
                {
                    "done": match.group(1).lower() == "x",
                    "id": match.group(2),
                    "description": match.group(3),
                }
            )

complete = sum(task["done"] for task in tasks)
print(len(tasks))
print(complete)
print(len(tasks) - complete)
for task in tasks:
    if not task["done"]:
        print(f"{task['id']}\t{task['description']}")
PY
    )

    openspec_progress_total="${openspec_summary[0]:-0}"
    openspec_progress_complete="${openspec_summary[1]:-0}"
    openspec_progress_remaining="${openspec_summary[2]:-0}"
    openspec_remaining_tasks=()

    if [[ "$openspec_progress_total" -eq 0 ]]; then
        add_check_row "OpenSpec progress" "FAIL" "No task checkboxes were found for change $openspec_change."
        add_blocker "Selected OpenSpec change $openspec_change has no readable Markdown tasks."
        return
    fi

    local index
    for ((index = 3; index < ${#openspec_summary[@]}; index++)); do
        openspec_remaining_tasks+=("${openspec_summary[$index]}")
    done

    cli_output="$(mktemp)"
    cli_error="$(mktemp)"
    if ! command -v openspec >/dev/null 2>&1; then
        check_status="WARN"
        cli_note=" openspec CLI is not available."
        add_warning "openspec CLI is not available; Markdown progress for $openspec_change was included, but final readiness requires the CLI check."
    elif ! openspec instructions apply --change "$openspec_change" --json >"$cli_output" 2>"$cli_error"; then
        check_status="WARN"
        cli_note=" openspec CLI could not validate the selected change."
        add_warning "OpenSpec CLI could not validate change $openspec_change; inspect the selected change manually."
        detailed_sections+=("## OpenSpec CLI"$'\n\n```text\n'"$(cat "$cli_error")"$'\n```')
    fi
    rm -f "$cli_output" "$cli_error"

    if [[ "$openspec_progress_remaining" -gt 0 ]]; then
        check_status="WARN"
        add_warning "OpenSpec change $openspec_change still has $openspec_progress_remaining pending tasks."
    fi

    if [[ "$openspec_progress_remaining" -eq 0 ]]; then
        add_check_row \
            "OpenSpec progress" \
            "$check_status" \
            "$openspec_progress_complete/$openspec_progress_total tasks complete for $openspec_change.$cli_note"
    else
        add_check_row \
            "OpenSpec progress" \
            "$check_status" \
            "$openspec_progress_complete/$openspec_progress_total tasks complete for $openspec_change; $openspec_progress_remaining remaining.$cli_note"
    fi
}

verify_exact_evidence_digest() {
    local path_value="$1"
    local expected_digest="$2"
    local actual_digest
    [[ "$expected_digest" =~ ^[0-9a-f]{64}$ ]] || return 1
    if [[ -f "$path_value" && ! -L "$path_value" ]]; then
        actual_digest="$(/usr/bin/shasum -a 256 "$path_value" | awk '{print $1}')"
    elif [[ -d "$path_value" && ! -L "$path_value" ]]; then
        actual_digest="$("$REPO_ROOT/scripts/release-candidate-app-tree-digest.py" "$path_value")"
    else
        return 1
    fi
    [[ "$actual_digest" == "$expected_digest" ]]
}

verify_evidence_contract() {
    local kind="$1"
    local evidence_path="$2"
    require_physical_absolute_input "$evidence_path" file || return 1
    [[ "$candidate_commit" =~ ^[0-9a-f]{40}$ ]] || return 1
    /usr/bin/python3 - "$kind" "$evidence_path" "$candidate_commit" "$REPO_ROOT" <<'PY'
import hashlib
import json
import os
import plistlib
import re
import subprocess
import sys

kind, evidence_path, expected_commit, repository = sys.argv[1:]
HEX64 = re.compile(r"[0-9a-f]{64}\Z")

def fail(message):
    print(message, file=sys.stderr)
    raise SystemExit(1)

def exact_keys(value, keys, label):
    if not isinstance(value, dict) or set(value) != set(keys):
        fail(f"{label} has a missing or unexpected field")

def physical(path, directory=False):
    if not isinstance(path, str) or not os.path.isabs(path) or os.path.islink(path):
        fail("evidence attachment must be an absolute physical path")
    predicate = os.path.isdir if directory else os.path.isfile
    if not predicate(path):
        fail("evidence attachment is missing")
    return path

def file_digest(path):
    digest = hashlib.sha256()
    with open(path, "rb") as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()

def tree_digest(path):
    return subprocess.check_output(
        [os.path.join(repository, "scripts/release-candidate-app-tree-digest.py"), path],
        text=True,
    ).strip()

def verify_digest(path, expected, directory=False):
    if not isinstance(expected, str) or not HEX64.fullmatch(expected):
        fail("evidence digest is malformed")
    actual = tree_digest(physical(path, True)) if directory else file_digest(physical(path))
    if actual != expected:
        fail("evidence attachment digest mismatch")

def recursively_find_numbers(value, names):
    found = []
    if isinstance(value, dict):
        for key, child in value.items():
            normalized = re.sub(r"[^a-z]", "", key.casefold())
            if normalized in names and isinstance(child, (int, float)) and not isinstance(child, bool):
                found.append(child)
            found.extend(recursively_find_numbers(child, names))
    elif isinstance(value, list):
        for child in value:
            found.extend(recursively_find_numbers(child, names))
    return found

def verify_xcresult(path, digest, expected_total=None):
    verify_digest(path, digest, True)
    completed = subprocess.run(
        ["/usr/bin/xcrun", "xcresulttool", "get", "test-results", "summary", "--path", path],
        check=False,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
    )
    if completed.returncode != 0:
        fail("xcresulttool rejected the retained result bundle")
    try:
        summary = json.loads(completed.stdout)
    except json.JSONDecodeError:
        fail("xcresulttool summary is not JSON")
    failures = recursively_find_numbers(summary, {"failedtests", "failurecount", "failures"})
    totals = recursively_find_numbers(summary, {"totaltestcount", "testcount", "tests"})
    if not totals or max(totals) <= 0 or any(value != 0 for value in failures):
        fail("xcresult does not prove a non-empty zero-failure test run")
    if expected_total is not None and expected_total not in totals:
        fail("declared test count does not match xcresult")

with open(evidence_path, encoding="utf-8") as source:
    try:
        payload = json.load(source)
    except (json.JSONDecodeError, UnicodeDecodeError):
        fail("evidence must be strict UTF-8 JSON")

common = {"schemaVersion", "kind", "candidateCommit", "status"}
if payload.get("schemaVersion") != 1 or payload.get("kind") != kind:
    fail("evidence schema identity mismatch")
if payload.get("candidateCommit") != expected_commit or payload.get("status") != "PASS":
    fail("evidence is not a PASS for the exact candidate commit")

if kind == "supported-macos":
    exact_keys(payload, common | {"runs"}, kind)
    runs = payload["runs"]
    if not isinstance(runs, list) or len(runs) != 2 or [run.get("macOS") for run in runs if isinstance(run, dict)] != ["14", "15"]:
        fail("supported-macOS evidence must contain one uniquely ordered run for macOS 14 and 15")
    for run in runs:
        exact_keys(run, {"macOS", "status", "command", "exitCode", "xcresult", "xcresultTreeSha256", "hostname", "swVers", "scheme", "destination", "xcresultTarget"}, "macOS run")
        if not isinstance(run["hostname"], str) or not run["hostname"].strip():
            fail("supported-macOS run has no host identity")
        if not isinstance(run["swVers"], str) or not run["swVers"].startswith(run["macOS"] + "."):
            fail("supported-macOS run sw_vers identity does not match its macOS label")
        if run["scheme"] != "MacPasteHistory" or run["destination"] != "platform=macOS,arch=arm64":
            fail("supported-macOS project scheme or destination is not exact")
        if run["xcresultTarget"] != run["xcresult"]:
            fail("supported-macOS xcresult target does not match the retained bundle")
        if run["status"] != "PASS" or run["exitCode"] != 0:
            fail("supported-macOS command did not pass")
        command = run["command"]
        if "xcodebuild" not in command or "-scheme MacPasteHistory" not in command or " test" not in command:
            fail("supported-macOS command does not prove XCTest")
        if "sw_vers -productVersion" not in command or "sw_vers -buildVersion" not in command:
            fail("supported-macOS command does not capture sw_vers identity")
        if "-destination platform=macOS,arch=arm64" not in command and "-destination 'platform=macOS,arch=arm64'" not in command:
            fail("supported-macOS command does not use the exact destination")
        if "-resultBundlePath" not in command or run["xcresult"] not in command:
            fail("supported-macOS command does not target the retained xcresult")
        verify_xcresult(run["xcresult"], run["xcresultTreeSha256"])
elif kind == "coverage":
    exact_keys(payload, common | {"command", "exitCode", "xcresult", "xcresultTreeSha256", "xccovReport", "xccovReportSha256", "changedLinesReport", "changedLinesReportSha256", "coveredExecutableLines", "executableLines", "percentage"}, kind)
    if payload["exitCode"] != 0 or "-enableCodeCoverage YES" not in payload["command"]:
        fail("coverage command is not a successful coverage-enabled XCTest run")
    verify_xcresult(payload["xcresult"], payload["xcresultTreeSha256"])
    verify_digest(payload["xccovReport"], payload["xccovReportSha256"])
    verify_digest(payload["changedLinesReport"], payload["changedLinesReportSha256"])
    actual_xccov = subprocess.check_output(["/usr/bin/xcrun", "xccov", "view", "--report", "--json", payload["xcresult"]])
    if actual_xccov != open(payload["xccovReport"], "rb").read():
        fail("retained xccov report is not an exact export of the xcresult")
    try:
        with open(payload["changedLinesReport"], encoding="utf-8") as source:
            changed_report = json.load(source)
    except (OSError, UnicodeDecodeError, json.JSONDecodeError):
        fail("changed-lines report is not strict UTF-8 JSON")
    if not isinstance(changed_report, dict) or changed_report.get("schemaVersion") != 1 \
            or changed_report.get("candidateCommit") != expected_commit \
            or not re.fullmatch(r"[0-9a-f]{40}", str(changed_report.get("baseCommit", ""))) \
            or changed_report.get("repository") != os.path.realpath(repository) \
            or changed_report.get("diffCommand") != f"git diff --no-ext-diff --unified=0 {changed_report.get('baseCommit')}...{expected_commit} -- '*.swift'" \
            or not isinstance(changed_report.get("files"), list) or not changed_report["files"]:
        fail("changed-lines report is not bound to the exact candidate commit")

    base_commit = changed_report["baseCommit"]
    try:
        changed_paths = subprocess.check_output(
            ["git", "-C", repository, "diff", "--name-only", "--no-ext-diff", f"{base_commit}...{expected_commit}", "--", "*.swift"],
            text=True,
        ).splitlines()
    except subprocess.CalledProcessError:
        fail("changed-lines base or candidate commit cannot be resolved")
    changed_paths = {
        path for path in changed_paths
        if path.endswith(".swift")
        and not any(marker in path for marker in ("/Tests/", "/TestSupport/", "/UITests/"))
        and not path.startswith("Tests/")
    }

    # The retained changed-lines report carries only the changed line set.  Its
    # numerator/denominator are deliberately ignored: recompute both from its
    # line arrays and then cross-check those arrays against the raw xccov export.
    changed_files = {}
    for changed_file in changed_report["files"]:
        exact_keys(changed_file, {"path", "executableLines", "coveredLines"}, "changed-lines file")
        path = changed_file["path"]
        executable = changed_file["executableLines"]
        covered = changed_file["coveredLines"]
        if not isinstance(path, str) or not path or not isinstance(executable, list) or not isinstance(covered, list):
            fail("changed-lines file has invalid line arrays")
        if path not in changed_paths or not path.endswith(".swift") \
                or any(marker in path for marker in ("/Tests/", "/TestSupport/", "/UITests/")) \
                or not os.path.isfile(os.path.join(repository, path)):
            fail("changed-lines report contains a non-production Swift path outside the git diff")
        if any(not isinstance(line, int) or isinstance(line, bool) or line <= 0 for line in executable + covered):
            fail("changed-lines report contains invalid line numbers")
        if len(set(executable)) != len(executable) or len(set(covered)) != len(covered) \
                or not set(covered).issubset(set(executable)):
            fail("changed-lines report has duplicate or uncovered lines outside the executable set")
        changed_files[path] = (set(executable), set(covered))
    if len(changed_files) != len(changed_report["files"]):
        fail("changed-lines report contains duplicate file paths")
    if set(changed_files) != changed_paths:
        fail("changed-lines report does not cover exactly the production Swift paths from git diff")

    try:
        xccov_report = json.loads(actual_xccov.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError):
        fail("xccov report is not strict UTF-8 JSON")
    xccov_files = {}
    def collect_xccov_files(value):
        if isinstance(value, dict):
            path = value.get("path")
            executable = value.get("executableLines")
            covered = value.get("coveredLines")
            if isinstance(path, str) and isinstance(executable, list) and isinstance(covered, list):
                xccov_files[path] = (set(executable), set(covered))
            for child in value.values():
                collect_xccov_files(child)
        elif isinstance(value, list):
            for child in value:
                collect_xccov_files(child)
    collect_xccov_files(xccov_report)
    total = 0
    covered = 0
    for path, (changed_executable, changed_covered) in changed_files.items():
        matches = [value for xccov_path, value in xccov_files.items()
                   if xccov_path == path or xccov_path.endswith("/" + path)]
        if len(matches) != 1:
            fail("changed executable file is absent or ambiguous in the retained xccov report")
        actual_executable, actual_covered = matches[0]
        if not changed_executable.issubset(actual_executable) or not changed_covered.issubset(actual_covered):
            fail("changed-lines report is inconsistent with the retained xccov report")
        total += len(changed_executable)
        covered += len(changed_covered)
    reported_covered, reported_total, percentage = payload["coveredExecutableLines"], payload["executableLines"], payload["percentage"]
    if reported_covered != covered or reported_total != total or total <= 0:
        fail("coverage numerator or denominator does not match recomputed changed executable lines")
    if not isinstance(percentage, (int, float)) or isinstance(percentage, bool) or abs(percentage - covered * 100 / total) > 0.000001 or percentage < 80:
        fail("differential coverage is inconsistent or below 80 percent")
elif kind == "scale":
    exact_keys(payload, common | {"command", "exitCode", "producer", "evidenceRunID", "results", "resultsSha256", "rawOutput", "rawOutputSha256", "fixture", "fixtureSha256", "tiers"}, kind)
    if payload["exitCode"] != 0 or not payload["command"].startswith("MACPASTE_FTS_TIERS=10k,50k,100k scripts/run-fts-scale-matrix.sh"):
        fail("scale evidence command is not the fixed release matrix")
    if payload["producer"] != "scripts/run-fts-scale-matrix.sh" or not isinstance(payload["evidenceRunID"], str) or not payload["evidenceRunID"]:
        fail("scale evidence producer or run identity is missing")
    verify_digest(payload["results"], payload["resultsSha256"])
    verify_digest(payload["rawOutput"], payload["rawOutputSha256"])
    verify_digest(payload["fixture"], payload["fixtureSha256"], os.path.isdir(payload["fixture"]))
    try:
        with open(payload["results"], encoding="utf-8") as source:
            results_payload = json.load(source)
    except (OSError, UnicodeDecodeError, json.JSONDecodeError):
        fail("retained scale results are not strict UTF-8 JSON")
    if not isinstance(results_payload, dict) \
            or results_payload.get("schemaVersion") != 1 \
            or results_payload.get("kind") != "scale" \
            or results_payload.get("candidateCommit") != expected_commit \
            or results_payload.get("command") != payload["command"] \
            or results_payload.get("producer") != payload["producer"] \
            or results_payload.get("evidenceRunID") != payload["evidenceRunID"] \
            or results_payload.get("rawOutput") != payload["rawOutput"] \
            or results_payload.get("rawOutputSha256") != payload["rawOutputSha256"] \
            or results_payload.get("fixture") != payload["fixture"] \
            or results_payload.get("fixtureSha256") != payload["fixtureSha256"] \
            or not isinstance(results_payload.get("tiers"), list):
        fail("retained scale results are not bound to the exact candidate command and commit")
    if results_payload["tiers"] != payload["tiers"]:
        fail("scale evidence tiers do not match the retained results content")
    tiers = results_payload["tiers"]
    if not isinstance(tiers, list) or [tier.get("rows") for tier in tiers if isinstance(tier, dict)] != [10000, 50000, 100000]:
        fail("scale evidence does not contain exact 10k/50k/100k tiers")
    for tier in tiers:
        exact_keys(tier, {"rows", "status", "journalMode", "searchP95Ms", "limitMs", "peakRssBytes", "correctness", "cancellation", "migration", "rebuild"}, "scale tier")
        if tier["status"] != "PASS" or tier["journalMode"] != "DELETE" or any(tier[field] != "PASS" for field in ("correctness", "cancellation", "migration", "rebuild")):
            fail("scale tier did not pass every semantic gate")
        if not (isinstance(tier["searchP95Ms"], (int, float)) and 0 <= tier["searchP95Ms"] <= tier["limitMs"]):
            fail("scale latency is invalid or exceeds its tier limit")
        if not isinstance(tier["peakRssBytes"], int) or isinstance(tier["peakRssBytes"], bool) or tier["peakRssBytes"] <= 0:
            fail("scale tier lacks positive peak RSS evidence")
elif kind == "full-xctest":
    exact_keys(payload, common | {"command", "exitCode", "xcresult", "xcresultTreeSha256", "testCount", "failureCount", "skippedCount"}, kind)
    if payload["exitCode"] != 0 or payload["failureCount"] != 0 or not isinstance(payload["testCount"], int) or payload["testCount"] <= 0:
        fail("complete XCTest evidence is not a non-empty zero-failure run")
    command = payload["command"]
    if "xcodebuild" not in command or "-scheme MacPasteHistory" not in command or " test" not in command:
        fail("complete XCTest command is incomplete")
    verify_xcresult(payload["xcresult"], payload["xcresultTreeSha256"], payload["testCount"])
elif kind in {"debug-build", "universal-release-build"}:
    exact_keys(payload, common | {"command", "exitCode", "configuration", "app", "appTreeSha256", "bundleIdentifier", "version", "build", "architectures"}, kind)
    expected_configuration = "Debug" if kind == "debug-build" else "Release"
    expected_architectures = {"arm64"} if kind == "debug-build" else {"arm64", "x86_64"}
    if payload["exitCode"] != 0 or payload["configuration"] != expected_configuration or set(payload["architectures"]) != expected_architectures:
        fail("build configuration or declared architectures are invalid")
    if "xcodebuild" not in payload["command"] or f"-configuration {expected_configuration}" not in payload["command"] or " build" not in payload["command"]:
        fail("build command does not prove the required configuration")
    app = physical(payload["app"], True)
    verify_digest(app, payload["appTreeSha256"], True)
    plist_path = os.path.join(app, "Contents", "Info.plist")
    with open(physical(plist_path), "rb") as source:
        plist = plistlib.load(source)
    if (plist.get("CFBundleIdentifier"), plist.get("CFBundleShortVersionString"), str(plist.get("CFBundleVersion"))) != ("com.peibin.MacPasteHistory", "1.1.0", "8"):
        fail("build app identity is not V1.1.0 (8)")
    executable = physical(os.path.join(app, "Contents", "MacOS", plist.get("CFBundleExecutable", "")))
    actual_architectures = set(subprocess.check_output(["/usr/bin/lipo", "-archs", executable], text=True).split())
    if actual_architectures != expected_architectures:
        fail("build executable architectures do not match the gate")
else:
    fail("unknown evidence kind")
PY
}

verify_supported_macos_evidence() {
    verify_evidence_contract "supported-macos" "$1"
}

verify_coverage_evidence() {
    verify_evidence_contract "coverage" "$1"
}

verify_scale_evidence() {
    verify_evidence_contract "scale" "$1"
}

verify_full_xctest_evidence() {
    verify_evidence_contract "full-xctest" "$1"
}

verify_build_evidence() {
    verify_evidence_contract "$1" "$2"
}

if ! require_physical_absolute_input "$candidate_manifest" file; then
    add_failed_gate "Candidate manifest" "Explicit physical manifest is missing." "Candidate manifest is missing or invalid."
else
    candidate_name="$(table_value "$candidate_manifest" "Candidate name")"
    candidate_commit="$(table_value "$candidate_manifest" "Git commit")"
    candidate_app_digest="$(table_value "$candidate_manifest" "App SHA-256")"
    candidate_zip_digest="$(table_value "$candidate_manifest" "Archive SHA-256")"
    candidate_dmg_digest="$(table_value "$candidate_manifest" "DMG SHA-256")"
    manifest_check_count="${#check_names[@]}"
    if [[ "$candidate_name" =~ ^rc\.[0-9a-f]{12}$ \
        && "$candidate_commit" =~ ^[0-9a-f]{12,40}$ \
        && "$candidate_app_digest" =~ ^[0-9a-f]{64}$ ]] \
        && run_capture "Candidate manifest" \
            "$REPO_ROOT/scripts/verify-release-qa-manifest.sh" \
            --candidate-name "$candidate_name" \
            --expected-commit "$candidate_commit" \
            "$candidate_manifest"; then
        candidate_manifest_verified=1
    else
        if [[ "${#check_names[@]}" -eq "$manifest_check_count" ]]; then
            add_check_row "Candidate manifest" "FAIL" "Manifest metadata or verification failed."
        fi
        add_blocker "Candidate manifest is missing or invalid."
    fi
fi

if ! require_physical_absolute_input "$candidate_dmg" file; then
    add_failed_gate "Candidate DMG" "Explicit physical DMG is missing." "Candidate DMG is missing or invalid."
elif [[ ! -f "$candidate_dmg.sha256" ]] \
    || ! "$REPO_ROOT/scripts/verify-exact-sha256-file.py" "$candidate_dmg" "$candidate_dmg.sha256" >/dev/null 2>&1; then
    add_failed_gate "Candidate DMG" "DMG checksum is missing, non-canonical, or invalid." "Candidate DMG checksum is invalid."
elif [[ "$candidate_manifest_verified" -ne 1 ]]; then
    add_failed_gate "Candidate DMG" "Candidate manifest did not establish trusted DMG identity." "Candidate DMG cannot be verified before its manifest."
elif run_capture "Candidate DMG" \
    "$REPO_ROOT/scripts/verify-release-dmg.sh" \
    --candidate-name "$candidate_name" \
    --expected-commit "$candidate_commit" \
    --expected-app-digest "$candidate_app_digest" \
    "$candidate_dmg"; then
    candidate_dmg_verified=1
else
    add_blocker "Candidate DMG failed checksum, layout, identity, signature, or app-tree verification."
fi

if ! require_physical_absolute_input "$candidate_zip" file; then
    add_failed_gate "Candidate ZIP" "Explicit physical ZIP is missing." "Candidate ZIP is missing or invalid."
elif [[ ! -f "$candidate_zip.sha256" ]] \
    || ! "$REPO_ROOT/scripts/verify-exact-sha256-file.py" "$candidate_zip" "$candidate_zip.sha256" >/dev/null 2>&1; then
    add_failed_gate "Candidate ZIP" "ZIP checksum is missing, non-canonical, or invalid." "Candidate ZIP checksum is invalid."
elif [[ "$candidate_manifest_verified" -ne 1 ]]; then
    add_failed_gate "Candidate ZIP" "Candidate manifest did not establish trusted ZIP identity." "Candidate ZIP cannot be verified before its manifest."
elif run_capture "Candidate ZIP" \
    "$REPO_ROOT/scripts/verify-release-qa-package.sh" \
    --candidate-name "$candidate_name" \
    "$candidate_zip"; then
    candidate_zip_verified=1
else
    add_blocker "Candidate ZIP failed checksum, identity, signature, or archive-tree verification."
fi

if [[ "$candidate_manifest_verified" -eq 1 \
    && "$candidate_zip_verified" -eq 1 \
    && "$candidate_dmg_verified" -eq 1 ]]; then
    manifest_dmg_app_digest="$(table_value "$candidate_manifest" "DMG app SHA-256")"
    manifest_source_app_digest="$(table_value "$candidate_manifest" "Source app SHA-256")"
    if [[ "$manifest_dmg_app_digest" == "$candidate_app_digest" \
        && "$manifest_source_app_digest" == "$candidate_app_digest" ]]; then
        add_check_row "Candidate artifact app identity" "PASS" "ZIP, DMG, and source app use one app-tree digest."
    else
        add_failed_gate "Candidate artifact app identity" "ZIP/DMG/source app digest mismatch." "ZIP and DMG app checksums do not identify the same application."
    fi
else
    add_check_row "Candidate artifact app identity" "SKIP" "Candidate manifest, ZIP, or DMG verification failed."
    add_blocker "ZIP/DMG app checksum consistency is unproven."
fi

if [[ "$candidate_manifest_verified" -eq 1 ]]; then
    current_full_commit="$(git rev-parse HEAD)"
    if [[ "$candidate_commit" == "$current_full_commit" ]]; then
        add_check_row "Candidate commit identity" "PASS" "Manifest is bound to the current exact commit."
    else
        add_failed_gate "Candidate commit identity" "Manifest commit does not match current HEAD." "Candidate manifest commit mismatch."
    fi
else
    add_check_row "Candidate commit identity" "SKIP" "Candidate manifest verification failed."
    add_blocker "Candidate commit identity is unproven."
fi

if ! require_physical_absolute_input "$candidate_appcast" file; then
    add_failed_gate "Candidate local appcast" "Explicit isolated local appcast is missing." "Candidate local appcast is missing or invalid."
elif [[ "$(cd "$(dirname "$candidate_appcast")" && pwd -P)/$(basename "$candidate_appcast")" == "$REPO_ROOT/docs/appcast.xml" ]]; then
    add_failed_gate "Candidate local appcast" "The public docs/appcast.xml cannot be used as the isolated RC appcast." "Candidate appcast is not isolated from the public feed."
elif [[ "$candidate_zip_verified" -ne 1 ]]; then
    add_failed_gate "Candidate local appcast" "Candidate ZIP did not establish trusted update identity." "Candidate local appcast cannot be verified before its ZIP."
else
    expected_public_key="$(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' "$REPO_ROOT/MacPasteHistory/Resources/Info.plist" 2>/dev/null || true)"
    candidate_enclosure_url="$(/usr/bin/xmllint --xpath 'string(/*[local-name()="rss"]/*[local-name()="channel"]/*[local-name()="item"]/*[local-name()="enclosure"]/@url)' "$candidate_appcast" 2>/dev/null || true)"
    candidate_zip_basename="$(basename "$candidate_zip")"
    expected_candidate_url="https://github.com/peibinliang/MacPasteHistory/releases/download/V1.1.0/$candidate_zip_basename"
    candidate_zip_actual_digest="$(/usr/bin/shasum -a 256 "$candidate_zip" | awk '{print $1}')"
    if [[ "$candidate_enclosure_url" != "$expected_candidate_url" ]]; then
        add_failed_gate "Candidate local appcast" "Appcast URL does not match the exact V1.1.0 candidate ZIP URL." "Candidate appcast URL/version/build does not identify the candidate ZIP."
    elif [[ "$candidate_zip_actual_digest" != "$candidate_zip_digest" ]]; then
        add_failed_gate "Candidate local appcast" "Candidate ZIP digest does not match the manifest Archive SHA-256." "Candidate appcast ZIP digest is not bound to the manifest."
    elif run_capture "Candidate local appcast" \
        "$REPO_ROOT/scripts/verify-sparkle-appcast.sh" \
        --appcast "$candidate_appcast" \
        --archive "$candidate_zip" \
        --expected-public-key "$expected_public_key" \
        --expected-version 1.1.0 \
        --expected-build 8 \
        --expected-url "$expected_candidate_url"; then
        :
    else
        add_blocker "Candidate local appcast failed isolated Sparkle verification."
    fi
fi

public_appcast_baseline_commit="6675a9b5d345d8c119de03099f318784383ea4b0"
public_appcast_candidate_commit="$(git rev-parse HEAD)"
if [[ "$candidate_commit" =~ ^[0-9a-f]{40}$ ]]; then
    public_appcast_candidate_commit="$candidate_commit"
fi
if ! run_capture "Public appcast drift" \
    "$REPO_ROOT/scripts/verify-v1-1-public-appcast-baseline.sh" \
    --repo-root "$REPO_ROOT" \
    --baseline-commit "$public_appcast_baseline_commit" \
    --candidate-commit "$public_appcast_candidate_commit"; then
    add_failed_gate "Public appcast drift" "Candidate commit or working-tree docs/appcast.xml differs from the fixed V1.0.5 release baseline." "Public appcast drift is forbidden during RC preparation."
else
    add_check_row "Public appcast drift" "PASS" "Candidate commit and working-tree docs/appcast.xml match the fixed V1.0.5 release baseline."
fi

if ! require_physical_absolute_input "$upgrade_evidence" directory; then
    add_failed_gate "V1.0.5 → V1.1.0 upgrade evidence" "Explicit attested upgrade evidence is missing." "V1.0.5 → V1.1.0 upgrade evidence is missing."
elif [[ "$candidate_commit" =~ ^[0-9a-f]{40}$ ]] \
    && run_capture "V1.0.5 → V1.1.0 upgrade evidence" \
        "$REPO_ROOT/scripts/verify-v1-1-upgrade-evidence.sh" \
        --expected-commit "$candidate_commit" \
        "$upgrade_evidence"; then
    upgrade_evidence_verified=1
else
    add_blocker "V1.0.5 → V1.1.0 upgrade evidence is missing, invalid, or not bound to the candidate commit."
fi

if [[ "$upgrade_evidence_verified" -eq 1 ]] \
    && run_capture "Upgrade cleanup ownership" verify_cleanup_ownership_evidence "$upgrade_evidence"; then
    cleanup_ownership_attested=1
else
    add_failed_gate "Upgrade cleanup ownership" \
        "Independent cleanup-ownership attestation is missing or invalid." \
        "Upgrade evidence cleanup ownership is not independently attested."
fi

if verify_supported_macos_evidence "$supported_macos_evidence"; then
    add_check_row "Supported macOS 14 evidence" "PASS" "Direct macOS 14 PASS evidence is present."
    add_check_row "Supported macOS 15 evidence" "PASS" "Direct macOS 15 PASS evidence is present."
else
    add_failed_gate "Supported macOS 14 evidence" "Direct macOS 14 PASS evidence is missing." "macOS 14 evidence is missing."
    add_failed_gate "Supported macOS 15 evidence" "Direct macOS 15 PASS evidence is missing." "macOS 15 evidence is missing."
fi
if verify_coverage_evidence "$coverage_evidence"; then
    add_check_row "Differential coverage" "PASS" "Retained xcresult-backed differential coverage is at least 80%."
else
    add_failed_gate "Differential coverage" "80% PASS evidence with retained xcresult is missing." "Differential coverage evidence is missing or below 80%."
fi
if verify_scale_evidence "$scale_evidence"; then
    add_check_row "Search V2 scale evidence" "PASS" "10k/50k/100k PASS evidence includes DELETE journal verification."
else
    add_failed_gate "Search V2 scale evidence" "Required 10k/50k/100k PASS/DELETE evidence is missing." "Search V2 scale evidence is missing."
fi
if verify_full_xctest_evidence "$full_xctest_evidence"; then
    complete_xctest_verified=1
    add_check_row "Complete XCTest evidence" "PASS" "A retained non-empty zero-failure complete XCTest result is bound to the candidate."
else
    add_failed_gate "Complete XCTest evidence" "Retained complete XCTest evidence is missing or invalid." "Complete XCTest evidence is missing or invalid."
fi
if verify_build_evidence "debug-build" "$debug_build_evidence"; then
    add_check_row "Debug arm64 build evidence" "PASS" "The exact candidate has a verified Debug arm64 build."
else
    add_failed_gate "Debug arm64 build evidence" "Attested Debug arm64 build evidence is missing or invalid." "Debug arm64 build evidence is missing or invalid."
fi
if verify_build_evidence "universal-release-build" "$universal_release_evidence"; then
    add_check_row "Universal Release build evidence" "PASS" "The exact candidate has a verified arm64/x86_64 Release build."
else
    add_failed_gate "Universal Release build evidence" "Attested Universal Release build evidence is missing or invalid." "Universal Release build evidence is missing or invalid."
fi

collect_v11_openspec_gates
collect_product_decision_gates

xcode_ref_args=("$REPO_ROOT/scripts/validate-xcode-file-references.sh")
if [[ "$skip_xcodegen" -eq 1 ]]; then
    xcode_ref_args+=("--skip-generate")
fi
if ! run_capture "Xcode file references" "${xcode_ref_args[@]}"; then
    add_blocker "Xcode project contains missing Swift file references."
fi

if ! run_capture "Privacy log safety" "$REPO_ROOT/scripts/scan-privacy-log-safety.sh"; then
    add_blocker "App logging may expose clipboard content or sensitive data."
fi

if ! run_capture "Privacy usage descriptions" "$REPO_ROOT/scripts/verify-privacy-usage-descriptions.sh"; then
    add_blocker "Info.plist privacy usage descriptions are missing or incomplete."
fi

if ! run_capture "Supported macOS targets" "$REPO_ROOT/scripts/verify-supported-macos-targets.sh"; then
    add_blocker "Supported macOS target declarations or QA matrix rows are inconsistent."
fi

if ! run_capture "Release version and build" "$REPO_ROOT/scripts/verify-release-version-build.sh"; then
    add_blocker "Release version or build declarations are inconsistent."
fi

if ! run_capture "Release entitlements" "$REPO_ROOT/scripts/verify-release-entitlements.sh"; then
    add_blocker "Release entitlement configuration is inconsistent or too broad."
fi

if ! run_capture "Release identity" "$REPO_ROOT/scripts/verify-release-identity.sh"; then
    add_blocker "Release bundle identity or menu-bar app declarations are inconsistent."
fi

if ! run_capture "Sparkle configuration" "$REPO_ROOT/scripts/verify-sparkle-configuration.sh"; then
    add_blocker "Sparkle version, feed, public key, service flags, or sandbox boundaries are invalid."
fi

if [[ -z "$formal_update_archive" ]]; then
    add_check_row "Formal update ZIP" "SKIP" "No --formal-update-archive provided."
    add_check_row "Embedded Sparkle framework and XPC services" "SKIP" "Formal update archive was not provided."
    add_check_row "Developer ID signature" "SKIP" "Formal update archive was not provided."
    add_check_row "Apple notarization" "SKIP" "Formal update archive was not provided."
    add_warning "Formal update ZIP, embedded Sparkle services, Developer ID signature, and notarization were not validated."
else
    require_command codesign
    require_command ditto
    require_command spctl

    if ! run_capture \
        "Formal update ZIP" \
        "$REPO_ROOT/scripts/verify-release-qa-package.sh" \
        --formal-update \
        "$formal_update_archive"; then
        add_blocker "Formal update ZIP failed checksum, identity, signature, notarization, or bundle validation."
    else
        formal_archive_verified=1
    fi

    if [[ "$formal_archive_verified" -eq 1 && -f "$formal_update_archive" ]]; then
        readiness_extract_dir="$(mktemp -d /private/tmp/macpastehistory-readiness-update.XXXXXX)"
        case "$readiness_extract_dir" in
            /private/tmp/macpastehistory-readiness-update.*) ;;
            *)
                echo "Unsafe readiness extraction directory: $readiness_extract_dir" >&2
                exit 1
                ;;
        esac
        if /usr/bin/ditto -x -k "$formal_update_archive" "$readiness_extract_dir" >/dev/null 2>&1; then
            formal_app_path="$readiness_extract_dir/粘易.app"
        fi
    fi

    if [[ "$formal_archive_verified" -eq 1 && -d "$formal_app_path" && ! -L "$formal_app_path" ]]; then
        if ! run_capture \
            "Embedded Sparkle framework and XPC services" \
            "$REPO_ROOT/scripts/verify-sparkle-release-bundle.sh" \
            "$formal_app_path"; then
            add_blocker "Formal update app is missing the required Sparkle framework or XPC services."
        fi
        if ! run_capture "Developer ID signature" verify_developer_id_app "$formal_app_path"; then
            add_blocker "Formal update app is not signed with Developer ID Application."
        fi
        if ! run_capture "Apple notarization" verify_notarized_app "$formal_app_path"; then
            add_blocker "Formal update app is not accepted by spctl as notarized."
        fi
    elif [[ "$formal_archive_verified" -eq 1 ]]; then
        add_check_row "Embedded Sparkle framework and XPC services" "FAIL" "Formal update app could not be extracted."
        add_check_row "Developer ID signature" "FAIL" "Formal update app could not be extracted."
        add_check_row "Apple notarization" "FAIL" "Formal update app could not be extracted."
        add_blocker "Formal update archive does not contain the expected 粘易.app bundle."
    else
        add_check_row "Embedded Sparkle framework and XPC services" "SKIP" "Formal update ZIP verification failed."
        add_check_row "Developer ID signature" "SKIP" "Formal update ZIP verification failed."
        add_check_row "Apple notarization" "SKIP" "Formal update ZIP verification failed."
    fi
fi

if [[ "$strict_final" -eq 0 ]]; then
    add_check_row "Strict-final distribution identity" "SKIP" "Internal RC mode does not claim final distribution readiness."
elif [[ "$allow_adhoc" -eq 1 ]]; then
    add_failed_gate \
        "Strict-final distribution identity" \
        "--allow-adhoc cannot be used with --strict-final." \
        "Strict-final release readiness cannot accept an ad-hoc candidate."
elif [[ "$candidate_manifest_verified" -ne 1 ]]; then
    add_failed_gate \
        "Strict-final distribution identity" \
        "Verified artifact identity is unavailable." \
        "Strict-final distribution identity must come from verified artifacts."
else
    candidate_signature="$(table_value "$candidate_manifest" "Signature")"
    candidate_authority="$(table_value "$candidate_manifest" "Authority")"
    candidate_team="$(table_value "$candidate_manifest" "Team ID")"
    candidate_notarization="$(table_value "$candidate_manifest" "Notarization")"
    candidate_distribution="$(table_value "$candidate_manifest" "Distribution status")"
    if [[ "$candidate_signature" == "adhoc" || "$candidate_signature" == "unknown" \
        || "$candidate_authority" != "Developer ID Application:"* \
        || -z "$candidate_team" || "$candidate_team" == "not set" \
        || "$candidate_notarization" != "accepted (Notarized Developer ID)" \
        || "$candidate_distribution" != "Formal distribution checks passed" \
        || "$formal_archive_verified" -ne 1 ]]; then
        add_failed_gate \
            "Strict-final distribution identity" \
            "Artifact reports Signature=$candidate_signature; Authority=$candidate_authority; Team=$candidate_team; Notarization=$candidate_notarization; Distribution=$candidate_distribution; formal ZIP verified=$formal_archive_verified." \
            "Strict-final requires artifact-proven Developer ID signing and notarization; flags or decision waivers cannot replace them."
    else
        add_check_row "Strict-final distribution identity" "PASS" "Verified artifacts prove Developer ID Application signing, Team identity, notarization, and formal ZIP status."
    fi
fi

if [[ -z "$previous_release_app" && -z "$expected_team_id" ]]; then
    add_check_row "Update identity continuity" "SKIP" "No previous release app and expected Team ID were provided."
    add_warning "Accessibility permission continuity across updates was not validated."
elif [[ -z "$previous_release_app" || -z "$expected_team_id" ]]; then
    add_check_row "Update identity continuity" "FAIL" "Both --previous-release-app and --expected-team-id are required."
    add_blocker "Update identity validation requires the previous release app and expected Team ID together."
elif [[ ! -d "$formal_app_path" ]]; then
    add_check_row "Update identity continuity" "FAIL" "The formal candidate app could not be extracted."
    add_blocker "Update identity continuity requires an extracted formal update candidate."
elif ! run_capture \
    "Update identity continuity" \
    "$REPO_ROOT/scripts/verify-release-update-identity.sh" \
    --previous-app "$previous_release_app" \
    --candidate-app "$formal_app_path" \
    --expected-bundle-id "com.peibin.MacPasteHistory" \
    --expected-team-id "$expected_team_id"; then
    add_blocker "Consecutive releases do not have a compatible Developer ID identity or notarized candidate."
fi

if [[ -z "$appcast_path" ]]; then
    add_check_row "Sparkle appcast" "SKIP" "No --appcast provided."
    add_warning "Sparkle appcast was not validated against a formal update ZIP."
elif [[ -z "$formal_update_archive" ]]; then
    add_check_row "Sparkle appcast" "FAIL" "--appcast also requires --formal-update-archive."
    add_blocker "Appcast validation requires the exact formal update ZIP."
else
    expected_public_key="$(
        /usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' \
            "$REPO_ROOT/MacPasteHistory/Resources/Info.plist" 2>/dev/null || true
    )"
    if ! run_capture \
        "Sparkle appcast" \
        "$REPO_ROOT/scripts/verify-sparkle-appcast.sh" \
        --appcast "$appcast_path" \
        --archive "$formal_update_archive" \
        --expected-public-key "$expected_public_key"; then
        add_blocker "Sparkle appcast failed URL, length, signature, checksum, version, bundle ID, or public-key validation."
    fi
fi

if ! run_capture "App icon assets" "$REPO_ROOT/scripts/verify-app-icon-assets.sh"; then
    add_blocker "App icon asset catalog is incomplete or has invalid PNG dimensions."
fi

if ! run_capture "Screenshot assets" "$REPO_ROOT/scripts/verify-release-screenshot-assets.sh"; then
    add_blocker "Required release screenshot assets are missing or have invalid PNG dimensions."
fi

if ! run_capture "Manual QA fixtures" "$REPO_ROOT/scripts/verify-manual-qa-fixtures.sh"; then
    add_blocker "Manual QA fixtures failed generation or validation."
fi

if [[ -n "$qa_session" ]]; then
    if ! run_capture "Manual QA session" "$REPO_ROOT/scripts/verify-manual-release-qa-session.sh" "$qa_session"; then
        add_blocker "Manual Release QA session directory is incomplete."
    fi
else
    add_check_row "Manual QA session" "SKIP" "No --qa-session provided."
    add_warning "Manual Release QA session directory was not validated; run scripts/start-manual-release-qa-session.sh and pass --qa-session before final release."
fi

if [[ "$skip_release_smoke" -eq 1 ]]; then
    add_check_row "Release smoke test" "SKIP" "Skipped by --skip-release-smoke."
    add_warning "Release smoke test was skipped; run scripts/release-smoke-test.sh before final release."
else
    if ! run_capture "Release smoke test" "$REPO_ROOT/scripts/release-smoke-test.sh"; then
        add_blocker "Release smoke test failed for sandbox, clipboard capture, persistence, large content, or cleanup behavior."
    fi
fi

if [[ "$skip_install_preflight" -eq 1 ]]; then
    add_check_row "Release install preflight" "SKIP" "Skipped by --skip-install-preflight."
    add_warning "Release install preflight was skipped; run scripts/release-install-preflight.sh before final release."
else
    install_preflight_args=("$REPO_ROOT/scripts/release-install-preflight.sh")
    if [[ "$skip_release_smoke" -eq 0 ]]; then
        install_preflight_args+=("--no-build")
    fi
    if ! run_capture "Release install preflight" "${install_preflight_args[@]}"; then
        add_blocker "Copied Release app failed install-copy launch, local storage initialization, or quit preflight."
    fi
fi

xcode_path="$(xcode-select -p 2>/dev/null || printf "unknown")"
xcode_version="$(xcodebuild -version 2>/dev/null | tr '\n' ' ' || printf "unknown")"
if xcodebuild -checkFirstLaunchStatus >/dev/null 2>&1; then
    first_launch_status="passed"
else
    first_launch_status="not complete"
fi
if xcodebuild -license status >/dev/null 2>&1; then
    license_status="accepted"
else
    license_status="not accepted"
fi
if ! run_capture "Xcode authorization" "$REPO_ROOT/scripts/verify-xcode-authorization.sh"; then
    add_blocker "Xcode developer directory, first-launch authorization, or license acceptance is incomplete."
fi

signing_identity_args=("$REPO_ROOT/scripts/verify-signing-identities.sh")
if [[ "$allow_adhoc" -eq 1 ]]; then
    signing_identity_args+=("--allow-adhoc")
fi
if ! run_capture "Signing identities" "${signing_identity_args[@]}"; then
    add_blocker "Install an Apple Development, Apple Distribution, or Developer ID Application signing identity."
else
    last_check_index=$((${#check_statuses[@]} - 1))
    if [[ "${check_statuses[$last_check_index]}" == "WARN" ]]; then
        add_warning "No valid code signing identities are installed; formal distribution remains blocked."
    fi
fi

release_app_signature_args=("$REPO_ROOT/scripts/verify-release-app-signature.sh")
if [[ -d "$formal_app_path" ]]; then
    release_app_signature_args+=("--app" "$formal_app_path")
fi
if [[ "$allow_adhoc" -eq 1 ]]; then
    release_app_signature_args+=("--allow-adhoc")
fi
if ! run_capture "Release app signature" "${release_app_signature_args[@]}"; then
    add_blocker "Release app is not signed with a distribution-capable Team ID or failed code-signature verification."
else
    last_check_index=$((${#check_statuses[@]} - 1))
    if [[ "${check_statuses[$last_check_index]}" == "WARN" ]]; then
        add_warning "Release app is ad-hoc signed; formal distribution remains blocked until a Team-signed app is produced."
    fi
fi

required_docs=(
    "docs/user-guide.md"
    "docs/privacy-policy.md"
    "docs/release/screenshots/README.md"
)
missing_docs=()
for relative_path in "${required_docs[@]}"; do
    if [[ ! -s "$REPO_ROOT/$relative_path" ]]; then
        missing_docs+=("$relative_path")
    fi
done
if [[ "${#missing_docs[@]}" -eq 0 ]]; then
    add_check_row "Release docs" "PASS" "Required user, privacy, and screenshot docs exist."
else
    add_check_row "Release docs" "FAIL" "Missing or empty: \`${missing_docs[*]}\`"
    add_blocker "Required release documentation is missing or empty."
fi

manual_args=("$REPO_ROOT/scripts/validate-manual-qa-record.sh")
if [[ "$allow_adhoc" -eq 1 ]]; then
    manual_args+=("--allow-adhoc")
fi
manual_args+=(
    --expected-reference "Package manifest=$candidate_manifest"
    --expected-reference "Candidate DMG=$candidate_dmg"
    --expected-reference "Candidate ZIP=$candidate_zip"
    --expected-reference "Isolated candidate appcast=$candidate_appcast"
    --expected-reference "Upgrade evidence=$upgrade_evidence"
    --expected-reference "Supported macOS evidence=$supported_macos_evidence"
    --expected-reference "Differential coverage evidence=$coverage_evidence"
    --expected-reference "Complete XCTest evidence=$full_xctest_evidence"
    --expected-reference "Debug arm64 build evidence=$debug_build_evidence"
    --expected-reference "Universal Release build evidence=$universal_release_evidence"
    --expected-reference "Search V2 scale evidence=$scale_evidence"
)
manual_args+=("$manual_record")
if ! run_capture "Manual QA record" "${manual_args[@]}"; then
    add_blocker "Manual QA record is incomplete or still contains release blockers."
fi

if ! run_capture "Manual installed V1.0.5 → V1.1.0 upgrade matrix" verify_upgrade_evidence "$manual_record"; then
    add_warning "Direct installed V1.0.5 → V1.1.0 upgrade evidence is incomplete; final release approval is blocked."
fi

git_status="$(git status --short)"
if [[ -z "$git_status" ]]; then
    add_check_row "Git worktree" "PASS" "Worktree is clean."
else
    if [[ "$strict_final" -eq 1 ]]; then
        add_check_row "Git worktree" "FAIL" "Worktree has uncommitted changes."
        add_blocker "Strict final mode requires a clean Git worktree."
    else
        add_check_row "Git worktree" "WARN" "Worktree has uncommitted changes."
    fi
    add_warning "Git worktree has uncommitted changes; commit or discard intentional changes before final release."
    detailed_sections+=("## Git Status"$'\n\n```text\n'"$git_status"$'\n```')
fi

if [[ "$strict_final" -eq 1 && "${#warnings[@]}" -gt 0 ]]; then
    add_blocker "Strict final mode requires zero warnings; resolve all warnings before distribution approval."
fi

machine_arch="$(uname -m)"
macos_version="$(sw_vers -productVersion)"
macos_build="$(sw_vers -buildVersion)"
git_commit="$(git rev-parse --short HEAD)"
manual_record_display="$(cd "$REPO_ROOT" && python3 -c 'import os,sys; print(os.path.relpath(sys.argv[1], os.getcwd()))' "$manual_record" 2>/dev/null || printf "%s" "$manual_record")"
if [[ -n "$qa_session" ]]; then
    qa_session_display="$(cd "$REPO_ROOT" && python3 -c 'import os,sys; print(os.path.relpath(sys.argv[1], os.getcwd()))' "$qa_session" 2>/dev/null || printf "%s" "$qa_session")"
else
    qa_session_display="not provided"
fi
generated_at="$(date '+%Y-%m-%d %H:%M:%S %z')"

emit_report() {
    cat <<EOF
# Release Readiness Report

Generated: $generated_at

| Field | Value |
|---|---|
| Repository | \`$REPO_ROOT\` |
| Git commit | \`$git_commit\` |
| macOS | \`$macos_version ($macos_build)\` |
| Architecture | \`$machine_arch\` |
| Xcode | \`$(escape_table_cell "$xcode_version")\` |
| Developer directory | \`$(escape_table_cell "$xcode_path")\` |
| Manual QA record | \`$(escape_table_cell "$manual_record_display")\` |
| Manual QA session | \`$(escape_table_cell "$qa_session_display")\` |
| Internal ad-hoc mode | \`$([[ "$allow_adhoc" -eq 1 ]] && printf "yes" || printf "no")\` |
| Release smoke skipped | \`$([[ "$skip_release_smoke" -eq 1 ]] && printf "yes" || printf "no")\` |
| Install preflight skipped | \`$([[ "$skip_install_preflight" -eq 1 ]] && printf "yes" || printf "no")\` |
| Strict final mode | \`$([[ "$strict_final" -eq 1 ]] && printf "yes" || printf "no")\` |
| Formal update archive | \`$(escape_table_cell "${formal_update_archive:-not provided}")\` |
| Appcast | \`$(escape_table_cell "${appcast_path:-not provided}")\` |
| OpenSpec change | \`$(escape_table_cell "$openspec_change")\` |

## Automated Checks

| Check | Status | Notes |
|---|---|---|
EOF

    local row
    for row in "${check_rows[@]}"; do
        printf "%s\n" "$row"
    done

    cat <<EOF

## Blockers

EOF

    if [[ "${#blockers[@]}" -eq 0 ]]; then
        echo "- None detected by automated readiness checks."
    else
        for row in "${blockers[@]}"; do
            printf -- "- %s\n" "$row"
        done
    fi

    cat <<EOF

## Warnings

EOF

    if [[ "${#warnings[@]}" -eq 0 ]]; then
        echo "- None."
    else
        for row in "${warnings[@]}"; do
            printf -- "- %s\n" "$row"
        done
    fi

    cat <<'EOF'

## OpenSpec Remaining Tasks

EOF

    echo "| Progress | Value |"
    echo "|---|---|"
    echo "| Change | \`$openspec_change\` |"
    echo "| Complete | \`$openspec_progress_complete/$openspec_progress_total\` |"
    echo "| Remaining | \`$openspec_progress_remaining\` |"
    echo

    if [[ "${#openspec_remaining_tasks[@]}" -eq 0 ]]; then
        echo "- None."
    else
        for row in "${openspec_remaining_tasks[@]}"; do
            task_id="${row%%$'\t'*}"
            task_description="${row#*$'\t'}"
            printf -- "- %s: %s\n" "$task_id" "$task_description"
        done
    fi

    cat <<'EOF'

## Manual Evidence Still Required

- Signed Release build with the intended distribution certificate and Team ID.
- Developer ID notarization and a verified Sparkle appcast/formal ZIP pair.
- Direct V1.0.5 → V1.1.0 manual and automatic update evidence, including restart and data preservation.
- Menu bar, history window, restore, delete, clear-all, pause, blacklist, and launch-at-login manual QA.
- Apple Silicon, Intel, and supported macOS version coverage or explicit release decision records.
- Final reviewer decision in the manual QA record.

## Detailed Outputs

EOF

    for row in "${detailed_sections[@]}"; do
        printf "%s\n\n" "$row"
    done
}

emit_json_summary() {
    local destination_path="$1"
    local tmp_dir
    tmp_dir="$(mktemp -d)"
    local checks_path="$tmp_dir/checks.nul"
    local blockers_path="$tmp_dir/blockers.nul"
    local warnings_path="$tmp_dir/warnings.nul"
    local openspec_tasks_path="$tmp_dir/openspec-tasks.nul"
    local openspec_progress_path="$tmp_dir/openspec-progress.nul"

    local index
    : >"$checks_path"
    for index in "${!check_names[@]}"; do
        printf '%s\0%s\0%s\0' \
            "${check_names[$index]}" \
            "${check_statuses[$index]}" \
            "${check_notes[$index]}" >>"$checks_path"
    done

    : >"$blockers_path"
    if [[ "${#blockers[@]}" -gt 0 ]]; then
        printf '%s\0' "${blockers[@]}" >"$blockers_path"
    fi
    : >"$warnings_path"
    if [[ "${#warnings[@]}" -gt 0 ]]; then
        printf '%s\0' "${warnings[@]}" >"$warnings_path"
    fi
    : >"$openspec_tasks_path"
    if [[ "${#openspec_remaining_tasks[@]}" -gt 0 ]]; then
        local task_row task_id task_description
        for task_row in "${openspec_remaining_tasks[@]}"; do
            task_id="${task_row%%$'\t'*}"
            task_description="${task_row#*$'\t'}"
            printf '%s\0%s\0' "$task_id" "$task_description" >>"$openspec_tasks_path"
        done
    fi
    : >"$openspec_progress_path"
    if [[ "${#openspec_progress_by_change[@]}" -gt 0 ]]; then
        printf '%s\0' "${openspec_progress_by_change[@]}" >"$openspec_progress_path"
    fi

    python3 - \
        "$destination_path" \
        "$checks_path" \
        "$blockers_path" \
        "$warnings_path" \
        "$openspec_tasks_path" \
        "$openspec_progress_path" \
        "$generated_at" \
        "$REPO_ROOT" \
        "$git_commit" \
        "$macos_version" \
        "$macos_build" \
        "$machine_arch" \
        "$xcode_path" \
        "$xcode_version" \
        "$first_launch_status" \
        "$license_status" \
        "$manual_record" \
        "$qa_session_display" \
        "$allow_adhoc" \
        "$skip_release_smoke" \
        "$skip_install_preflight" \
        "$strict_final" \
        "$formal_update_archive" \
        "$appcast_path" \
        "$candidate_manifest" \
        "$candidate_dmg" \
        "$candidate_zip" \
        "$candidate_appcast" \
        "$upgrade_evidence" \
        "$supported_macos_evidence" \
        "$coverage_evidence" \
        "$scale_evidence" \
        "$full_xctest_evidence" \
        "$debug_build_evidence" \
        "$universal_release_evidence" \
        "$openspec_change" \
        "$openspec_progress_total" \
        "$openspec_progress_complete" \
        "$openspec_progress_remaining" <<'PY'
import json
import sys

(
    json_path,
    checks_path,
    blockers_path,
    warnings_path,
    openspec_tasks_path,
    openspec_progress_path,
    generated_at,
    repository,
    git_commit,
    macos_version,
    macos_build,
    architecture,
    xcode_path,
    xcode_version,
    first_launch_status,
    license_status,
    manual_record,
    qa_session,
    allow_adhoc,
    skip_release_smoke,
    skip_install_preflight,
    strict_final,
    formal_update_archive,
    appcast,
    candidate_manifest,
    candidate_dmg,
    candidate_zip,
    candidate_appcast,
    upgrade_evidence,
    supported_macos_evidence,
    coverage_evidence,
    scale_evidence,
    full_xctest_evidence,
    debug_build_evidence,
    universal_release_evidence,
    openspec_change,
    openspec_total,
    openspec_complete,
    openspec_remaining,
) = sys.argv[1:]

def read_nul_values(path):
    with open(path, "rb") as handle:
        data = handle.read()
    if not data:
        return []
    values = data.split(b"\0")
    if values[-1] == b"":
        values.pop()
    return [value.decode("utf-8") for value in values]

def grouped(values, size, label):
    if len(values) % size != 0:
        raise ValueError(f"malformed {label} transport")
    return [values[index:index + size] for index in range(0, len(values), size)]

checks = [
    {"name": name, "status": status, "notes": notes}
    for name, status, notes in grouped(read_nul_values(checks_path), 3, "checks")
]
blockers = read_nul_values(blockers_path)
warnings = read_nul_values(warnings_path)
openspec_tasks = [
    {"id": task_id, "description": description}
    for task_id, description in grouped(
        read_nul_values(openspec_tasks_path), 2, "OpenSpec tasks"
    )
]
openspec_progress_by_change = {
    change: {
        "complete": int(complete),
        "total": int(total),
        "remaining": int(remaining),
    }
    for change, complete, total, remaining in grouped(
        read_nul_values(openspec_progress_path), 4, "OpenSpec progress"
    )
}

payload = {
    "status": "fail" if blockers else "pass",
    "generatedAt": generated_at,
    "repository": repository,
    "gitCommit": git_commit,
    "macOS": {"version": macos_version, "build": macos_build},
    "architecture": architecture,
    "xcode": {
        "developerDirectory": xcode_path,
        "version": xcode_version,
        "firstLaunchStatus": first_launch_status,
        "licenseStatus": license_status,
    },
    "manualQaRecord": manual_record,
    "manualQaSession": qa_session,
    "internalAdhocMode": allow_adhoc == "1",
    "releaseSmokeSkipped": skip_release_smoke == "1",
    "installPreflightSkipped": skip_install_preflight == "1",
    "strictFinalMode": strict_final == "1",
    "formalUpdateArchive": formal_update_archive,
    "appcast": appcast,
    "candidateManifest": candidate_manifest,
    "candidateDmg": candidate_dmg,
    "candidateZip": candidate_zip,
    "candidateAppcast": candidate_appcast,
    "evidence": {
        "upgrade": upgrade_evidence,
        "supportedMacOS": supported_macos_evidence,
        "coverage": coverage_evidence,
        "scale": scale_evidence,
        "fullXCTest": full_xctest_evidence,
        "debugBuild": debug_build_evidence,
        "universalReleaseBuild": universal_release_evidence,
    },
    "openSpecProgress": {
        "change": "all-v1.1-changes",
        "total": int(openspec_total),
        "complete": int(openspec_complete),
        "remaining": int(openspec_remaining),
    },
    "openSpecProgressByChange": openspec_progress_by_change,
    "openSpecRemainingTasks": openspec_tasks,
    "checks": checks,
    "blockers": blockers,
    "warnings": warnings,
    "manualEvidenceStillRequired": [
        "Signed Release build with the intended distribution certificate and Team ID.",
        "Developer ID notarization and a verified Sparkle appcast/formal ZIP pair.",
        "Direct V1.0.5 to V1.1.0 manual and automatic update evidence, including restart and data preservation.",
        "Menu bar, history window, restore, delete, clear-all, pause, blacklist, and launch-at-login manual QA.",
        "Apple Silicon, Intel, and supported macOS version coverage or explicit release decision records.",
        "Final reviewer decision in the manual QA record.",
    ],
}

with open(json_path, "w", encoding="utf-8") as handle:
    json.dump(payload, handle, ensure_ascii=False, indent=2)
    handle.write("\n")
PY
    rm -rf "$tmp_dir"
}

publish_output_atomically() {
    local staged_path="$1"
    local final_path="$2"
    /bin/ln "$staged_path" "$final_path" || {
        echo "Refusing to replace readiness output: $final_path" >&2
        return 1
    }
    rm -f "$staged_path"
}

if [[ "$strict_final" -eq 1 && -n "$(git status --short)" ]]; then
    add_blocker "Strict final mode requires the worktree to remain clean through report publication."
fi

if [[ -n "$output_path" ]]; then
    output_parent="$(cd "$(dirname "$output_path")" && pwd -P)"
    report_stage_path="$(mktemp "$output_parent/.release-readiness-report.XXXXXX")"
    emit_report >"$report_stage_path"
    cat "$report_stage_path"
else
    emit_report
fi

if [[ -n "$json_output_path" ]]; then
    json_parent="$(cd "$(dirname "$json_output_path")" && pwd -P)"
    json_stage_path="$(mktemp "$json_parent/.release-readiness-json.XXXXXX")"
    emit_json_summary "$json_stage_path"
fi

if [[ -n "$output_path" ]]; then
    publish_output_atomically "$report_stage_path" "$output_path"
    report_stage_path=""
fi
if [[ -n "$json_output_path" ]]; then
    publish_output_atomically "$json_stage_path" "$json_output_path"
    json_stage_path=""
fi

if [[ "${#blockers[@]}" -gt 0 ]]; then
    exit 1
fi
