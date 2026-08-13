# Task 5 Implementation Report — V1.0.5 → V1.1.0 Upgrade Evidence

**Branch:** `release/v1.1`

**RED checkpoint:** `4f28580` (`test: define v1.1 upgrade evidence contract`)

**GREEN checkpoint:** `304d0c3` (`test: prove v1.1 upgrade preservation`)

**Fix Round 1 RED checkpoint:** `bb1f8e2` (`test: expose v1.1 upgrade evidence provenance gaps`)

**Fix Round 1 GREEN checkpoints:** `6730592`, `698772b`, `e97be67`, `c1eb5d0`

## Result

Task 5 is implemented and locally verified. The new automated evidence is
strictly scoped to database migration, settings preservation, and local AI
credential presence. It does not claim GUI, Sparkle, installed-update,
signature, restart, or final-release evidence, and every manual QA row remains
`⬜ Not run`.

## RED Evidence

The focused XCTest command compiled the real unit-test target and failed on the
intentionally missing combined fixture seam:

```text
Cannot find type 'PublishedV105UpgradeCandidate' in scope
Type 'LegacyMigrationFixtures' has no member 'createImmutablePublishedV105UpgradeBaseline'
```

The failure was caused by the absent source-attributed V1.0.5 database/settings/
credential boundary, not test infrastructure. The shell contract also failed
because `scripts/verify-v1-1-upgrade-evidence.sh` did not exist.

## Implemented Contract

- `LegacyMigrationFixtures` now creates a synthetic V1.0.5 V4 baseline attributed
  to tag `v1.0.5` and commit
  `6675a9b5d345d8c119de03099f318784383ea4b0`.
- The baseline contains two synthetic History rows (text and image), favorite
  state, capture/reuse/paste counters, representative settings, shortcut, AI
  preferences, local credential fixture, and enabled/disabled legacy blocked
  applications.
- The authoritative baseline files are read-only. A deterministic SHA-256 binds
  every relative path and regular-file byte sequence. Every migration and retry
  operates on a uniquely named temporary copy, and tests compare the baseline
  checksum before and after each workflow.
- The four planned XCTest cases prove supported V4→V5→V6→V7 convergence against
  a fresh schema, unavailable FTS behavior at V6 plus fresh-copy retry to V7,
  V5/V6/V7 rollback, and reopen preservation for Slots, Tags, Collections,
  Application Rules, indexed search, settings, shortcut, AI preferences, and
  credential presence.
- SQLite `integrity_check` and `foreign_key_check` are asserted.
- The verifier requires exact `1.1.0 (8)` and candidate commit, source identity,
  matching immutable-baseline checksums, a passing/non-skipped focused xcresult,
  supported/unavailable capability summaries, schema versions, database health,
  and rollback/fresh-copy retry outcomes.
- Verifier fixtures reject missing files, missing xcresult, failed xcresult,
  changed checksum, wrong version or commit, placeholders, payload-shaped logs,
  GUI/Sparkle claims, incorrect schema outcomes, reused retry copies, and failed
  integrity checks.

## Verification

### Focused upgrade suite

```text
Executed 4 tests, with 0 failures (0 unexpected)
** TEST SUCCEEDED **
```

Final focused result bundle:

```text
/Users/peibin/Library/Developer/Xcode/DerivedData/MacPasteHistory-awiwxtplxobenwdpvorbtrqhtjax/Logs/Test/Test-MacPasteHistory-2026.08.14_01-07-03-+0800.xcresult
```

### Focused plus adjacent migration/cross-change suite

The required V11 upgrade, MigrationManager V5/V6/V7, and V11 cross-change tests
were run together after the GREEN commit:

```text
Executed 33 tests, with 0 failures (0 unexpected)
** TEST SUCCEEDED **
```

Final adjacent result bundle:

```text
/Users/peibin/Library/Developer/Xcode/DerivedData/MacPasteHistory-awiwxtplxobenwdpvorbtrqhtjax/Logs/Test/Test-MacPasteHistory-2026.08.14_01-07-49-+0800.xcresult
```

### Tooling and safety checks

