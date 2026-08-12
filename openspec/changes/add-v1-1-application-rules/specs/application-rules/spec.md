## Purpose

Provide a deterministic, local per-application capture policy that preserves existing privacy choices and explains the limits of foreground-application attribution.

## ADDED Requirements

### Requirement: Per-Application Recording Rules
The system SHALL let users create, edit, disable, re-enable, and remove rules identified by normalized application bundle identifier, with exactly two actions: **Record** and **Don't Record**. Applications without an enabled matching rule SHALL use **Record** as the default action.

#### Scenario: Don't Record rule matches
- **WHEN** an enabled **Don't Record** rule matches the observed source application's normalized bundle identifier
- **THEN** the clipboard change is not saved.

#### Scenario: Record rule matches
- **WHEN** an enabled **Record** rule matches the observed source application's normalized bundle identifier
- **THEN** the clipboard change remains eligible for the sensitive-content and normal capture gates.

#### Scenario: Rule is missing or disabled
- **WHEN** no enabled rule matches the observed source application
- **THEN** the system applies the default **Record** action without deleting any disabled rule.

#### Scenario: Equivalent bundle identifiers
- **WHEN** bundle identifiers differ only by surrounding whitespace or letter case
- **THEN** the system treats them as the same application for validation, lookup, and duplicate prevention.

### Requirement: Deterministic Privacy Precedence
The system SHALL evaluate capture eligibility in the order **Global Pause > Application Rule > Sensitive Filter > Normal Capture**, and a **Record** rule MUST NOT bypass sensitive-content filtering or content-type recording settings.

#### Scenario: Pause overrides a Record rule
- **WHEN** global recording is paused and the source application has an enabled **Record** rule
- **THEN** the clipboard change is not saved.

#### Scenario: Don't Record precedes content inspection
- **WHEN** the source application has an enabled **Don't Record** rule
- **THEN** the clipboard change is rejected before sensitive-content inspection and normal persistence.

#### Scenario: Sensitive filter overrides a Record rule
- **WHEN** an enabled **Record** rule matches and copied text matches an enabled sensitive-content rule
- **THEN** the text is not saved.

#### Scenario: All gates allow capture
- **WHEN** recording is active, the effective application action is **Record**, sensitive filtering allows the content, and its content type is enabled
- **THEN** the system processes the clipboard change through the existing normal capture path.

### Requirement: Backward-Compatible Blocked-App Migration
The system SHALL migrate every valid legacy blocked-app entry to a corresponding **Don't Record** rule in local settings, preserve its display name and enabled or disabled state, and perform the migration idempotently without requiring a SQLite schema migration.

#### Scenario: Enabled legacy entry is migrated
- **WHEN** an upgrade reads a valid enabled blocked-app entry with no corresponding application rule
- **THEN** it creates an enabled **Don't Record** rule and the application remains excluded from capture.

#### Scenario: Disabled legacy entry is migrated
- **WHEN** an upgrade reads a valid disabled blocked-app entry with no corresponding application rule
- **THEN** it creates a disabled **Don't Record** rule so the user's stored state is retained without applying the rule.

#### Scenario: Migration repeats
- **WHEN** migration runs again after rules were already created
- **THEN** it creates no duplicate rules and does not overwrite a user's later rule action, name, or enabled state.

#### Scenario: Persisted rule data is malformed
- **WHEN** application-rule data cannot be decoded but valid legacy blocked-app data remains available
- **THEN** enabled legacy entries continue to block capture and the system does not silently broaden capture from those applications.

### Requirement: Application Rule Management And Disclosure
The system SHALL present Application Rules under Privacy with application identity, action, enabled state, and add, edit, and remove controls, and SHALL disclose that source attribution is best-effort because the pasteboard does not identify its originating application.

#### Scenario: Add the previously active external application
- **WHEN** the user asks Settings to add the current application while Settings is frontmost and a previously observed external application is available
- **THEN** the system proposes that external application's identity rather than its own application identity.

#### Scenario: No external application can be identified
- **WHEN** the user asks to add the current application but no valid external application identity is available
- **THEN** no rule is created and the system provides an actionable explanation or manual-entry path.

#### Scenario: Focus changes around a copy
- **WHEN** the foreground application observed for a clipboard change differs from the application that actually produced the pasteboard data
- **THEN** the rule is evaluated against the observed foreground application and the UI explains that attribution cannot be guaranteed.

### Requirement: Local And Payload-Free Policy Handling
The system SHALL store application rules locally and MUST NOT include clipboard payloads in rule decisions, migration diagnostics, or logs.

#### Scenario: Diagnose a rejected capture
- **WHEN** a clipboard change is rejected by an application rule
- **THEN** diagnostics may identify the normalized application bundle identifier and decision category but do not contain copied text, image data, or file contents.

