# V1.1 Release Candidate Implementation Plan

> **Historical planning artifact (2026-08-13):** Written before `v1.0.6 (8)` was published on `main`. The active V1.1 target was subsequently bumped from `1.1.0 (8)` to `1.1.0 (9)` and the public appcast baseline aligned to `v1.0.6` (`599d31f433d5ae5407c8d8b2f7ed19b891c9c617`) in `openspec/changes/prepare-v1-1-release-candidate/` and `docs/release/RELEASE_PREP_GUIDE.md`.

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Prepare a traceable, locally verifiable `1.1.0 (8)` release candidate with commit-scoped DMG/ZIP artifacts, V1.0.5-to-V1.1.0 upgrade evidence, and release gates that cannot confuse an internal RC with a distributable release.

**Architecture:** Treat the source application as one explicit immutable input and make every RC artifact derive from its clean Git commit, bundle identity, version/build, and signature state. Keep version verification, ZIP/manifest packaging, DMG packaging, upgrade evidence, and readiness aggregation as separate shell boundaries with isolated tests; the final report consumes their machine-verifiable outputs but cannot weaken their individual gates.

**Tech Stack:** Swift 6, XCTest, XcodeGen, Bash, PlistBuddy/plutil, `ditto`, `hdiutil`, `shasum`, `codesign`, `spctl`, `lipo`, Sparkle 2.9.2, SQLite, OpenSpec, Git.

## Global Constraints

- Read and follow `AI_CODING_RULES.md` before every implementation session.
- Keep the deployment target at macOS `14.0` and preserve bundle identifier `com.peibin.MacPasteHistory`.
- Use bundle version `1.1.0 (8)`; candidate identity belongs in artifact names and manifests, never in bundle SemVer/build metadata.
- Preserve one `release/v1.1` integration branch and immutable migrations V5 Pinned Slots, V6 Tags/Collections, and V7 FTS5 Search V2.
- Never log clipboard payloads, API keys, credentials, signing secrets, Sparkle private keys, or private History.
- RC appcasts and archives stay isolated from `docs/appcast.xml`, the public feed, GitHub Releases, and existing release directories.
- V1.0.5 ad-hoc waiver PD-011 does not apply to V1.1; ad-hoc RC output remains non-distributable and must fail formal signing/notarization gates.
- Existing RC artifacts are immutable and must never be overwritten; any source change creates a new commit-scoped candidate.
- Do not merge, create or move a tag, push, upload artifacts, publish a GitHub Release, or modify the public appcast without explicit user approval at execution time.
- Historical RED/GREEN chronology gaps remain visible; forward-only waivers may record decisions but must never rewrite Git history.

## File Map

- Create `openspec/changes/prepare-v1-1-release-candidate/` for the release proposal, design, task checklist, and release-candidate capability specification.
- Modify `MacPasteHistory/Resources/Info.plist` as the canonical application version/build source.
- Modify `scripts/verify-release-version-build.sh` and `scripts/verify-sparkle-configuration.sh` for `1.1.0 (8)`.
- Create `scripts/verify-v1-1-release-targets.sh` for scoped stale-current-target detection without rejecting historical fixtures or release notes.
- Modify `scripts/test-release-configuration-verifiers.sh` and create `scripts/test-v1-1-release-target-verifier.sh` for positive and negative version fixtures.
- Create `scripts/package-v1-1-release-candidate.sh` as the explicit-app, explicit-output RC orchestrator.
- Modify `scripts/verify-release-qa-package.sh` and `scripts/verify-release-qa-manifest.sh` only where reusable commit-scoped ZIP/manifest validation needs a stable interface.
- Create `scripts/test-v1-1-release-candidate-packaging.sh` for RC ZIP/manifest isolation.
- Create `scripts/build-release-dmg.sh`, `scripts/verify-release-dmg.sh`, and `scripts/test-release-dmg-tooling.sh` for reproducible DMG creation and verification.
- Create `scripts/verify-v1-1-upgrade-evidence.sh` and `MacPasteHistoryTests/V11UpgradeEvidenceTests.swift` for V1.0.5-to-V1.1.0 preservation and rollback evidence.
- Extend `MacPasteHistoryTests/TestSupport/LegacyMigrationFixtures.swift` only with source-attributed V1.0.5 baseline helpers needed by the upgrade suite.
- Modify `scripts/release-readiness-report.sh` and `scripts/test-release-readiness-openspec-progress.sh` to consume V1.1 artifacts, five OpenSpec changes, upgrade evidence, and PD gates.
- Modify `scripts/start-manual-release-qa-session.sh`, `scripts/verify-manual-release-qa-session.sh`, `scripts/validate-manual-qa-record.sh`, and their tests only for new RC artifact/session fields.
- Modify `docs/release/RELEASE_PREP_GUIDE.md`, `docs/release/manual-qa-record.md`, `docs/release/V1.1-release-notes.md`, `docs/planning/PENDING_DECISIONS.md`, `docs/changelog/CHANGELOG.md`, and `docs/development-log.md` for accurate V1.1 handoff boundaries.
- Do not modify `docs/appcast.xml` during RC implementation.