```text
PASS: V1.1 upgrade evidence verifier contract
Xcode file references: PASS (274 checked, 0 missing)
Privacy log safety: PASS (156 Swift files, 0 direct console calls)
Privacy usage descriptions: PASS (2 required, 0 violations)
bash -n: PASS
git diff --check: PASS
docs/appcast.xml: unchanged
```

## Files

- Created `MacPasteHistoryTests/V11UpgradeEvidenceTests.swift`.
- Extended `MacPasteHistoryTests/TestSupport/LegacyMigrationFixtures.swift`.
- Regenerated `MacPasteHistory.xcodeproj/project.pbxproj` in the RED checkpoint.
- Created `scripts/verify-v1-1-upgrade-evidence.sh`.
- Created `scripts/test-v1-1-upgrade-evidence-verifier.sh`.
- Updated `docs/release/manual-qa-record.md` with the exact automated/manual
  evidence boundary and verifier command; no manual result was promoted.

## Boundaries

- No production migration logic changed.
- No real clipboard payload, API key, credential value, or private History was
  used or logged.
- No merge, tag, push, release, artifact upload, or appcast modification occurred.
- Genuine installed V1.0.5 → V1.1.0 Sparkle/manual upgrade evidence remains a
  release gate for Tasks 6–8.

## Fix Round 1

Independent review identified four provenance/coverage gaps. The RED checkpoint
proved that the former verifier accepted an unrelated one-test xcresult plus
operator-authored summaries, accepted a fake xcrun in production mode, lacked a
real evidence producer, injected V5 failure before its first DDL, and did not
reopen Application Rules from the same persistent defaults domain.

The corrected implementation retains one payload-free XCTest attachment from
each of the four exact test identifiers and exports those attachments from the
retained xcresult. It requires exactly four passing, non-skipped tests owned by
the `MacPasteHistoryTests` target, binds production collection to a clean
candidate commit and fixed `/usr/bin/xcrun`, and confines tool substitution and
test artifacts to explicitly marked test mode.

The suite checks a committed source-attributed baseline contract SHA while each
test also compares its physical immutable baseline checksum before and after
every workflow. V5 now fails on the migration-record insert after table DDL and
proves table/record rollback. Rules are imported once, edited/added, and then
verified exactly through a new config over the same persistent suite, including
legacy enabled/disabled fail-safe values.

The production closure on clean commit `c1eb5d0` exported exactly four XCTest
attachments, collected them, and passed the formal verifier. Focused XCTest was
4/4 and the focused-plus-adjacent selection was 33/33, both with zero failures.
Producer/verifier negative contracts, Xcode references, privacy scans, bash
syntax, diff checks, and appcast no-change checks passed. Manual QA rows remain
`⬜ Not run`; this evidence makes no GUI or Sparkle claim.

## Fix Round 2

**RED checkpoint:** `3572e68` (`test: reject relabeled upgrade evidence and path escapes`)

**GREEN checkpoint:** `183cbd3` (`test: attest upgrade evidence in a single run`)

Round 2 removes the remaining relabeling boundary. Production collection now
requires a clean exact HEAD and absent result path, creates a unique run ID, and
runs the exact four focused tests itself. Candidate commit, run ID, the actual
immutable baseline digest, and the separate frozen source-contract digest are
written by the tests into their retained attachments; the collector never adds
or replaces attestation fields after the test run.

The formal verifier re-exports the four attachments from the retained xcresult,
checks their exact target/test identity and attestation fields against the
produced summaries, and verifies a canonical JSON producer manifest containing
the candidate commit, run ID, and SHA-256 for every artifact including the
xcresult tree. Attachment extraction rejects absolute paths, `..`, symlinks,
non-regular files, parent-directory symlinks, and resolution outside its private
export root. Producer output must be absent and is assembled in a private
directory before publication.

The attachment-containment, producer, verifier, bash syntax, Python compile, and
diff checks pass at `183cbd3`. The local execution service then rejected Xcode
execution because its usage quota was exhausted, so focused/adjacent XCTest and
the production collector closure must be rerun before this round is considered
fully verified. This is explicitly recorded as an execution blocker, not a test
pass, and no manual QA row was changed.

## Final Atomic Publication Correction

**RED checkpoint:** `194617f` (`test: expose upgrade publication races`)

