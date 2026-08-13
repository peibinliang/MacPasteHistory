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

## FixRound1: Reviewer follow-up

### RED

- RED commit: `2a457b5 test: cover immutable candidate publication gaps`
- The expanded 16-case contract failed exactly at all reviewer findings before
  production changes: an Info.plist-only archived-app mutation passed manifest
  verification; broken candidate signatures and missing Sandbox entitlement
  reported instead of failing; self-consistent `1.1.1 (9)` candidates passed;
  and simulated publish collision/failure overwrote or left partial output.

### GREEN

- Complete app tree binding now uses
  `scripts/release-candidate-app-tree-digest.py`. Canonical v1 digest input is
  a sorted UTF-8 relative-path stream below the physical app root. Each entry
  includes type, POSIX mode, path, and regular-file bytes or literal symlink
  target. Unsupported entries, broken links, and links escaping the app root
  are rejected. Resource forks/xattrs are deliberately excluded as transport
  metadata so the canonical value remains reproducible across ZIP extraction.
- The packager extracts its staged ZIP and records that archived app-tree
  digest as `App SHA-256`; it separately records `Source app SHA-256` and
  requires equality before publication. Candidate manifest verification safely
  extracts the ZIP, recomputes the complete archived tree digest, recomputes
  the physical source tree digest, and requires all three values to agree.
- Publishing now uses hard-link creation as an exclusive no-clobber primitive.
  A collision leaves the pre-existing target untouched. Any failure after the
  first published link rolls back only links created by this invocation; staged
  state is separately removed. The two named hooks are enabled only when
  `MACPASTE_HISTORY_RC_TEST_MODE=1`; unsupported hook values fail closed.
- Candidate package and manifest modes now require exact `1.1.0 (8)`, a valid
  strict code-signature verification, and a real App Sandbox entitlement.
  Ad-hoc identity may still be an internally labelled RC only when its
  integrity validation succeeds. Formal Developer ID/notarization requirements
  remain unchanged.
- The Sparkle regression candidate fixture was explicitly re-signed with the
  required Sandbox entitlement so it represents a valid internal candidate.

### Verification

```text
scripts/test-v1-1-release-candidate-packaging.sh  # PASS, 16 cases
scripts/test-sparkle-release-artifact-tooling.sh  # PASS
bash -n <all Task 3 shell scripts>                # PASS
git diff --check                                  # PASS
git status --short docs/appcast.xml               # empty
```

### Minor concern

The app-tree digest has an explicit v1 canonical algorithm and intentionally
excludes xattrs/resource forks. ZIP SHA-256 continues to bind the exact
transport artifact; the tree digest binds all portable app bundle contents.

## FixRound2: Manifest extraction precondition and Sandbox truth

### RED

- RED commit: `147555a test: cover candidate manifest extraction and sandbox truth`
- The new cases proved two defects before production changes: a validly signed
  app with `com.apple.security.app-sandbox = false` passed both candidate
  verification and packaging, and manifest verification invoked a second ZIP
  extraction even after its candidate package verifier had rejected a
  multiple-app archive. The extraction test prefixes `ditto` with a counting
  sentinel and expects exactly the package verifier's one extraction, proving
  the old manifest path reached its own extraction code.

### GREEN

- Candidate package verification now materializes code-signing entitlements in
  a private temporary plist and accepts `com.apple.security.app-sandbox` only
  when `PlistBuddy` reads the exact boolean `true`. Missing, malformed, text,
  or `false` values fail closed without printing entitlement contents.
- Candidate manifest package verification is now a hard extraction precondition.
  A package-verifier failure records the violation but does not create or use a
  manifest extraction directory. On success only, manifest verification creates
  a unique `mktemp -d` directory matching a safe owned pattern, extracts there,
  and cleans it through the guarded cleanup path. The tree-digest helper accepts
  canonicalized physical directories so temporary extraction roots do not alter
  the deterministic relative-path digest.

### Verification

```text
scripts/test-v1-1-release-candidate-packaging.sh  # PASS, 19 cases
scripts/test-sparkle-release-artifact-tooling.sh  # PASS
bash -n <all Task 3 shell scripts>                # PASS
git diff --check                                  # PASS
git status --short docs/appcast.xml               # empty
```

### Concern

Formal Developer ID/notarization behavior was not changed. Candidate manifest
verification deliberately still returns its complete violation report after a
package failure, but never inspects that rejected archive by extraction.

## FixRound3: Sandbox entitlement type integrity

### RED

- RED commit: `222c94c test: reject string sandbox entitlements`
- A strictly ad-hoc-signed fixture with
  `com.apple.security.app-sandbox` encoded as the string `"true"` passed both
  candidate package verification and packaging. This established that text
  output from `PlistBuddy Print` was insufficient to distinguish plist types.

### GREEN

- Candidate package verification now asks `plutil -type` for the escaped dotted
  entitlement key and requires the exact response `bool`; it separately reads
  the raw key value with `plutil -extract` and requires exactly `true`.
  Missing, malformed, number, string, and boolean-false values fail closed.
  Neither command output nor the entitlement payload is logged.

### Verification

```text
scripts/test-v1-1-release-candidate-packaging.sh  # PASS, 21 cases
scripts/test-sparkle-release-artifact-tooling.sh  # PASS
bash -n <all Task 3 shell scripts>                # PASS
git diff --check                                  # PASS
git status --short docs/appcast.xml               # empty
```
