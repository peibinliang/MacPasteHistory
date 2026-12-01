#!/usr/bin/env bash
set -euo pipefail

usage() {
    echo 'Usage: verify-v1-1-public-appcast-baseline.sh --repo-root PATH --baseline-commit SHA --candidate-commit SHA' >&2
    exit 2
}

repo_root=""
baseline_commit=""
candidate_commit=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --repo-root) repo_root="${2:-}"; shift 2 ;;
        --baseline-commit) baseline_commit="${2:-}"; shift 2 ;;
        --candidate-commit) candidate_commit="${2:-}"; shift 2 ;;
        *) usage ;;
    esac
done

[[ -d "$repo_root" && "$baseline_commit" =~ ^[0-9a-f]{40}$ \
    && "$candidate_commit" =~ ^[0-9a-f]{40}$ ]] || usage
[[ "$(git -C "$repo_root" rev-parse --show-toplevel 2>/dev/null)" == "$(cd "$repo_root" && pwd -P)" ]] || usage
public_appcast="$repo_root/docs/appcast.xml"
[[ -f "$public_appcast" && ! -L "$public_appcast" ]] || {
    echo 'Public appcast must be a physical regular file.' >&2
    exit 1
}

git -C "$repo_root" cat-file -e "$baseline_commit^{commit}" \
    && git -C "$repo_root" cat-file -e "$candidate_commit^{commit}" \
    && git -C "$repo_root" merge-base --is-ancestor "$baseline_commit" "$candidate_commit" || {
    echo 'Candidate commit does not descend from the fixed release baseline.' >&2
    exit 1
}

baseline_blob="$(git -C "$repo_root" rev-parse "$baseline_commit:docs/appcast.xml")" || exit 1
candidate_blob="$(git -C "$repo_root" rev-parse "$candidate_commit:docs/appcast.xml")" || exit 1
working_blob="$(git -C "$repo_root" hash-object "$public_appcast")" || exit 1
if [[ "$baseline_blob" != "$candidate_blob" || "$baseline_blob" != "$working_blob" ]]; then
    echo 'Public appcast differs from the fixed release baseline.' >&2
    exit 1
fi

echo 'Public appcast matches the fixed release baseline in both candidate commit and working tree.'