**GREEN checkpoint:** `ad4386d` (`test: publish upgrade evidence exclusively`)

The last atomicity audit proved that `mv -n` can nest a staged directory into a
destination created after the absence check, and that a failing xcodebuild can
leave a partial result before the former cleanup trap exists. The collector now
installs its ownership-aware trap before any operation that may create the
result or staging directory. Partial results are removed only when this run
created the formerly absent path and its captured filesystem identity still
matches; a racing replacement is never removed.

Publication uses macOS `renameatx_np(..., RENAME_EXCL)` through the scoped Python
helper, with physical same-parent/same-filesystem validation. A collision fails
without nesting, overwriting, modifying, or deleting the competing directory.
After rename, the published directory must preserve the staged device/inode,
the stage path must be gone, and the existing canonical manifest check ensures
the exact expected top-level artifact set. Post-publication source drift cleanup
continues to use the captured publication identity guard.

Producer, verifier, attachment containment, all-shell syntax, Python compile,
diff, and appcast checks pass at `ad4386d`. No Xcode runtime retry was attempted.

## Fix Round 3

**RED checkpoint:** `cb99caa` (`test: expose upgrade summary and source drift gaps`)

**GREEN checkpoint:** `ba6c3fa` (`test: bind upgrade summaries and source tree`)

Round 3 prevents a caller from changing substantive produced summaries and
recomputing the public artifact manifest. The formal verifier now privately
re-exports the exact four retained attachments and requires each produced
capability/rollback/reopen summary to be byte-identical to its corresponding
attachment. It also enforces an exact typed key schema with no extras. The
separate database-health summary remains derived from the supported attachment
and is checked against its integrity/FK conclusions.

Attachment manifest parsing validates an exact four-row list and unique exact
identifiers before constructing a map, preventing duplicate-key collapse. The
collector records the candidate Git tree in its canonical manifest and rechecks
exact HEAD, tree, and clean state before the run, after the test run, after
xcresult inspection/export, and immediately before manifest publication. Any
drift exits before a successful evidence output can be claimed.

Attachment containment, producer, verifier, bash syntax, Python compile, diff,
and appcast no-change contracts pass at `ba6c3fa`. Xcode runtime verification
remains intentionally unclaimed because the local execution usage gate remains
blocked; the previously documented focused/adjacent and attested-run runtime
gates still require rerun.

## Fix Round 4/5

**RED checkpoint:** `821c4a9` (`test: expose upgrade identity and publication gaps`)

**GREEN checkpoint:** `e775899` (`test: atomically bind upgrade evidence identity`)

**Final GREEN correction:** `a07ed95` (`test: finalize atomic upgrade evidence contract`)

The final trust-binding round rejects an old genuine xcresult relabeled as a new
candidate, mixed run IDs, source attribution/contract drift, and arbitrary
marker source trees. Every retained/produced attachment must name the exact
expected commit, one common run ID, tag `v1.0.5`, frozen source commit, and frozen
source-contract digest. In production, the expected commit object must exist in
the repository and its resolved Git tree must exactly match the canonical
manifest's source tree.

Collection now builds every artifact and its canonical manifest inside a
private sibling staging directory on the output filesystem. It checks source
identity after manifest generation and immediately before no-clobber atomic
publication, then checks once more after publication. The final destination
must remain absent throughout. Failure cleanup removes only the owned staging
directory, collector-created xcresult, or an owned publication whose filesystem
identity still matches; a racing or pre-existing third-party output is never
removed. Thus no failed stage can expose a partial directory as successful
evidence.

Producer, formal verifier, attachment containment, bash syntax, Python compile,
diff, and appcast no-change contracts pass at `e775899`. Per instruction, no
Xcode retry was attempted; runtime gates remain explicitly unclaimed.

The first parent-side rerun after `e775899` exposed an uncommitted verifier-test
syntax error and an over-broad static producer assertion. Therefore `e775899`
is not treated as the final verified checkpoint. `a07ed95` fixes both, binds the
metadata plist's run ID/source tree to the canonical marker, and was verified by
running each producer/verifier contract separately with an explicit zero exit,
plus `bash -n` over every shell script, Python compilation, diff checking, and
the appcast no-change check. All reported zero exits.
