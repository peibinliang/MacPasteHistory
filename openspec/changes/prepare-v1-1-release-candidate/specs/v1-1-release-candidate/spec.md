## Purpose

Define the immutable, locally verifiable V1.1 release-candidate contract and
the gates that keep an internal candidate distinct from a published release.

## ADDED Requirements

### Requirement: Candidate metadata is final-version compatible
The system SHALL identify every V1.1 candidate as bundle version `1.1.0 (8)` and SHALL bind candidate identity to its source commit outside bundle version fields.

#### Scenario: Candidate artifacts are generated
- **WHEN** a clean `release/v1.1` application is packaged as an internal release candidate
- **THEN** every artifact and manifest SHALL identify the same commit and `1.1.0 (8)` application
- **AND** the public appcast SHALL remain unchanged

#### Scenario: Source changes after packaging
- **WHEN** the release branch receives a source change after an internal candidate is packaged
- **THEN** the existing candidate SHALL remain immutable evidence and a new candidate SHALL use the new source commit identity

### Requirement: Candidate artifacts form one verified set
The system SHALL produce commit-scoped DMG and ZIP artifacts, adjacent checksums, release notes, a package manifest, and an isolated QA session from one verified Universal Release application.

#### Scenario: Candidate package is assembled
- **WHEN** a clean source commit and one explicit verified application are selected for candidate packaging
- **THEN** the DMG and ZIP SHALL have names containing `MacPasteHistory-1.1.0-8-rc.<short-sha>` and SHALL identify the same application checksum, bundle identity, version/build, and source commit

#### Scenario: Candidate package is unsafe or ambiguous
- **WHEN** an artifact output already exists, application identity mismatches, application discovery is ambiguous, a symlink or unexpected payload is present, or an artifact checksum drifts
- **THEN** candidate packaging or verification SHALL fail without overwriting an existing candidate or selecting it for publication

### Requirement: Candidate update verification is isolated and preserves data
The system SHALL verify the `1.0.5 (7)` to `1.1.0 (8)` update path with an isolated local feed and source-attributed baseline copies, without writing to or fetching from the public feed.

#### Scenario: Upgrade succeeds on a supported runtime
- **WHEN** the exact candidate application upgrades an isolated V1.0.5 baseline on a runtime that supports the required Search V2 capability
- **THEN** text and image History, favorites, usage counters, settings, shortcuts, AI preferences, local credential behavior, V5 slots, V6 tags and collections, Application Rules, and V7 Search V2 state SHALL be preserved or converge to the fresh `1.1.0 (8)` state

#### Scenario: Upgrade capability or stage fails
- **WHEN** the Search V2 runtime capability is unavailable or a migration, download, signature, restart, or verification stage fails
- **THEN** the baseline SHALL remain immutable, the failed isolated copy and payload-free diagnostics SHALL be retained, and a supported fallback or later retry SHALL not corrupt baseline data

### Requirement: Release readiness is gate-complete and evidence-backed
The system SHALL mark a V1.1 candidate ready for human release consideration only when every required automated, manual, product-decision, signing, notarization, upgrade, QA, review, and clean-worktree gate has direct evidence or an explicit applicable waiver.

#### Scenario: Automated and independent checks pass
- **WHEN** strict OpenSpec validation, focused and complete tests, coverage, builds, supported-macOS evidence, Search V2 scale evidence, artifact verification, isolated update verification, manual evidence, decisions, signing/notarization, independent QA, and independent review are complete
- **THEN** the readiness report SHALL list the evidence and may identify the candidate as ready for human release consideration

#### Scenario: A gate fails or remains unavailable
- **WHEN** a required gate fails, is unavailable, or has only indirect evidence
- **THEN** the readiness report SHALL list the named blocker or warning and SHALL NOT upgrade that evidence into a passing gate

### Requirement: Final publication remains separately authorized
The system SHALL treat merge, tag, push, artifact upload, GitHub Release publication, and public appcast modification as separate externally authorized actions.

#### Scenario: Release gates are incomplete
- **WHEN** any required automated, manual, product-decision, signing, notarization, upgrade, QA, or review gate is incomplete
- **THEN** the system SHALL NOT mark the candidate release-ready or perform a publication action

#### Scenario: Final release is authorized after candidate completion
- **WHEN** every release gate is complete and the user separately authorizes merging `release/v1.1` into `main`
- **THEN** the system SHALL merge `release/v1.1` into `main`
- **AND** after the merge succeeds, the system SHALL rebuild and reverify final artifacts from the resulting clean `main` commit
- **AND** the system SHALL require separate user authorization before each tag, push, artifact-upload, GitHub Release, and public-appcast action
