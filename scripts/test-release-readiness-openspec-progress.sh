#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REPORT="$REPO_ROOT/scripts/release-readiness-report.sh"
TEMPLATE="$REPO_ROOT/docs/release/manual-qa-record.md"
TEST_ROOT="$(mktemp -d /private/tmp/macpastehistory-v11-readiness.XXXXXX)"

case "$TEST_ROOT" in
    /private/tmp/macpastehistory-v11-readiness.*) ;;
    *) echo "Unsafe test directory: $TEST_ROOT" >&2; exit 1 ;;
esac
trap 'rm -rf "$TEST_ROOT"' EXIT

failures=()
add_failure() { failures+=("$1"); }

help_output="$TEST_ROOT/help.txt"
"$REPORT" --help >"$help_output"
for option in \
    --candidate-manifest \
    --candidate-dmg \
    --candidate-zip \
    --candidate-appcast \
    --upgrade-evidence \
    --supported-macos-evidence \
    --coverage-evidence \
    --scale-evidence \
    --focused-xctest-evidence \
    --full-xctest-evidence \
    --debug-build-evidence \
    --universal-release-evidence; do
    grep -Fq -- "$option" "$help_output" \
        || add_failure "help is missing explicit input $option"
done

for implementation_contract in \
    'candidate-evidence.json' \
    'verify_exact_evidence_digest' \
    'verify_build_evidence' \
    'verify_focused_xctest_evidence' \
    'verify_full_xctest_evidence' \
    'verify_decision_scope' \
    'verify-v1-1-public-appcast-baseline.sh' \
    'publish_output_atomically'; do
    if ! grep -Eq "$implementation_contract" "$REPORT" \
        "$REPO_ROOT/scripts/start-manual-release-qa-session.sh" \
        "$REPO_ROOT/scripts/verify-manual-release-qa-session.sh"; then
        add_failure "missing hardened readiness contract: $implementation_contract"
    fi
done

if ! "$REPO_ROOT/scripts/test-v1-1-public-appcast-baseline.sh" >"$TEST_ROOT/public-appcast-baseline.out" 2>&1; then
    add_failure "fixed public appcast baseline regression failed"
fi

for stale in 'V1.0.4 baseline captured' 'V1.0.4 → V1.0.5'; do
    if grep -Fq "$stale" "$REPORT"; then
        add_failure "readiness retains stale upgrade scenario: $stale"
    fi
done
for canonical_url in \
    'releases/download/v1.1.0/$candidate_zip_basename' \
    'releases/download/v1.1.0/$formal_update_archive_name'; do
    grep -Fq "$canonical_url" "$REPORT" \
        || add_failure "readiness does not use canonical lowercase v1.1.0 release URL: $canonical_url"
done

unsafe_output="$REPO_ROOT/.task6-unsafe-output.json"
set +e
"$REPORT" --json-output "$unsafe_output" --skip-xcodegen --skip-release-smoke --skip-install-preflight \
    >"$TEST_ROOT/unsafe-output.txt" 2>&1
unsafe_status=$?
set -e
[[ "$unsafe_status" -ne 0 && ! -e "$unsafe_output" ]] \
    || add_failure "readiness accepted an output inside the repository"

handwritten_xcresult="$TEST_ROOT/empty.xcresult"
mkdir "$handwritten_xcresult"
for evidence in supported coverage scale full debug universal; do
    cat >"$TEST_ROOT/$evidence.md" <<EOF
