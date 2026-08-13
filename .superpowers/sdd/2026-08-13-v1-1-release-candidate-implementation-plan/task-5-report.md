# Task 5 Implementation Report — V1.0.5 → V1.1.0 Upgrade Evidence

**Branch:** `release/v1.1`

**RED checkpoint:** `4f28580` (`test: define v1.1 upgrade evidence contract`)

**GREEN checkpoint:** `304d0c3` (`test: prove v1.1 upgrade preservation`)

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
