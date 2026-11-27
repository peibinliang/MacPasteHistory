# V1.1 Release Candidate Design

> **Historical design artifact (2026-08-13):** Written before `v1.0.6 (8)` was published on `main`. The canonical V1.1 bundle target is now `1.1.0 (9)` with `v1.0.6` (`599d31f433d5ae5407c8d8b2f7ed19b891c9c617`) as the public appcast baseline; see `openspec/changes/prepare-v1-1-release-candidate/`.

**Date:** 2026-08-13

**Branch:** `release/v1.1`

**Approved bundle version:** `1.1.0 (8)`

**Final tag, after all gates pass:** `v1.1.0`

## Purpose

Prepare a traceable V1.1 release candidate for the four integrated V1.1
changes without treating an internal candidate as a distributable release.
The release work must align bundle metadata, packaging, update verification,
manual evidence, and release tooling before any merge, tag, public appcast, or
GitHub Release action occurs.

This design covers release-candidate preparation and its evidence boundaries.
It does not approve any pending product decision, Developer ID signing,
notarization waiver, merge to `main`, tag creation, push, or GitHub Release.

## Version And Lifecycle

The V1.1 candidate uses the final semantic bundle version `1.1.0` and build
number `8`. Candidate identity is recorded in artifact names, manifests, QA
sessions, and the source commit; it is not encoded as a prerelease value in
`CFBundleShortVersionString` or `CFBundleVersion`.

The lifecycle is:

1. Prepare and verify `1.1.0 (8)` on `release/v1.1`.
2. Generate commit-scoped internal RC artifacts and complete the release gates.
3. Resolve or explicitly waive every applicable pending decision.
4. Obtain explicit authorization before merging `release/v1.1` into `main`.
5. Rebuild and reverify final artifacts from the resulting clean `main` commit.
6. Obtain separate explicit authorization before creating and pushing
   `v1.1.0`, publishing the GitHub Release, or updating the public appcast.

The final tag points to the approved post-merge `main` commit whose release
metadata and public appcast state have been verified. It does not point merely
to the former release-branch tip. Existing tags are immutable.

V1.0.5's ad-hoc release waiver is version-specific and does not apply to
V1.1. A V1.1 ad-hoc distribution would require its own explicit, scoped product
decision. An ad-hoc internal RC is allowed only when it remains clearly marked
as non-distributable and continues to fail formal signing, notarization, and
strict-final gates.

## Candidate Artifacts

Each RC is immutable and tied to one clean source commit. Its output directory
contains at least:

- `MacPasteHistory-1.1.0-8-rc.<short-sha>.dmg`
- `MacPasteHistory-1.1.0-8-rc.<short-sha>.dmg.sha256`
- `MacPasteHistory-1.1.0-8-rc.<short-sha>.zip`
- `MacPasteHistory-1.1.0-8-rc.<short-sha>.zip.sha256`
- release notes
- a package manifest linking the commit, bundle identity, version/build,
  architecture, signature, entitlements, notarization status, app checksum,
  artifact checksums, and packaging commands
- an isolated QA session directory containing logs and evidence references

The DMG and Sparkle ZIP must be produced from the same verified Universal
Release application. A new reproducible DMG builder and verifier must validate
the mounted layout, one expected application, bundle identity, version/build,
architecture, signature state, checksum, and absence of unexpected payloads.
The ZIP continues to use the existing archive and Sparkle safety checks, with
the V1.1 version/build supplied explicitly where a reusable verifier supports
parameters.

RC artifacts never modify the public `docs/appcast.xml`, public feed, GitHub
Release, or an existing release directory. A source change after packaging
invalidates that candidate and requires a new commit-scoped RC; old candidates
are retained as evidence rather than overwritten.

Final distributable artifacts are rebuilt from the approved clean `main`
commit and use these names:

- `MacPasteHistory-1.1.0-8.dmg`
- `MacPasteHistory-1.1.0-8.zip`

Renaming an RC artifact is not a valid final build.

## Upgrade Verification

RC update testing uses an isolated local HTTPS feed and appcast. It must not
write to or be fetched from the public feed. The primary upgrade path is
`1.0.5 (7) -> 1.1.0 (8)` using a source-attributed V1.0.5 baseline and the
exact RC application under test.

Upgrade evidence must verify:

- text and image History, favorites, usage counters, settings, shortcuts, AI
  preferences, and local AI credential behavior remain intact;
- V5 Pinned Slots, V6 Tags and Smart Collections, and V7 Search V2 converge to
  the same schema and observable state as a fresh `1.1.0 (8)` database;
- Application Rules migrate legacy blocked-app preferences idempotently while
  preserving later user edits and the documented fail-safe boundary;
- supported FTS5/trigram environments reach V7, while unsupported or invalid
  runtime capability remains usable on V6 with bounded relational fallback and
  can retry later;
- app restart, update restart, failed download, invalid signature, migration
  failure, and interrupted verification do not corrupt the baseline data;
- failed upgrade tests preserve the immutable baseline and retain the failed
  database copy and payload-free diagnostics for review.

All retries operate on isolated copies. A failed migration or upgrade must not
be repaired in place on the authoritative baseline.

## Work Breakdown

The release OpenSpec change is divided into six independently reviewable work
groups.

### 1. Version And Verifier Alignment