---

### Task 1: Establish The V1.1 Release Candidate OpenSpec Change

**Files:**
- Create: `openspec/changes/prepare-v1-1-release-candidate/.openspec.yaml`
- Create: `openspec/changes/prepare-v1-1-release-candidate/proposal.md`
- Create: `openspec/changes/prepare-v1-1-release-candidate/design.md`
- Create: `openspec/changes/prepare-v1-1-release-candidate/tasks.md`
- Create: `openspec/changes/prepare-v1-1-release-candidate/specs/v1-1-release-candidate/spec.md`
- Modify: `openspec/changes/change-order.md`

**Interfaces:**
- Consumes: approved design `docs/superpowers/specs/2026-08-13-v1-1-release-candidate-design.md`.
- Produces: change name `prepare-v1-1-release-candidate`; release capability requirements; numbered checklist used by Tasks 2–8.

- [ ] **Step 1: Create the OpenSpec scaffold**

Run:

```bash
openspec new change prepare-v1-1-release-candidate
openspec status --change prepare-v1-1-release-candidate --json
```

Expected: the change directory exists and status reports the artifact dependency order. If the executable is unavailable, stop this step, record the missing local tool as evidence, and do not claim validation.

- [ ] **Step 2: Write proposal and capability scenarios**

Include these exact normative outcomes in the capability spec:

```markdown
### Requirement: Candidate metadata is final-version compatible
The system SHALL identify every V1.1 candidate as bundle version `1.1.0 (8)` and SHALL bind candidate identity to its source commit outside bundle version fields.

#### Scenario: Candidate artifacts are generated
- **WHEN** a clean `release/v1.1` application is packaged as an internal release candidate
- **THEN** every artifact and manifest SHALL identify the same commit and `1.1.0 (8)` application
- **AND** the public appcast SHALL remain unchanged

### Requirement: Final publication remains separately authorized
The system SHALL treat merge, tag, push, artifact upload, GitHub Release publication, and public appcast modification as separate externally authorized actions.

#### Scenario: Release gates are incomplete
- **WHEN** any required automated, manual, product-decision, signing, notarization, upgrade, QA, or review gate is incomplete
- **THEN** the system SHALL NOT mark the candidate release-ready or perform a publication action
```

- [ ] **Step 3: Write design and task traceability**

The OpenSpec design must map version alignment, ZIP/manifest, DMG, upgrade, readiness, manual/product decisions, QA, and reviewer follow-up to separate task sections. Preserve explicit open tasks for PD-014 through PD-018, signing/notarization, manual QA, merge, tag, push, appcast, and GitHub Release.

- [ ] **Step 4: Validate strict OpenSpec structure**

Run:

```bash
openspec validate prepare-v1-1-release-candidate --strict
rg -n 'TBD|TODO|PLACEHOLDER' openspec/changes/prepare-v1-1-release-candidate
```

Expected: strict validation passes and `rg` returns no matches.

- [ ] **Step 5: Commit the planning artifacts**

```bash
git add openspec/changes/prepare-v1-1-release-candidate openspec/changes/change-order.md
git commit -m "docs: propose v1.1 release candidate"
```

### Task 2: Align Version, Build, And Current-Target Verification

**Files:**
- Modify: `MacPasteHistory/Resources/Info.plist`
- Modify: `scripts/verify-release-version-build.sh`
- Modify: `scripts/verify-sparkle-configuration.sh`
- Modify: `scripts/test-release-configuration-verifiers.sh`
- Create: `scripts/verify-v1-1-release-targets.sh`
- Create: `scripts/test-v1-1-release-target-verifier.sh`
- Modify: `docs/release/RELEASE_PREP_GUIDE.md`
- Modify: `docs/release/manual-qa-record.md`
- Modify: `docs/release/V1.1-release-notes.md`