| Candidate commit | \`$(git -C "$REPO_ROOT" rev-parse HEAD)\` |
| Status | \`PASS\` |
| macOS 14 status | \`PASS\` |
| macOS 15 status | \`PASS\` |
| macOS 14 xcresult | \`$handwritten_xcresult\` |
| macOS 15 xcresult | \`$handwritten_xcresult\` |
| Differential coverage | \`100%\` |
| Retained xcresult | \`$handwritten_xcresult\` |
| Tiers | \`10k, 50k, 100k\` |
| Journal mode | \`DELETE\` |
| Retained results | \`$TEST_ROOT\` |
EOF
done


# A handwritten PASS table and an empty directory are not executable evidence.
handwritten_json="$TEST_ROOT/handwritten.json"
set +e
env PATH="/usr/bin:/bin:/usr/sbin:/sbin" \
    "$REPORT" \
    --skip-xcodegen --skip-release-smoke --skip-install-preflight --allow-adhoc \
    --json-output "$handwritten_json" \
    --candidate-manifest "$TEST_ROOT/missing-manifest.md" \
    --candidate-dmg "$TEST_ROOT/missing.dmg" \
    --candidate-zip "$TEST_ROOT/missing.zip" \
    --candidate-appcast "$TEST_ROOT/missing-appcast.xml" \
    --upgrade-evidence "$TEST_ROOT/missing-upgrade" \
    --supported-macos-evidence "$TEST_ROOT/supported.md" \
    --coverage-evidence "$TEST_ROOT/coverage.md" \
    --scale-evidence "$TEST_ROOT/scale.md" \
    --focused-xctest-evidence "$TEST_ROOT/focused.md" \
    --full-xctest-evidence "$TEST_ROOT/full.md" \
    --debug-build-evidence "$TEST_ROOT/debug.md" \
    --universal-release-evidence "$TEST_ROOT/universal.md" \
    >"$TEST_ROOT/handwritten.out" 2>&1
set -e
if [[ -s "$handwritten_json" ]] && ! /usr/bin/python3 - "$handwritten_json" <<'PY'
import json
import sys

payload = json.load(open(sys.argv[1], encoding="utf-8"))
checks = {row["name"]: row for row in payload["checks"]}
for name in (
    "Supported macOS 14 evidence",
    "Supported macOS 15 evidence",
    "Differential coverage",
    "Search V2 scale evidence",
    "Focused XCTest evidence",
    "Complete XCTest evidence",
    "Debug arm64 build evidence",
    "Universal Release build evidence",
):
    if checks.get(name, {}).get("status") != "FAIL":
        raise SystemExit(f"handwritten evidence passed {name}: {checks.get(name)}")
PY
then
    add_failure "handwritten PASS tables or empty result directories were accepted"
fi

# Controlled path-shaped strings must remain inert JSON data.
special_manual_record=$'/private/tmp/manual-"quoted"\\record\nUnicode 雪\npayload __import__("pathlib")'
special_appcast=$'/private/tmp/appcast-"quoted"\\feed\nUnicode 雪\n__import__("pathlib")'
escaping_json="$TEST_ROOT/escaping.json"
set +e
"$REPORT" \
    --skip-xcodegen --skip-release-smoke --skip-install-preflight --allow-adhoc \
    --manual-record "$special_manual_record" \
    --candidate-appcast "$special_appcast" \
    --json-output "$escaping_json" >"$TEST_ROOT/escaping.out" 2>&1
set -e
if [[ -s "$escaping_json" ]] && ! /usr/bin/python3 - \
    "$escaping_json" "$special_manual_record" "$special_appcast" <<'PY'
import json
import sys

payload = json.load(open(sys.argv[1], encoding="utf-8"))
if payload["manualQaRecord"] != sys.argv[2]:
    raise SystemExit("manual path did not round-trip")
if payload["candidateAppcast"] != sys.argv[3]:
    raise SystemExit("candidate appcast path did not round-trip")
if "pwn" in payload:
    raise SystemExit("input shaped an additional JSON field")
PY
then
    add_failure "JSON escaping/injection fixture did not round-trip as inert data"
fi

missing_decisions="$TEST_ROOT/pending-decisions-unresolved.md"
cat >"$missing_decisions" <<'EOF'
| 编号 | 状态 | 阶段 |
|---|---|---|
| PD-014 | 待决策 | 阻断项 |
| PD-015 | 待决策 | 阻断项 |
| PD-016 | 待决策 | 阻断项 |
| PD-017 | 待决策 | 阻断项 |
| PD-018 | 待决策 | 阻断项 |
| PD-019 | 待决策 | 阻断项 |
| PD-020 | 待决策 | 阻断项 |
EOF
missing_json="$TEST_ROOT/missing.json"
set +e
env PATH="/usr/bin:/bin:/usr/sbin:/sbin" \
    MACPASTE_READINESS_TEST_MODE=1 \
    MACPASTE_PENDING_DECISIONS_PATH="$missing_decisions" \
    "$REPORT" \
    --skip-xcodegen \
    --skip-release-smoke \
    --skip-install-preflight \
    --allow-adhoc \
    --strict-final \
    --json-output "$missing_json" \
    --candidate-manifest "$TEST_ROOT/missing-manifest.md" \
    --candidate-dmg "$TEST_ROOT/missing.dmg" \
    --candidate-zip "$TEST_ROOT/missing.zip" \
    --candidate-appcast "$TEST_ROOT/missing-appcast.xml" \
    --upgrade-evidence "$TEST_ROOT/missing-upgrade" \
    --supported-macos-evidence "$TEST_ROOT/missing-supported-macos.md" \
    --coverage-evidence "$TEST_ROOT/missing-coverage.md" \
    --scale-evidence "$TEST_ROOT/missing-scale.md" \
    --focused-xctest-evidence "$TEST_ROOT/missing-focused-tests" \
    --full-xctest-evidence "$TEST_ROOT/missing-full-tests" \
    --debug-build-evidence "$TEST_ROOT/missing-debug-build" \
    --universal-release-evidence "$TEST_ROOT/missing-universal-build" \
    >"$TEST_ROOT/missing.out" 2>&1
missing_status=$?
set -e
[[ "$missing_status" -ne 0 ]] || add_failure "missing V1.1 readiness inputs unexpectedly passed"
[[ -s "$missing_json" ]] || add_failure "missing-input run did not emit JSON"

if [[ -s "$missing_json" ]]; then
    if ! /usr/bin/python3 - "$missing_json" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as handle:
    payload = json.load(handle)

expected_checks = {
    "Candidate manifest",
    "Candidate DMG",
    "Candidate ZIP",
    "Candidate artifact app identity",
    "Candidate commit identity",
    "Candidate appcast artifact integrity",
    "Public appcast drift",
    "V1.0.5 → V1.1.0 upgrade evidence",
    "Supported macOS 14 evidence",
    "Supported macOS 15 evidence",
    "Differential coverage",
    "Search V2 scale evidence",
    "Focused XCTest evidence",
    "Complete XCTest evidence",
    "Debug arm64 build evidence",
    "Universal Release build evidence",
    "OpenSpec add-v1-1-pinned-slots",
    "OpenSpec add-v1-1-tags-and-smart-collections",
    "OpenSpec add-v1-1-application-rules",
    "OpenSpec add-v1-1-fts5-search-v2",
    "OpenSpec prepare-v1-1-release-candidate",
    "Product decision PD-014",
    "Product decision PD-015",
    "Product decision PD-016",
    "Product decision PD-017",
    "Product decision PD-018",
    "Product decision PD-019",
    "Product decision PD-020",
    "Definition of Done",
    "Git worktree",
}
checks = payload.get("checks", [])
by_name = {row.get("name"): row for row in checks}
missing = sorted(expected_checks - by_name.keys())
if missing:
    raise SystemExit(f"missing named checks (later gates may have been suppressed): {missing}")
# A clean worktree is an independent structural gate, not a missing-fixture
# gate.  It may legitimately pass while artifact/evidence inputs are absent.
if by_name["Git worktree"].get("status") != "PASS":
    raise SystemExit(f"clean worktree did not pass: {by_name['Git worktree']}")
for name in expected_checks:
    if name == "Public appcast drift":
        if by_name[name].get("status") != "PASS":
            raise SystemExit(f"unchanged public appcast did not pass: {by_name[name]}")
        continue
    if name == "Git worktree":
        continue
    if by_name[name].get("status") not in {"FAIL", "WARN", "SKIP"}:
        raise SystemExit(f"missing fixture unexpectedly passed {name}: {by_name[name]}")

blockers = payload.get("blockers", [])
for gate in (
    "candidate manifest", "candidate DMG", "candidate ZIP", "upgrade evidence",
    "macOS 14", "macOS 15", "coverage", "scale", "PD-014", "PD-015",
    "PD-016", "PD-017", "PD-018", "PD-019", "PD-020", "Definition of Done",
):
    if not any(gate.casefold() in blocker.casefold() for blocker in blockers):
        raise SystemExit(f"missing independent blocker for {gate}: {blockers}")

progress = payload.get("openSpecProgressByChange", {})
if set(progress) != {
    "add-v1-1-pinned-slots",
    "add-v1-1-tags-and-smart-collections",
    "add-v1-1-application-rules",
    "add-v1-1-fts5-search-v2",
    "prepare-v1-1-release-candidate",
}:
    raise SystemExit(f"wrong V1.1 OpenSpec set: {progress}")
PY
    then
        add_failure "missing-input JSON did not preserve every independent V1.1 gate"
    fi
fi

# A physical-but-invalid DMG must be distinguishable from a missing DMG, while
# later ZIP, upgrade, platform, coverage, scale, decision, and manual checks run.
printf 'not a disk image\n' >"$TEST_ROOT/invalid.dmg"
printf 'not-a-digest  invalid.dmg\n' >"$TEST_ROOT/invalid.dmg.sha256"
invalid_json="$TEST_ROOT/invalid-dmg.json"
set +e
env PATH="/usr/bin:/bin:/usr/sbin:/sbin" \
    "$REPORT" \
    --skip-xcodegen --skip-release-smoke --skip-install-preflight --allow-adhoc \
    --json-output "$invalid_json" \
    --candidate-manifest "$TEST_ROOT/missing-manifest.md" \
    --candidate-dmg "$TEST_ROOT/invalid.dmg" \
    --candidate-zip "$TEST_ROOT/missing.zip" \
    --candidate-appcast "$TEST_ROOT/missing-appcast.xml" \
    --upgrade-evidence "$TEST_ROOT/missing-upgrade" \
    --supported-macos-evidence "$TEST_ROOT/missing-supported-macos.md" \
    --coverage-evidence "$TEST_ROOT/missing-coverage.md" \
    --scale-evidence "$TEST_ROOT/missing-scale.md" \
    >"$TEST_ROOT/invalid-dmg.out" 2>&1
set -e
if [[ -s "$invalid_json" ]] && ! /usr/bin/python3 - "$invalid_json" <<'PY'
import json, sys
payload = json.load(open(sys.argv[1], encoding="utf-8"))
checks = {row["name"]: row for row in payload["checks"]}
if checks["Candidate DMG"]["status"] != "FAIL":
    raise SystemExit(checks["Candidate DMG"])
if "checksum" not in checks["Candidate DMG"]["notes"].casefold():
    raise SystemExit(f"invalid checksum not identified: {checks['Candidate DMG']}")
if "Product decision PD-019" not in checks:
    raise SystemExit("later decision checks were suppressed")
PY
then
    add_failure "invalid DMG checksum did not receive an independent named failure"
fi

# Round-2 contract fixtures: every readiness input is independently bound to
# executable evidence. Some gates delegate provenance checks to their
# dedicated producer/verifier rather than retaining the logic inline.
for contract in \
    'PD-019 is a non-waivable' \
    'changed-lines report differs from recomputed Git and xccov lines' \
    'changed production Swift has no executable lines' \
    'git\("diff"' \
    'archive_line_sets' \
    'full.verify_record' \
    'expected_commit' \
    'production Swift' \
    'read_record\(evidence_dir / "scale-results\.json"' \
    'verify_xcresult_tests' \
    'attachment_from_xcresult' \
    'hostname' \
    'sw_vers' \
    'destination' \
    'candidate_zip_actual_digest' \
    'expected_candidate_url' \
    'evidenceRunID' \
    'stageDevice' \
    'replacementFixtureSha256' \
    'cleanup.*race' \
    'rawOutputSha256' \
    'fixtureSha256' \
    'evidenceRunID'; do
    if ! grep -Eq "$contract" "$REPORT" \
        "$REPO_ROOT/scripts/coverage-evidence.py" \
        "$REPO_ROOT/scripts/fts-scale-evidence.py" \
        "$REPO_ROOT/scripts/supported-macos-evidence.py"; then
        add_failure "readiness is missing independent Round-2 contract: $contract"
    fi
done

# A physical manual record with empty identity/evidence fields must be
# rejected explicitly, rather than treated only as an unfilled scenario.
manual_blank="$TEST_ROOT/manual-blank-attestation.md"
/usr/bin/python3 - "$TEMPLATE" "$manual_blank" <<'PY'
import sys
source, target = sys.argv[1:]
text = open(source, encoding="utf-8").read()
replacements = {
    "| Date |": "| Date | |",
    "| Tester |": "| Tester | |",
    "| Current macOS | TBD |": "| Current macOS | |",
    "| Candidate DMG |": "| Candidate DMG | |",
    "| Candidate ZIP |": "| Candidate ZIP | |",
    "| Isolated candidate appcast |": "| Isolated candidate appcast | |",
}
for old, new in replacements.items():
    text = text.replace(old, new, 1)
open(target, "w", encoding="utf-8").write(text)
PY
manual_blank_output="$TEST_ROOT/manual-blank-attestation.out"
set +e
"$REPO_ROOT/scripts/validate-manual-qa-record.sh" --allow-adhoc "$manual_blank" >"$manual_blank_output" 2>&1
set -e
for expected in \
    'Date is missing' \
    'Tester is missing' \
    'Environment Coverage row' \
    'Candidate DMG is missing' \
    'Candidate ZIP is missing' \
    'candidate appcast'; do
    grep -Fqi "$expected" "$manual_blank_output" \
        || add_failure "manual record did not reject missing attestation field: $expected"
done

# Non-strict-final (--allow-adhoc) readiness with a verified candidate ZIP and
# isolated --candidate-appcast must not fail under bash 3.2 `set -u` when
# `sparkle_signature_gate_args` is empty, and must mark `Candidate appcast artifact integrity` PASS.
adhoc_rc_sha="0123456789ab"
adhoc_rc_name="rc.$adhoc_rc_sha"
adhoc_rc_commit="0123456789ab0123456789ab0123456789ab0123"
adhoc_rc_dir="$TEST_ROOT/adhoc-rc-appcast"
adhoc_rc_app="$adhoc_rc_dir/app-stage/粘易.app"
mkdir -p "$adhoc_rc_app/Contents/MacOS" "$adhoc_rc_dir/isolated"
cp "$REPO_ROOT/MacPasteHistory/Resources/Info.plist" "$adhoc_rc_app/Contents/Info.plist"
/usr/bin/plutil -replace CFBundleShortVersionString -string 1.1.0 "$adhoc_rc_app/Contents/Info.plist"
/usr/bin/plutil -replace CFBundleVersion -string 9 "$adhoc_rc_app/Contents/Info.plist"
cp /usr/bin/true "$adhoc_rc_app/Contents/MacOS/粘易"
chmod +x "$adhoc_rc_app/Contents/MacOS/粘易"
adhoc_entitlements="$adhoc_rc_dir/entitlements.plist"
/usr/bin/plutil -create xml1 "$adhoc_entitlements"
/usr/libexec/PlistBuddy -c 'Add :com.apple.security.app-sandbox bool true' "$adhoc_entitlements"
/usr/bin/codesign --force --deep --sign - --entitlements "$adhoc_entitlements" "$adhoc_rc_app" >/dev/null
adhoc_zip_name="MacPasteHistory-1.1.0-9-$adhoc_rc_name.zip"
adhoc_zip_path="$adhoc_rc_dir/$adhoc_zip_name"
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$adhoc_rc_app" "$adhoc_zip_path"
(
    cd "$adhoc_rc_dir"
    /usr/bin/shasum -a 256 "$adhoc_zip_name" >"$adhoc_zip_name.sha256"
)
adhoc_zip_sha="$(awk '{print $1}' "$adhoc_zip_path.sha256")"
adhoc_app_sha="$("$REPO_ROOT/scripts/release-candidate-app-tree-digest.py" "$adhoc_rc_app")"
adhoc_zip_len="$(/usr/bin/stat -f '%z' "$adhoc_zip_path")"
adhoc_sig="$(/bin/dd if=/dev/zero bs=64 count=1 2>/dev/null | /usr/bin/base64 | /usr/bin/tr -d '\r\n')"
adhoc_appcast_path="$adhoc_rc_dir/isolated/candidate-appcast.xml"
cat >"$adhoc_appcast_path" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" version="2.0">
  <channel>
    <title>Candidate fixture</title>
    <item>
      <title>1.1.0</title>
      <sparkle:shortVersionString>1.1.0</sparkle:shortVersionString>
      <sparkle:version>9</sparkle:version>
      <enclosure url="https://github.com/peibinliang/MacPasteHistory/releases/download/v1.1.0/$adhoc_zip_name" length="$adhoc_zip_len" type="application/octet-stream" sparkle:edSignature="$adhoc_sig" />
    </item>
  </channel>
</rss>
EOF
adhoc_manifest_path="$adhoc_rc_dir/release-candidate-manifest.md"
cat >"$adhoc_manifest_path" <<EOF
# V1.1 Release Candidate

| Field | Value |
|---|---|
| Git commit | \`$adhoc_rc_commit\` |
| Candidate name | \`$adhoc_rc_name\` |
| Version / build | \`1.1.0 (9)\` |
| Bundle identifier | \`com.peibin.MacPasteHistory\` |
| Zip | \`$adhoc_zip_name\` |
| SHA-256 file | \`$adhoc_zip_name.sha256\` |
| App SHA-256 | \`$adhoc_app_sha\` |
| Source app SHA-256 | \`$adhoc_app_sha\` |
| Archive SHA-256 | \`$adhoc_zip_sha\` |
| DMG SHA-256 | \`$adhoc_zip_sha\` |
| DMG app SHA-256 | \`$adhoc_app_sha\` |
EOF
adhoc_appcast_json="$TEST_ROOT/adhoc-candidate-appcast.json"
set +e
"$REPORT" \
    --skip-xcodegen --skip-release-smoke --skip-install-preflight --allow-adhoc \
    --candidate-manifest "$adhoc_manifest_path" \
    --candidate-zip "$adhoc_zip_path" \
    --candidate-appcast "$adhoc_appcast_path" \
    --json-output "$adhoc_appcast_json" \
    >"$TEST_ROOT/adhoc-candidate-appcast.out" 2>&1
adhoc_appcast_status=$?
set -e
if grep -Fq 'unbound variable' "$TEST_ROOT/adhoc-candidate-appcast.out"; then
    add_failure "non-strict-final --candidate-appcast crashed with unbound variable under bash 3.2 set -u"
elif [[ "$adhoc_appcast_status" -eq 0 ]]; then
    add_failure "non-strict-final partial-evidence run unexpectedly exited 0"
elif [[ ! -s "$adhoc_appcast_json" ]]; then
    add_failure "non-strict-final --candidate-appcast failed to emit JSON summary"
elif ! /usr/bin/python3 - "$adhoc_appcast_json" <<'PY'
import json, sys
payload = json.load(open(sys.argv[1], encoding="utf-8"))
checks = {row["name"]: row for row in payload["checks"]}
if checks.get("Candidate appcast artifact integrity", {}).get("status") != "PASS":
    raise SystemExit(f"Candidate appcast artifact integrity did not pass: {checks.get('Candidate appcast artifact integrity')}")
for pd in ("PD-014", "PD-015", "PD-016", "PD-017", "PD-018"):
    row = checks.get(f"Product decision {pd}", {})
    if row.get("status") != "PASS":
        raise SystemExit(f"Expected {pd} PASS on live resolved/waived decisions, got: {row}")
for pd in ("PD-019", "PD-020"):
    row = checks.get(f"Product decision {pd}", {})
    if row.get("status") != "FAIL":
        raise SystemExit(f"Expected non-waivable {pd} FAIL without upgrade/XCTest evidence, got: {row}")
PY
then
    add_failure "non-strict-final --candidate-appcast did not pass Candidate appcast artifact integrity and PD-014..PD-020 contract"
fi

echo "# V1.1 Release Readiness Self-Test"
echo
echo "| Field | Value |"
echo "|---|---|"
echo "| Explicit evidence inputs | \`12\` |"
echo "| Required named gates | \`30\` |"
echo "| Required product decisions | \`PD-014…PD-020\` |"
echo "| Failures | \`${#failures[@]}\` |"
echo

if [[ "${#failures[@]}" -eq 0 ]]; then
    echo "Status: PASS"
    exit 0
fi

echo "Status: FAIL"
echo
echo "## Failures"
for failure in "${failures[@]}"; do
    echo "- $failure"
done
exit 1
