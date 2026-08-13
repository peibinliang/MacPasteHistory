# Task 3 Report: Immutable V1.1 RC ZIP And Manifest

## Scope and result

Task 3 is GREEN on `release/v1.1` at `95c0a30` (`feat: package immutable
v1.1 candidates`). It provides explicit-app, commit-scoped internal RC ZIP
packaging and candidate-mode verification. It does not create a real release
candidate, modify `docs/appcast.xml`, publish anything, create a tag, or relax
the formal Developer ID/notarization gates.

## RED evidence

- RED checkpoint: `5f1c1f1 test: define immutable v1.1 candidate contract`
- Command: `scripts/test-v1-1-release-candidate-packaging.sh`
- Observed result:

  ```text
  Status: FAIL
  - clean explicit candidate: package-v1-1-release-candidate.sh does not exist or is not executable.
  ```

- This was the expected production-interface failure: the contract test and
  its fixture were present, while the packaging entry point was absent.
- No RED history was rewritten or reverted.

## Test correction

- Commit: `a92a134 test: fix multiple-app candidate fixture`
- The fixture originally called `ditto` with multiple source paths, which the
  local macOS `ditto` rejects before the verifier can receive the archive.
  The scoped correction writes the same two-top-level-app ZIP with Python's
  standard zip implementation. It retains the behavioral assertion that the
  candidate verifier rejects multiple physical `.app` bundles.

## GREEN implementation

- Commit: `95c0a30 feat: package immutable v1.1 candidates`
- New entry point:

  ```text
  scripts/package-v1-1-release-candidate.sh \
    --app /absolute/path/to/粘易.app \
    --output-dir /absolute/path/to/empty-rc-directory \
    --release-notes /absolute/path/to/V1.1-release-notes.md
  ```

- Required source state: clean `release/v1.1` worktree.
- Required app identity: physical `粘易.app`, bundle ID
  `com.peibin.MacPasteHistory`, version/build `1.1.0 (8)`, and a universal
  executable containing `x86_64` and `arm64`.
- Produced names:

  ```text
  MacPasteHistory-1.1.0-8-rc.<12-lowercase-sha>.zip
  MacPasteHistory-1.1.0-8-rc.<12-lowercase-sha>.zip.sha256
  MacPasteHistory-1.1.0-8-rc.<12-lowercase-sha>-release-notes.md
  release-candidate-manifest.md
  ```

- The packager canonicalizes inputs, rejects symlinks and app/output nesting,
  requires an existing empty output directory, refuses every target-name
  collision, stages below that explicit output directory, verifies staged ZIP
  and manifest, then moves completed files into place.
- Candidate manifest evidence includes the full Git commit, source app,
  checksum of the app executable, ZIP checksum, architecture, signature,
  authority, Team ID, notarization state, exact packaging command, and
  `Distribution status = Internal RC only`.
- `verify-release-qa-package.sh --candidate-name rc.<sha>` requires a safe ZIP
  with exactly one physical `粘易.app` and exact commit-scoped filename. It
  reports ad-hoc/failed local signature checks and missing Sandbox entitlement
  as non-distributable internal RC state. It does not call such output a formal
  pass.
- `--formal-update` remains separate: it still requires Developer ID
  Application signing, a Team ID, strict signature validation, notarization
  acceptance from `spctl`, final (non-RC) naming, bundle identity, and Sparkle
  bundle verification.
- `verify-release-qa-manifest.sh --candidate-name ... --expected-commit ...`
  validates candidate identity, artifact paths, checksums against both source
  executable and ZIP, universal architecture declaration, and the internal-only
  distribution boundary.

## Verification run after GREEN

All commands were run from the repository root after commit `95c0a30`:

```text
scripts/test-v1-1-release-candidate-packaging.sh
scripts/test-sparkle-release-artifact-tooling.sh
bash -n scripts/package-v1-1-release-candidate.sh \
  scripts/test-v1-1-release-candidate-packaging.sh \
  scripts/verify-release-qa-package.sh \
  scripts/verify-release-qa-manifest.sh \
  scripts/test-sparkle-release-artifact-tooling.sh
git diff --check
git status --short docs/appcast.xml
```

Observed results:

- RC packaging contract: `Status: PASS`, `Failures: 0` across nine required
  cases.
- Sparkle artifact regression: `Status: PASS`, `Failures: 0`.
- Shell syntax and whitespace checks passed.
- `git status --short docs/appcast.xml` was empty.

The contract test creates its signed universal fixture and candidate artifacts
only below a unique `/private/tmp/macpastehistory-v1-1-rc-packaging.*`
directory; its cleanup removes those fixture outputs. No durable real RC ZIP or
manifest was created because Task 3 implements tooling and no verified Release
app/output directory was supplied for an operator run.

## Files changed

- `scripts/package-v1-1-release-candidate.sh`
- `scripts/verify-release-qa-package.sh`
- `scripts/verify-release-qa-manifest.sh`
- `scripts/test-v1-1-release-candidate-packaging.sh` (the separate test-fix
  commit)

## Self-review and remaining concerns

- Reviewed the final focused diff and confirmed it contains no public appcast
  mutation, release publishing, tag creation, or external action.
- Confirmed collision refusal precedes staging and staging cleanup is limited to
  the recognized unique staging-directory pattern.
- The app checksum intentionally represents the executable SHA-256, making the
  manifest value deterministic and verifiable without copying the physical app
  into the output directory. ZIP checksum covers the full archive.
- A real internal candidate remains subject to operator-provided universal
  Release app evidence. A formal distributable release remains blocked until
  Developer ID signing, notarization, the other release tasks, manual/product
  gates, and separate authorization are completed.