**Interfaces:**
- Consumes: `CFBundleShortVersionString`, `CFBundleVersion`, current release guide and QA template.
- Produces: `EXPECTED_VERSION=1.1.0`, `EXPECTED_BUILD=8`; `verify-v1-1-release-targets.sh` exit `0` only when current release targets are aligned and historical V1.0.x references remain scoped.

- [ ] **Step 1: Add failing version-target fixtures**

In `scripts/test-v1-1-release-target-verifier.sh`, copy the relevant files to a `mktemp -d /private/tmp/macpastehistory-v11-targets.XXXXXX` fixture and require:

```bash
expect_success "current V1.1 target" "$fixture/scripts/verify-v1-1-release-targets.sh"
replace_current_bundle_version "$fixture" 1.0.5 7
expect_failure "stale current bundle target" "$fixture/scripts/verify-v1-1-release-targets.sh"
restore_fixture
append_historical_release_note "$fixture" 'V1.0.5 (7)'
expect_success "historical release note is allowed" "$fixture/scripts/verify-v1-1-release-targets.sh"
```

Also extend `test-release-configuration-verifiers.sh` so stale guide, QA archive name, or Sparkle verifier constants fail independently.

- [ ] **Step 2: Run the tests and verify RED**

Run:

```bash
scripts/test-v1-1-release-target-verifier.sh
scripts/test-release-configuration-verifiers.sh
```

Expected: FAIL because the new verifier is absent and current metadata is still `1.0.5 (7)`.

- [ ] **Step 3: Implement the scoped current-target verifier**

The verifier must inspect only authoritative current-target fields:

```bash
EXPECTED_VERSION="1.1.0"
EXPECTED_BUILD="8"
EXPECTED_VERSION_BUILD="$EXPECTED_VERSION ($EXPECTED_BUILD)"
EXPECTED_ARCHIVE="MacPasteHistory-$EXPECTED_VERSION-$EXPECTED_BUILD.zip"
EXPECTED_UPGRADE_HEADING="## V1.0.5 → V1.1.0 Upgrade Evidence"
```

It must reject old constants in the current guide commands, current QA Build Under Test, current archive/appcast examples, and current verifier output labels. It must explicitly exclude `docs/release/V1.0.*-release-notes.md`, legacy fixtures, old appcast items, and historical changelog entries from stale-target rejection.

- [ ] **Step 4: Update metadata and current release documentation**

Set:

```xml
<key>CFBundleShortVersionString</key>
<string>1.1.0</string>
<key>CFBundleVersion</key>
<string>8</string>
```

Update current guide/QA commands to `MacPasteHistory-1.1.0-8.zip` and V1.0.5-to-V1.1.0 headings. Preserve old releases as history, and state that RC artifacts append `-rc.<short-sha>` while final artifacts do not.

- [ ] **Step 5: Run positive and negative verification**

Run:

```bash
scripts/test-v1-1-release-target-verifier.sh
scripts/test-release-configuration-verifiers.sh
scripts/verify-v1-1-release-targets.sh
scripts/verify-release-version-build.sh
scripts/verify-sparkle-configuration.sh
```

Expected: all pass; negative fixtures prove old current targets fail.

- [ ] **Step 6: Commit version alignment**

```bash
git add MacPasteHistory/Resources/Info.plist scripts/verify-release-version-build.sh scripts/verify-sparkle-configuration.sh scripts/test-release-configuration-verifiers.sh scripts/verify-v1-1-release-targets.sh scripts/test-v1-1-release-target-verifier.sh docs/release/RELEASE_PREP_GUIDE.md docs/release/manual-qa-record.md docs/release/V1.1-release-notes.md
git commit -m "chore: set v1.1 release metadata"
```

### Task 3: Package An Immutable RC ZIP And Manifest

**Files:**
- Create: `scripts/package-v1-1-release-candidate.sh`
- Create: `scripts/test-v1-1-release-candidate-packaging.sh`
- Modify: `scripts/verify-release-qa-package.sh`
- Modify: `scripts/verify-release-qa-manifest.sh`
- Modify: `scripts/test-sparkle-release-artifact-tooling.sh`

