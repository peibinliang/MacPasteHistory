#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_ROOT="$(mktemp -d /private/tmp/macpastehistory-ed-signature.XXXXXX)"
trap 'rm -rf "$TEST_ROOT"' EXIT

archive="$TEST_ROOT/update.zip"
printf 'isolated update archive fixture\n' >"$archive"

# These keys exist only in this disposable fixture; release credentials are never read.
credentials="$(/usr/bin/swift -e '
import CryptoKit
import Foundation
let archive = URL(fileURLWithPath: CommandLine.arguments[1])
let key = Curve25519.Signing.PrivateKey()
let bytes = try Data(contentsOf: archive)
let signature = try key.signature(for: bytes)
print(key.publicKey.rawRepresentation.base64EncodedString())
print(signature.base64EncodedString())
print(Curve25519.Signing.PrivateKey().publicKey.rawRepresentation.base64EncodedString())
' "$archive")"
public_key="$(printf '%s\n' "$credentials" | /usr/bin/sed -n '1p')"
signature="$(printf '%s\n' "$credentials" | /usr/bin/sed -n '2p')"
wrong_key="$(printf '%s\n' "$credentials" | /usr/bin/sed -n '3p')"

verifier="$REPO_ROOT/scripts/verify-sparkle-ed-signature.swift"

expect_failure() {
    local label="$1"
    shift
    if /usr/bin/swift "$verifier" "$@" >/dev/null 2>&1; then
        echo "FAIL: $label unexpectedly passed" >&2
        exit 1
    fi
}

if ! /usr/bin/swift "$verifier" "$archive" "$public_key" "$signature"; then
    echo "FAIL: valid archive signature rejected" >&2
    exit 1
fi
echo "PASS: valid archive signature accepted"

expect_failure "wrong public key" "$archive" "$wrong_key" "$signature"
expect_failure "malformed public key" "$archive" "invalid" "$signature"
expect_failure "malformed signature" "$archive" "$public_key" "invalid"

printf 'tampered\n' >>"$archive"
expect_failure "modified archive bytes" "$archive" "$public_key" "$signature"
echo "PASS: wrong key, malformed inputs, and modified archive rejected"
