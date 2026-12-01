#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SOURCE_INFO_PLIST="$REPO_ROOT/MacPasteHistory/Resources/Info.plist"
expected_version="1.0.2"
expected_build="4"
download_url_prefix="https://github.com/peibinliang/MacPasteHistory/releases/download/V1.0.2/"

release_directory=""
sparkle_bin_directory=""
allow_adhoc=0
isolated_output_path=""
isolated_mode_requested=0
download_url_prefix_explicit=0
staging_directory=""
temporary_destination=""

usage() {
    cat <<'EOF'
Usage: scripts/generate-sparkle-appcast.sh \
  --release-directory DIR \
  --sparkle-bin-directory DIR \
  [--expected-version VERSION] \
  [--expected-build BUILD] \
  [--download-url-prefix URL_PREFIX] \
  [--isolated-output-path NEW_ABSOLUTE_XML_PATH] \
  [--allow-adhoc]

Generate an appcast from an explicit formal-release directory, verify it, then
copy the verified XML to docs/appcast.xml. Version options default to V1.0.2
for backward compatibility. This command accepts no key arguments; Sparkle
accesses its signing key through its protected environment.
--allow-adhoc is an explicit release waiver: it validates archive safety,
checksum, sandbox entitlements, and signature integrity without requiring a
Developer ID identity or notarization. It does not make formal gates pass.
With --isolated-output-path, --download-url-prefix must be an explicit
https://127.0.0.1:PORT/.../ URL. The destination must be a new physical path
outside the repository and input directory. This mode stages the ZIP, verifies
the generated signature, and never writes docs/appcast.xml or the input directory.
It prepares an artifact; it does not prove a running HTTPS server or installed
Sparkle update.
EOF
}

fail() {
    echo "Sparkle appcast generation failed: $1" >&2
    exit 1
}

cleanup() {
    if [[ -n "$temporary_destination" && -f "$temporary_destination" ]]; then
        rm -f "$temporary_destination"
    fi
    if [[ -n "$staging_directory" && -d "$staging_directory" ]]; then
        case "$staging_directory" in
            /private/tmp/macpastehistory-isolated-appcast.*) rm -rf "$staging_directory" ;;
        esac
    fi
}

validate_isolated_url() {
    /usr/bin/python3 - "$download_url_prefix" <<'PY'
import re
import sys

value = sys.argv[1]
match = re.fullmatch(r"https://127\.0\.0\.1:([0-9]{1,5})(/[A-Za-z0-9._~/-]*)", value)
if not match or not 1 <= int(match.group(1)) <= 65535 or not value.endswith("/"):
    raise SystemExit(1)
path = value[match.end(1):]
if any(segment in {".", ".."} for segment in path.split("/")) or "//" in path:
    raise SystemExit(1)
PY
}