**Interfaces:**
- Consumes: explicit physical `粘易.app`, explicit empty output directory, non-empty release notes, clean `release/v1.1` commit.
- Produces: `MacPasteHistory-1.1.0-8-rc.<short-sha>.zip`, checksum, notes, `release-candidate-manifest.md`; no public appcast write.

- [ ] **Step 1: Add failing RC packaging contract tests**

Create a fixture app reporting bundle ID `com.peibin.MacPasteHistory`, version `1.1.0`, build `8`, and a universal fixture executable. Assert the tool:

```bash
expect_success "clean explicit candidate"
expect_failure "missing --app"
expect_failure "symlink app"
expect_failure "output nested inside app"
expect_failure "pre-existing candidate zip"
expect_failure "dirty source commit"
expect_failure "bundle version mismatch"
expect_failure "manifest commit mismatch"
expect_failure "archive contains more than one app"
```

The success fixture must assert exact names, adjacent SHA-256, one archived app, exact version/build/bundle ID, and manifest rows for Git commit, app checksum, archive checksum, architectures, signature, Team ID, notarization, and `Distribution status = Internal RC only`.

- [ ] **Step 2: Run the contract and verify RED**

Run: `scripts/test-v1-1-release-candidate-packaging.sh`

Expected: FAIL because `package-v1-1-release-candidate.sh` does not exist.

- [ ] **Step 3: Implement the explicit packaging boundary**

Support only:

```text
scripts/package-v1-1-release-candidate.sh \
  --app /absolute/path/to/粘易.app \
  --output-dir /absolute/path/to/empty-rc-directory \
  --release-notes /absolute/path/to/V1.1-release-notes.md
```

Canonicalize all paths, reject symlinks and unsafe nesting, require a clean worktree, derive `short_sha` from `git rev-parse --short=12 HEAD`, verify version/build/bundle ID, and refuse every existing output. Stage in a uniquely named directory under the explicit output, package with `ditto -c -k --sequesterRsrc --keepParent`, compute checksums, write the manifest, validate everything, then atomically rename staged files into place.

- [ ] **Step 4: Extend reusable archive and manifest verification**

Add an explicit `--candidate-name rc.<short-sha>` or equivalent parameterized mode without weakening `--formal-update`. Formal mode must still require Developer ID and notarization; candidate mode must report ad-hoc as non-distributable, not PASS for formal signing.

- [ ] **Step 5: Run packaging and Sparkle artifact regression**

Run:

```bash
scripts/test-v1-1-release-candidate-packaging.sh
scripts/test-sparkle-release-artifact-tooling.sh
```

Expected: all cases pass and `git status --short docs/appcast.xml` is empty.

- [ ] **Step 6: Commit RC ZIP/manifest tooling**

```bash
git add scripts/package-v1-1-release-candidate.sh scripts/test-v1-1-release-candidate-packaging.sh scripts/verify-release-qa-package.sh scripts/verify-release-qa-manifest.sh scripts/test-sparkle-release-artifact-tooling.sh
git commit -m "feat: package immutable v1.1 candidates"
```

### Task 4: Build And Verify The Release DMG

**Files:**
- Create: `scripts/build-release-dmg.sh`
- Create: `scripts/verify-release-dmg.sh`
- Create: `scripts/test-release-dmg-tooling.sh`
- Modify: `scripts/package-v1-1-release-candidate.sh`

**Interfaces:**
- Consumes: the same explicit verified app, version/build, commit-scoped candidate name, and output directory as Task 3.
- Produces: `.dmg`, `.dmg.sha256`, and verifier summary; mounted DMG contains exactly `粘易.app` plus optional `/Applications` symlink.

- [ ] **Step 1: Write failing DMG safety tests**

Use temporary read-write disk images and assert:

```bash
expect_success "one universal app and Applications link"
expect_failure "multiple apps"
expect_failure "unexpected regular file"
expect_failure "symlink app"
expect_failure "bundle ID mismatch"
expect_failure "version or build mismatch"
expect_failure "non-universal executable"
expect_failure "checksum mismatch"
expect_failure "existing output"
```

Always attach with a unique mountpoint under the test directory, capture the device returned by `hdiutil attach -plist`, and detach that exact device in a trap.

- [ ] **Step 2: Run tests and verify RED**

