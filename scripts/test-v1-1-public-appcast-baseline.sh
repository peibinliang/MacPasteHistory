#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERIFIER="$REPO_ROOT/scripts/verify-v1-1-public-appcast-baseline.sh"
TEST_ROOT="$(mktemp -d /private/tmp/macpastehistory-appcast-baseline.XXXXXX)"
trap 'rm -rf "$TEST_ROOT"' EXIT

fixture="$TEST_ROOT/repository"
mkdir -p "$fixture/docs"
git -C "$fixture" init -q
printf '<feed>published</feed>\n' >"$fixture/docs/appcast.xml"
git -C "$fixture" add docs/appcast.xml
git -C "$fixture" -c user.name=Fixture -c user.email=fixture@example.invalid commit -qm 'Publish feed'
baseline="$(git -C "$fixture" rev-parse HEAD)"

printf 'candidate source\n' >"$fixture/source.txt"
git -C "$fixture" add source.txt
git -C "$fixture" -c user.name=Fixture -c user.email=fixture@example.invalid commit -qm 'Build candidate'
candidate="$(git -C "$fixture" rev-parse HEAD)"
"$VERIFIER" --repo-root "$fixture" --baseline-commit "$baseline" --candidate-commit "$candidate"

printf '<feed>candidate changed public feed</feed>\n' >"$fixture/docs/appcast.xml"
git -C "$fixture" add docs/appcast.xml
git -C "$fixture" -c user.name=Fixture -c user.email=fixture@example.invalid commit -qm 'Change public feed'
drifted_candidate="$(git -C "$fixture" rev-parse HEAD)"
if "$VERIFIER" --repo-root "$fixture" --baseline-commit "$baseline" --candidate-commit "$drifted_candidate"; then
    echo 'A candidate commit with a changed public appcast was accepted.' >&2
    exit 1
fi

git -C "$fixture" switch -q --detach "$candidate"
printf '<feed>working tree drift</feed>\n' >"$fixture/docs/appcast.xml"
if "$VERIFIER" --repo-root "$fixture" --baseline-commit "$baseline" --candidate-commit "$candidate"; then
    echo 'A changed working-tree public appcast was accepted.' >&2
    exit 1
fi

printf '<feed>published</feed>\n' >"$fixture/docs/appcast.xml"
if "$VERIFIER" --repo-root "$fixture" --baseline-commit 0000000000000000000000000000000000000000 --candidate-commit "$candidate"; then
    echo 'A missing baseline commit was accepted.' >&2
    exit 1
fi
if "$VERIFIER" --repo-root "$fixture" --baseline-commit "$drifted_candidate" --candidate-commit "$candidate"; then
    echo 'A baseline newer than the candidate commit was accepted.' >&2
    exit 1
fi

printf 'Public appcast baseline regression: PASS\n'