- Update the application to `1.1.0 (8)`.
- Update the release guide, QA template, release notes, version verifier,
  Sparkle configuration verifier, readiness report, and applicable fixtures.
- Replace hard-coded V1.0.5 upgrade labels with the V1.0.5-to-V1.1.0 contract.
- Add negative tests that reject stale `1.0.5 (7)` release targets outside
  intentional historical fixtures and release history.

### 2. RC Artifact Tooling

- Add tests-first DMG build and verification tooling.
- Produce the DMG, Sparkle ZIP, checksums, manifest, notes, and QA session from
  one explicit application and output directory.
- Reject ambiguous app discovery, pre-existing outputs, mismatched identities,
  symlinks or unexpected mounted content, checksum drift, and cross-commit
  artifact reuse.
- Preserve the distinction between internal ad-hoc validation and formal
  Developer ID/notarized distribution.

### 3. Upgrade And Data Evidence

- Add V1.0.5-to-V1.1.0 isolated update fixtures and tests.
- Exercise V5/V6/V7 migrations, capability fallback/retry, app restart, and
  data-preservation assertions.
- Record failure rollback and immutable-baseline behavior.
- Keep local RC appcasts and update archives outside the public feed.

### 4. Automated Gates

The RC automated gate requires all of the following:

- strict validation of all four V1.1 OpenSpec feature changes and the release
  change;
- focused suites and the complete XCTest suite with zero failures;
- at least 80% differential coverage for added or modified executable
  production Swift lines using a retained `xcresult` and reproducible method;
- Debug arm64 and Universal Release builds;
- supported macOS 14 and macOS 15 verification evidence;
- fixed-seed 10k, 50k, and 100k Search V2 correctness, cancellation,
  migration/rebuild, latency, and recorded memory evidence;
- Xcode file-reference, privacy-log, usage-description, migration, release
  identity, signature, entitlements, and clean-worktree checks;
- DMG/ZIP identity, checksum, installation, launch, smoke, and isolated update
  verification.

A skipped or unavailable required destination is not a pass unless an explicit
product decision changes the release scope.

### 5. Manual And Product Gates

An internal RC may be built while these items are open, but it cannot be
declared release-ready, merged, tagged, or distributed:

- PD-014: Search V2 memory-gate semantics;
- PD-015: complete GUI, VoiceOver, external-app, three-language, layout,
  restart, cleanup, failure-path, and upgrade manual QA ownership or waiver;
- PD-016: immediate versus confirmed Application Rule removal;
- PD-017: forward-only handling of historical distributed TDD chronology
  deviations;
- PD-018: macOS 14 and macOS 15 runner or physical-host evidence;
- Developer ID Application signing and Apple notarization, or a new V1.1-only
  distribution waiver that states the Gatekeeper and Accessibility-permission
  consequences.

Historical RED/GREEN ordering requirements that cannot be recreated remain
visibly unchecked. If PD-017 is approved, a forward-only waiver records the
deviation; Git history, timestamps, and old checkboxes are never rewritten to
manufacture evidence.

### 6. Independent Verification

The implementation agent cannot self-approve the release change. After each
implementation loop:

1. An independent QA subagent audits tests, artifacts, manifests, logs, and
   evidence provenance.
2. An independent reviewer audits correctness, privacy, migration, rollback,
   update identity, signing boundaries, and unrelated changes.
3. P0/P1 findings receive tests-first fixes and another QA/review pass.
4. The final readiness report lists every pass, blocker, warning, retained
   artifact, and unresolved product decision without upgrading indirect or
   scoped evidence into formal proof.

## Failure Handling

Any required-gate failure stops the release pipeline. It must not merge to
`main`, create or move a tag, update the public appcast, push release state, or
create a GitHub Release.

Failure output includes payload-free logs, the relevant `xcresult`, manifest,
checksums, environment identity, and an explicit failed-gate result. Clipboard
payloads, API keys, credentials, and private history are never included.

Upgrade and migration failures retain the source-attributed baseline and the
failed isolated copy. Artifact failure retains the rejected output only when
safe and useful for diagnosis; it is clearly quarantined and cannot be selected
by later packaging or publication commands.

After a fix, the branch receives a new commit and the pipeline creates a new
commit-scoped candidate. It never mutates or overwrites the previous RC.

## External-Action Boundaries

The following are separate external actions and each requires explicit user
authorization at execution time:

- merge `release/v1.1` into `main`;
- create the final `v1.1.0` tag;
- push commits or tags;
- publish or modify a GitHub Release;
- upload artifacts;
- update the public Sparkle appcast or feed.

Approval of this design authorizes local design, OpenSpec, implementation,
testing, packaging of internal RC artifacts, and local evidence generation. It
does not authorize any of the external actions above.

## Completion Criteria

The release-candidate change is implementation-ready when its OpenSpec proposal,
design, specs, and tasks reproduce this design without weakening a gate. The RC
is ready for human release consideration only when automated checks pass,
manual evidence is complete or explicitly waived, all applicable decisions are
recorded, independent QA and review find no P0/P1 issues, and the worktree is
clean.

The V1.1 release itself is complete only after separately authorized merge,
final-main rebuild and verification, immutable `v1.1.0` tag, DMG/ZIP/appcast
publication, GitHub Release creation, and post-publication update verification
all succeed.