Run: `scripts/test-release-dmg-tooling.sh`

Expected: FAIL because the builder/verifier scripts do not exist.

- [ ] **Step 3: Implement the DMG builder**

Implement:

```text
scripts/build-release-dmg.sh \
  --app /absolute/path/to/粘易.app \
  --output /absolute/path/to/MacPasteHistory-1.1.0-8-rc.<sha>.dmg
```

Require physical explicit paths and absent output; create a private staging directory; copy the app with `ditto`; create only an `/Applications` symlink; run `hdiutil create -fs HFS+ -format UDZO`; write adjacent SHA-256; remove staging through a path-validated trap.

- [ ] **Step 4: Implement read-only DMG verification**

Mount read-only/nobrowse and require exactly:

```text
粘易.app
Applications -> /Applications
```

Reject any other directory entry. Verify bundle ID, `1.1.0 (8)`, physical app, universal `arm64 x86_64` executable, strict codesign integrity, checksum, and signature/Team/notarization status. Ad-hoc may be reported only as `Internal RC`; formal verification requires Developer ID and notarized `spctl` acceptance.

- [ ] **Step 5: Integrate and regress artifact creation**

Run:

```bash
scripts/test-release-dmg-tooling.sh
scripts/test-v1-1-release-candidate-packaging.sh
scripts/test-sparkle-release-artifact-tooling.sh
```

Expected: all pass; package orchestration produces DMG and ZIP from the same app checksum and commit.

- [ ] **Step 6: Commit DMG tooling**

```bash
git add scripts/build-release-dmg.sh scripts/verify-release-dmg.sh scripts/test-release-dmg-tooling.sh scripts/package-v1-1-release-candidate.sh
git commit -m "feat: add verified release dmg tooling"
```

### Task 5: Prove V1.0.5 To V1.1.0 Upgrade Preservation

**Files:**
- Create: `MacPasteHistoryTests/V11UpgradeEvidenceTests.swift`
- Modify: `MacPasteHistoryTests/TestSupport/LegacyMigrationFixtures.swift`
- Modify: `MacPasteHistory.xcodeproj/project.pbxproj` via `xcodegen generate`
- Create: `scripts/verify-v1-1-upgrade-evidence.sh`
- Create: `scripts/test-v1-1-upgrade-evidence-verifier.sh`
- Modify: `docs/release/manual-qa-record.md`

**Interfaces:**
- Consumes: source-attributed V1.0.5 V4 database fixture, V1.0.5 settings fixture, exact `1.1.0 (8)` RC identity, MigrationManager capability injection.
- Produces: deterministic upgrade result covering V5/V6/V7 convergence, preservation, fallback/retry, rollback, and an immutable-baseline evidence report.

- [ ] **Step 1: Add failing upgrade preservation tests**

Seed a V1.0.5 baseline with synthetic text/image History, favorite, usage counts, settings, shortcuts, AI preferences, local credential fixture, and legacy enabled/disabled blocked apps. Copy it before every migration. Assert:

```swift
func testV105Baseline_whenUpgradedToV110_shouldPreserveDataAndConvergeV5V6V7()
func testV105Baseline_whenSearchV2Unavailable_shouldRemainUsableAtV6AndRetryV7()
func testV105Baseline_whenV5V6OrV7StageFails_shouldRollbackThatStageAndPreserveBaseline()
func testUpgradeEvidence_whenReopened_shouldPreserveSlotsTagsCollectionsRulesAndSearch()
```

Use synthetic payloads only. Compare baseline checksum before and after every run and verify retries operate on new copies.

- [ ] **Step 2: Run focused tests and verify RED**

Run:

```bash
xcodegen generate
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild \
  -project MacPasteHistory.xcodeproj \
  -scheme MacPasteHistory \
  -destination 'platform=macOS,arch=arm64' \
  -only-testing:MacPasteHistoryTests/V11UpgradeEvidenceTests test
```

Expected: FAIL on the missing V1.0.5 settings/credential/combined-upgrade fixture boundary, not on unrelated infrastructure.

- [ ] **Step 3: Implement source-attributed fixture helpers**

Add immutable helpers that return fixture URLs and recorded checksums rather than mutating shared fixtures. Build candidate databases in temporary directories, migrate through production `MigrationManager`, and use existing repositories to assert observable state.

- [ ] **Step 4: Add the evidence verifier**

