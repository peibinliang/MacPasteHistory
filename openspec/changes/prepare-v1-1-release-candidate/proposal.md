## Why

V1.1 integrates four independently reviewed changes, but it needs a traceable
internal release candidate that cannot be mistaken for a distributable release.
The candidate must align final bundle metadata, commit-scoped artifacts, update
evidence, and release gates before any separately authorized publication action.

## What Changes

- Establish `1.1.0 (9)` as the final-compatible V1.1 candidate bundle version;
  record candidate identity in commit-scoped artifact names, manifests, and QA
  evidence rather than bundle-version fields.
- Define immutable internal RC ZIP and DMG artifacts, checksums, release notes,
  manifest requirements, and isolated QA sessions from one verified Universal
  Release application and clean source commit.
- Require isolated `1.0.5 (7)` to `1.1.0 (9)` update evidence that protects
  existing data and verifies V5, V6, and V7 convergence and recovery behavior.
- Aggregate automated, manual, product-decision, signing, notarization, QA,
  review, and readiness gates without allowing the readiness report to weaken
  a failed gate.
- Keep merge, tag, push, artifact upload, GitHub Release publication, and
  public appcast modification outside this change's execution authority.

## Capabilities

### New Capabilities

- `v1-1-release-candidate`: Final-version-compatible, commit-scoped internal
  release-candidate preparation and gated release handoff for V1.1.

### Modified Capabilities

- None.

## Impact

- Affects application version/build verification, release verification and
  packaging scripts, DMG and Sparkle ZIP tooling, upgrade fixtures, readiness
  aggregation, manual QA records, release documentation, and the V1.1 OpenSpec
  integration checklist.
- Depends on the V1.1 Pinned Slots, Tags and Smart Collections, Application
  Rules, and FTS5 Search V2 changes, plus local Xcode, Sparkle, Git, signing,
  and notarization tooling where their gates apply.
- Does not modify `docs/appcast.xml`, publish artifacts, merge branches, create
  or push tags, or create a GitHub Release.
