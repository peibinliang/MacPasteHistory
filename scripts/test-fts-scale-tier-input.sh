#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RUNNER="$REPO_ROOT/scripts/run-fts-scale-matrix.sh"

for tiers in '10k 50k 100k' '10k,50k,100k'; do
    output="$(MACPASTE_FTS_TIERS="$tiers" MACPASTE_FTS_SAMPLE_COUNT=20 "$RUNNER" --check-release-inputs)"
    [[ "$output" == '10k 50k 100k' ]] || {
        echo "Release tier input was not normalized: $tiers" >&2
        exit 1
    }
done

for tiers in '10k' '10k 10k 100k' '10k,50k,invalid' '100k 50k 10k'; do
    if MACPASTE_FTS_TIERS="$tiers" MACPASTE_FTS_SAMPLE_COUNT=20 "$RUNNER" --check-release-inputs \
        >/dev/null 2>&1; then
        echo "Invalid release tier input was accepted: $tiers" >&2
        exit 1
    fi
done

if MACPASTE_FTS_TIERS='10k 50k 100k' MACPASTE_FTS_SAMPLE_COUNT=1 "$RUNNER" --check-release-inputs \
    >/dev/null 2>&1; then
    echo 'Release scale evidence accepted fewer than 20 samples.' >&2
    exit 1
fi

echo 'FTS scale tier input regression: PASS'