Require a report directory containing baseline checksum, candidate version/build/commit, focused `xcresult`, supported/unavailable capability summaries, final schema versions, `integrity_check`, `foreign_key_check`, and rollback/retry outcomes. Reject `TBD`, missing files, changed baseline checksum, payload-containing log fields, and a report that claims GUI/Sparkle behavior from database tests.

- [ ] **Step 5: Run upgrade and adjacent regressions**

Run:

```bash
scripts/test-v1-1-upgrade-evidence-verifier.sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild \
  -project MacPasteHistory.xcodeproj \
  -scheme MacPasteHistory \
  -destination 'platform=macOS,arch=arm64' \
  -only-testing:MacPasteHistoryTests/V11UpgradeEvidenceTests \
  -only-testing:MacPasteHistoryTests/MigrationManagerV5Tests \
  -only-testing:MacPasteHistoryTests/MigrationManagerV6Tests \
  -only-testing:MacPasteHistoryTests/MigrationManagerV7Tests \
  -only-testing:MacPasteHistoryTests/V11CrossChangeIntegrationTests test
```

Expected: all pass.

- [ ] **Step 6: Commit upgrade evidence**

```bash
git add MacPasteHistoryTests/V11UpgradeEvidenceTests.swift MacPasteHistoryTests/TestSupport/LegacyMigrationFixtures.swift MacPasteHistory.xcodeproj/project.pbxproj scripts/verify-v1-1-upgrade-evidence.sh scripts/test-v1-1-upgrade-evidence-verifier.sh docs/release/manual-qa-record.md
git commit -m "test: prove v1.1 upgrade preservation"
```

### Task 6: Make Readiness Consume V1.1 Gates Without Weakening Them

**Files:**
- Modify: `scripts/release-readiness-report.sh`
- Modify: `scripts/test-release-readiness-openspec-progress.sh`
- Modify: `scripts/start-manual-release-qa-session.sh`
- Modify: `scripts/verify-manual-release-qa-session.sh`
- Modify: `scripts/validate-manual-qa-record.sh`
- Modify: `scripts/test-manual-qa-record-validator.sh`
- Modify: `docs/planning/PENDING_DECISIONS.md`
- Modify: `docs/release/manual-qa-record.md`

**Interfaces:**
- Consumes: verified RC manifest, DMG, ZIP, local appcast, upgrade report, five OpenSpec task files, macOS 14/15 evidence, scale/coverage/build/manual evidence.
- Produces: Markdown and JSON readiness reports whose status remains blocked until every required input or explicit decision exists.

- [ ] **Step 1: Add failing readiness fixtures**

Extend the readiness self-test with independent cases for:

```text
missing DMG
invalid DMG checksum
ZIP/DMG app checksum mismatch
manifest commit mismatch
public appcast modified during RC
missing V1.0.5 -> V1.1.0 upgrade matrix
one incomplete V1.1 feature OpenSpec change
missing macOS 14 or macOS 15 evidence
PD-014, PD-015, PD-016, PD-017, or PD-018 unresolved
ad-hoc candidate passed to strict-final
all automated artifacts valid but manual rows Not run
```

Assert each case produces its own named JSON check and blocker; one failure must not suppress later checks.

- [ ] **Step 2: Run readiness tests and verify RED**

Run:

```bash
scripts/test-release-readiness-openspec-progress.sh
scripts/test-manual-qa-record-validator.sh
```

Expected: FAIL because readiness still defaults to the V1.0.5 feature change and parses V1.0.4-to-V1.0.5 evidence.

- [ ] **Step 3: Implement explicit V1.1 inputs**

Add safe arguments:

```text
--candidate-manifest PATH
--candidate-dmg PATH
--candidate-zip PATH
--candidate-appcast PATH
--upgrade-evidence PATH
--supported-macos-evidence PATH
--coverage-evidence PATH
--scale-evidence PATH
```

Set the release change to `prepare-v1-1-release-candidate`, and also parse all four V1.1 feature changes. Replace upgrade labels with `V1.0.5 → V1.1.0`. RC appcast verification must take an explicit path and must never copy it to `docs/appcast.xml`.

- [ ] **Step 4: Implement decision and signing gates**

Read PD rows structurally by ID and status. `--strict-final` must block unresolved PD-014 through PD-018, missing Developer ID/notarization, ad-hoc output, manual `Not run`, any unchecked non-waived Definition of Done, dirty worktree, or public appcast drift. A documented waiver passes only the exact named gate and must not imply other gates passed.