validate_isolated_output() {
    /usr/bin/python3 - "$isolated_output_path" "$REPO_ROOT" "$release_directory" <<'PY'
import os
import stat
import sys

output, repository, release = sys.argv[1:]
if not os.path.isabs(output):
    print("isolated output path must be absolute")
    raise SystemExit(1)
if os.path.normpath(output) != output or output.endswith("/"):
    print("isolated output path must be normalized and name a file")
    raise SystemExit(1)
parent = os.path.dirname(output)
current = "/"
for component in parent.split(os.sep)[1:]:
    current = os.path.join(current, component)
    try:
        mode = os.lstat(current).st_mode
    except OSError:
        print("isolated output path must have a physical parent directory")
        raise SystemExit(1)
    if not stat.S_ISDIR(mode):
        print("isolated output path must have a physical parent directory")
        raise SystemExit(1)
for protected in (repository, release):
    if os.path.commonpath((output, os.path.realpath(protected))) == os.path.realpath(protected):
        print("isolated output must be outside the repository and release directory")
        raise SystemExit(1)
if os.path.lexists(output):
    print("isolated output path already exists")
    raise SystemExit(1)
PY
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --release-directory)
            [[ $# -ge 2 ]] || { echo "--release-directory requires a path" >&2; exit 2; }
            release_directory="$2"
            shift
            ;;
        --sparkle-bin-directory)
            [[ $# -ge 2 ]] || { echo "--sparkle-bin-directory requires a path" >&2; exit 2; }
            sparkle_bin_directory="$2"
            shift
            ;;
        --expected-version)
            [[ $# -ge 2 ]] || { echo "--expected-version requires a value" >&2; exit 2; }
            expected_version="$2"
            shift
            ;;
        --expected-build)
            [[ $# -ge 2 ]] || { echo "--expected-build requires a value" >&2; exit 2; }
            expected_build="$2"
            shift
            ;;
        --download-url-prefix)
            [[ $# -ge 2 ]] || { echo "--download-url-prefix requires a value" >&2; exit 2; }
            download_url_prefix="$2"
            download_url_prefix_explicit=1
            shift
            ;;
        --isolated-output-path)
            [[ $# -ge 2 ]] || { echo "--isolated-output-path requires a path" >&2; exit 2; }
            isolated_output_path="$2"
            isolated_mode_requested=1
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

[[ -n "$release_directory" ]] || { usage >&2; exit 2; }
[[ -n "$sparkle_bin_directory" ]] || { usage >&2; exit 2; }
if [[ "$isolated_mode_requested" -eq 1 && -z "$isolated_output_path" ]]; then
    fail "isolated output path must not be empty"
fi
[[ -d "$release_directory" ]] || fail "release directory does not exist"
[[ -d "$sparkle_bin_directory" ]] || fail "Sparkle bin directory does not exist"

if [[ -n "$isolated_output_path" ]]; then
    [[ "$download_url_prefix_explicit" -eq 1 ]] \
        || fail "isolated mode requires an explicit loopback HTTPS download URL prefix"
    validate_isolated_url || fail "isolated download URL prefix must be loopback HTTPS"
    output_validation="$(validate_isolated_output)" || fail "$output_validation"
    [[ ! -L "$release_directory" ]] || fail "isolated input directory must be physical"
fi

generate_appcast="$sparkle_bin_directory/generate_appcast"
expected_archive_name="MacPasteHistory-$expected_version-$expected_build.zip"
expected_url="$download_url_prefix$expected_archive_name"
archive_path="$release_directory/$expected_archive_name"
generated_appcast="$release_directory/appcast.xml"
destination_appcast="$REPO_ROOT/docs/appcast.xml"

[[ -x "$generate_appcast" ]] || fail "generate_appcast is missing or not executable"
[[ -f "$archive_path" ]] || fail "formal update archive is missing from the release directory"
[[ -f "$archive_path.sha256" ]] || fail "adjacent SHA-256 file is missing"
[[ -f "$SOURCE_INFO_PLIST" ]] || fail "source Info.plist is missing"
if [[ -n "$isolated_output_path" ]]; then
    [[ ! -L "$archive_path" && ! -L "$archive_path.sha256" ]] \
        || fail "isolated input archive and checksum must be physical files"
fi

if [[ "$allow_adhoc" -eq 1 ]]; then
    "$REPO_ROOT/scripts/verify-release-qa-package.sh" \
        "$archive_path" >/dev/null
else
    "$REPO_ROOT/scripts/verify-release-qa-package.sh" \
        --formal-update \
        "$archive_path" >/dev/null
fi

generation_directory="$release_directory"
verification_archive="$archive_path"
if [[ -n "$isolated_output_path" ]]; then
    staging_directory="$(mktemp -d /private/tmp/macpastehistory-isolated-appcast.XXXXXX)"
    case "$staging_directory" in
        /private/tmp/macpastehistory-isolated-appcast.*) ;;
        *) fail "unsafe isolated staging directory" ;;
    esac
    trap cleanup EXIT
    cp "$archive_path" "$archive_path.sha256" "$staging_directory/"
    generation_directory="$staging_directory"
fi

"$generate_appcast" \
    --download-url-prefix "$download_url_prefix" \
    --maximum-versions 10 \
    "$generation_directory"

generated_appcast="$generation_directory/appcast.xml"

[[ -f "$generated_appcast" ]] || fail "generate_appcast did not produce appcast.xml"
if [[ -n "$isolated_output_path" ]]; then
    cmp -s "$archive_path" "$generation_directory/$expected_archive_name" \
        || fail "staged archive differs from immutable input archive"
    cmp -s "$archive_path.sha256" "$generation_directory/$expected_archive_name.sha256" \
        || fail "staged checksum differs from immutable input checksum"
fi
expected_public_key="$(
    /usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' "$SOURCE_INFO_PLIST" 2>/dev/null || true
)"
[[ -n "$expected_public_key" ]] || fail "SUPublicEDKey is missing from source Info.plist"

"$REPO_ROOT/scripts/verify-sparkle-appcast.sh" \
    --appcast "$generated_appcast" \
    --archive "$verification_archive" \
    --expected-public-key "$expected_public_key" \
    --expected-version "$expected_version" \
    --expected-build "$expected_build" \
    --expected-url "$expected_url" \
    --require-cryptographic-signature

if [[ -n "$isolated_output_path" ]]; then
    destination_appcast="$isolated_output_path"
    output_validation="$(validate_isolated_output)" || fail "$output_validation"
    temporary_destination="$(mktemp "$(dirname "$destination_appcast")/.appcast.XXXXXX")"
    cp "$generated_appcast" "$temporary_destination"
    chmod 600 "$temporary_destination"
    /usr/bin/python3 - "$temporary_destination" "$destination_appcast" <<'PY' \
        || fail "isolated output path already exists or could not be published"
import os
import sys

try:
    os.link(sys.argv[1], sys.argv[2])
except OSError:
    raise SystemExit(1)
PY
    rm -f "$temporary_destination"
    temporary_destination=""
else
    mkdir -p "$(dirname "$destination_appcast")"
    temporary_destination="$destination_appcast.tmp.$$"
    cp "$generated_appcast" "$temporary_destination"
    mv "$temporary_destination" "$destination_appcast"
fi

echo "Verified appcast copied to: $destination_appcast"