- [ ] **Step 5: Run complete readiness self-tests**

Run:

```bash
scripts/test-release-readiness-openspec-progress.sh
scripts/test-manual-qa-record-validator.sh
scripts/test-v1-1-release-candidate-packaging.sh
scripts/test-release-dmg-tooling.sh
scripts/test-v1-1-upgrade-evidence-verifier.sh
```

Expected: fixture matrix passes; the real current record remains blocked while manual and product gates are open.

- [ ] **Step 6: Commit readiness gating**

```bash
git add scripts/release-readiness-report.sh scripts/test-release-readiness-openspec-progress.sh scripts/start-manual-release-qa-session.sh scripts/verify-manual-release-qa-session.sh scripts/validate-manual-qa-record.sh scripts/test-manual-qa-record-validator.sh docs/planning/PENDING_DECISIONS.md docs/release/manual-qa-record.md
git commit -m "feat: gate v1.1 release readiness"
```

### Task 7: Update Release Documentation And Final Boundaries

**Files:**
- Modify: `docs/release/RELEASE_PREP_GUIDE.md`
- Modify: `docs/release/V1.1-release-notes.md`
- Modify: `docs/release/manual-qa-record.md`
- Modify: `docs/planning/PENDING_DECISIONS.md`
- Modify: `docs/changelog/CHANGELOG.md`
- Modify: `docs/development-log.md`
- Modify: `openspec/changes/prepare-v1-1-release-candidate/tasks.md`

**Interfaces:**
- Consumes: exact commands and evidence formats implemented in Tasks 2–6.
- Produces: executable operator guide and truthful task state; no publication action.

- [ ] **Step 1: Add documentation consistency assertions**

Extend `scripts/verify-v1-1-release-targets.sh` to require exact examples for commit-scoped RC DMG/ZIP, final DMG/ZIP, V1.0.5-to-V1.1.0 upgrade, local appcast isolation, final-main rebuild, and six separately authorized external actions. Require the manual QA record to keep incomplete rows as `⬜ Not run` and final Decision as `⬜ No` until direct evidence exists.

- [ ] **Step 2: Run the verifier and verify RED**

Run: `scripts/verify-v1-1-release-targets.sh`

Expected: FAIL until the guide contains the implemented command surface and exact boundaries.

- [ ] **Step 3: Write the operator workflow**

Document, in executable order:

```text
clean release/v1.1 -> build Universal Release -> verify app -> package commit-scoped RC
-> verify DMG/ZIP/manifest -> local HTTPS update -> manual QA -> readiness report
-> independent QA -> independent review -> resolve/waive decisions
-> explicit merge approval -> clean main rebuild -> final verification
-> explicit tag approval -> explicit push approval -> explicit Release/upload approval
-> explicit public appcast approval -> post-publication update verification
```

Keep the current real evidence and remaining blockers exact. Do not mark tasks complete from plan text or scoped evidence.

- [ ] **Step 4: Validate documentation and OpenSpec**

Run:

```bash
scripts/verify-v1-1-release-targets.sh
scripts/validate-manual-qa-record.sh --allow-adhoc docs/release/manual-qa-record.md
openspec validate prepare-v1-1-release-candidate --strict
git diff --check
```

Expected: target and strict validation pass; the real manual record may still exit nonzero only for explicitly open direct evidence and final Decision.

- [ ] **Step 5: Commit release documentation**

```bash
git add docs/release/RELEASE_PREP_GUIDE.md docs/release/V1.1-release-notes.md docs/release/manual-qa-record.md docs/planning/PENDING_DECISIONS.md docs/changelog/CHANGELOG.md docs/development-log.md openspec/changes/prepare-v1-1-release-candidate/tasks.md
git commit -m "docs: document v1.1 release workflow"
```

### Task 8: Run RC Verification, Independent QA, And Reviewer Follow-Up

**Files:**
- Update evidence only: `openspec/changes/prepare-v1-1-release-candidate/tasks.md`
- Update evidence only: `docs/development-log.md`
- Generate outside Git: `build/v1.1-rc/<short-sha>/`

**Interfaces:**
- Consumes: completed Tasks 1–7, clean `release/v1.1`, explicit release app, all verifier commands.
- Produces: immutable local RC directory, retained automated evidence, independent QA report, independent reviewer report, and unresolved decision list; does not merge, tag, push, upload, release, or modify public appcast.

- [ ] **Step 1: Run the complete automated matrix**

Run:

```bash
xcodegen generate
scripts/validate-xcode-file-references.sh --skip-generate
scripts/scan-privacy-log-safety.sh
scripts/verify-privacy-usage-descriptions.sh
scripts/test-release-configuration-verifiers.sh
scripts/test-v1-1-release-target-verifier.sh
scripts/test-v1-1-release-candidate-packaging.sh
scripts/test-release-dmg-tooling.sh
scripts/test-v1-1-upgrade-evidence-verifier.sh
scripts/test-release-readiness-openspec-progress.sh
scripts/test-manual-qa-record-validator.sh
scripts/test-v1-1-supported-macos-workflow.sh
```

Then run the complete XCTest suite with coverage, Debug arm64 build, Universal Release build, macOS 14/15 workflow or physical-host matrix, and `MACPASTE_FTS_TIERS=10k,50k,100k scripts/run-fts-scale-matrix.sh`. Retain exact commands, environment, result bundles, coverage numerator/denominator, architectures, latency, and peak RSS.

- [ ] **Step 2: Build the commit-scoped internal RC**

From a clean worktree, invoke `package-v1-1-release-candidate.sh` with the explicit Universal Release app, a new absent `build/v1.1-rc/<short-sha>` directory, and V1.1 notes. Verify DMG, ZIP, checksums, manifest, installation, launch, smoke, and isolated local appcast/update without modifying `docs/appcast.xml`.

- [ ] **Step 3: Execute direct manual QA or retain blockers**

Run every V1.1 row in `docs/release/manual-qa-record.md` against the exact RC on the required destinations. If a row or product decision is unavailable, keep it `Not run`/open and keep readiness blocked; do not convert automation, static inspection, or a modified harness into direct evidence.

- [ ] **Step 4: Dispatch independent QA**

Give a fresh QA subagent read-only ownership of artifacts, manifests, checksums, XCTest/coverage/build/scale outputs, upgrade evidence, manual QA provenance, OpenSpec state, and privacy scans. Require findings by P0/P1/P2 and forbid edits or self-certification.

- [ ] **Step 5: Dispatch independent review**

Give a fresh reviewer subagent the complete diff from the release branch base, QA findings, artifacts, and release design. Require correctness, privacy, migration, rollback, identity, signing/notarization, appcast isolation, external-action boundaries, missing tests, and unrelated-change review.

- [ ] **Step 6: Fix findings through new RED/GREEN loops**

For each P0/P1, add a failing regression or verifier fixture, commit the RED checkpoint, implement the minimal correct fix, rerun focused and adjacent suites, commit GREEN, and repeat QA/review. Never amend historical checkpoints to create evidence.

- [ ] **Step 7: Record truthful final local readiness**

Run the real readiness report in candidate mode and strict-final mode. Candidate mode may pass automated internal-RC checks; strict-final must remain blocked until direct manual, decisions, Developer ID/notarization, and every Definition of Done gate are actually resolved. Update only evidence-backed task boxes and commit:

```bash
git add openspec/changes/prepare-v1-1-release-candidate/tasks.md docs/development-log.md
git commit -m "docs: record v1.1 candidate verification"
```

- [ ] **Step 8: Stop before external actions**

Present the readiness report and pending-decision list to the user. Do not merge, tag, push, upload, create a GitHub Release, or modify the public appcast until each corresponding explicit authorization is received in a later step.

## Plan Self-Review

- Spec coverage: Tasks 1–8 cover the approved lifecycle, version metadata, commit-scoped artifacts, reproducible DMG/ZIP, isolated update path, preservation/rollback, automated gates, pending decisions, independent QA/review, and separate external authorizations.
- Scope: one release-candidate change; no V1.1 feature expansion or unrelated refactor.
- Type/interface consistency: all artifact tasks consume one explicit `粘易.app`; version/build remain `1.1.0 (8)`; all RC names use `rc.<short-sha>`; final artifacts omit the candidate suffix.
- Placeholder scan: the plan contains no unresolved implementation placeholder; `TBD`, `TODO`, and `PLACEHOLDER` appear only as literal strings that verifiers must reject.
