## 1. Baseline And TDD RED Checkpoint

- [x] 1.1 Strictly validate the proposal, design, delta specs, and dependency assumptions before implementation; confirm there are no unresolved product questions and that this change adds no SQLite migration.
- [x] 1.2 Add failing model and configuration tests for normalized bundle identifiers, exactly `record` / `dontRecord` actions, enabled state, timestamps, duplicate prevention, default-Record behavior, and round-trip persistence of a versioned Codable application-rules envelope.
- [x] 1.3 Add failing migration tests covering enabled and disabled legacy `BlockedAppEntry` values, display-name and timestamp preservation, case/whitespace duplicates, repeated migration, user-edited new rules winning, restart persistence, malformed new envelopes, malformed individual identities, and retention of the legacy key.
- [x] 1.4 Add failing capture-policy tests for the complete `Global Pause > Application Rule > Sensitive Filter > Normal Capture` precedence matrix, including text and image rejection, disabled/missing rules, content-type settings, and proof that Record never bypasses sensitive filtering.
- [x] 1.5 Add failing source-attribution tests proving one foreground snapshot is reused for policy and persisted metadata, this app is excluded from `lastExternalApplication`, a previously observed external app is offered while Settings is frontmost, and unavailable/invalid sources fail with an actionable manual-entry path.
- [x] 1.6 Add failing settings/view-model tests for list, add, edit, enable/disable, remove, normalized duplicate handling, Record/Don't Record selection, and best-effort attribution disclosure.
- [x] 1.7 Run the focused tests and confirm they fail for the intended missing Application Rules behavior rather than fixture, compile, or environment errors; commit this tests-only RED checkpoint before adding production implementation.

## 2. Versioned Rules And Fail-Safe Migration

- [x] 2.1 Add the application-rule action, rule, normalized application identity, and versioned envelope models with deterministic validation and Codable compatibility.
- [x] 2.2 Add a dedicated Application Rules `UserDefaults` key and persistence boundary that writes only valid versioned envelopes atomically while leaving `config.blockedApps` unchanged through v1.1.
- [x] 2.3 Implement additive, idempotent legacy migration that converts each valid `BlockedAppEntry` into a matching Don't Record rule, preserves display name, enabled state, and representable timestamps, and never overwrites an existing normalized new rule.
- [x] 2.4 Implement malformed-envelope and malformed-entry handling that retains valid new rules where possible, falls back to enabled valid legacy entries as Don't Record decisions, never replaces corrupted data with an empty encoded list, and emits only payload-free diagnostics.
- [x] 2.5 Run the focused model/configuration/migration tests against fresh, upgraded, restarted, repeated-migration, malformed-data, and downgrade-compatible fixtures; verify no SQLite schema or migration-version change appears in the diff.

## 3. Central Capture Policy And Source Attribution

- [ ] 3.1 Introduce one testable capture-policy decision boundary with explicit allow/reject reasons and enforce the order Global Pause, normalized Application Rule, sensitive-content filter, then existing normal capture gates.
- [x] 3.2 Integrate the policy boundary into `ClipboardMonitor` so Don't Record rejects before payload inspection where possible, Record only continues evaluation, and text/image handling, validation, deduplication, and content-type preferences remain unchanged.
- [x] 3.3 Refactor the source application provider to maintain a best-effort `lastExternalApplication`, excluding this app by normalized bundle identifier and rejecting missing or invalid application identities.
- [x] 3.4 Snapshot the observed foreground application exactly once per pasteboard change and reuse that same snapshot for rule lookup and persisted source metadata, including focus-race coverage.
- [x] 3.5 Replace legacy blocked-app checks in active capture composition with the central Application Rules policy while retaining legacy dual-read behavior solely for migration and malformed-new-data fail-safe decisions.
- [x] 3.6 Run focused capture, privacy, sensitive-filter, source-provider, text, and image regression tests and confirm diagnostics contain decision categories/normalized bundle IDs only, never copied text, image bytes, file contents, or other clipboard payloads.

## 4. Privacy Settings And Rule Management

- [x] 4.1 Replace Blocked Apps state and commands in `SettingsViewModel` with Application Rules list/add/edit/enable/disable/remove operations that normalize identities, prevent duplicates, persist changes, and preserve the last valid rule set after validation or write failures.
- [x] 4.2 Make “add current application” consume `lastExternalApplication`; when unavailable, do not create a rule and present an actionable explanation plus manual bundle-ID entry instead of selecting MacPasteHistory itself.
- [x] 4.3 Replace the Blocked Apps section in Privacy settings with Application Rules rows showing application identity, Record/Don't Record action, enabled state, and accessible add, edit, remove, and confirmation/error interactions.
- [x] 4.4 Add clear Privacy copy explaining that pasteboard origin is unavailable, foreground attribution is best-effort and can race with focus changes, Record remains subject to sensitive/content gates, and all rule data remains local.
- [ ] 4.5 Add or update UI-state and accessibility tests for rule controls, destructive removal confirmation where used, validation errors, duplicate identities, unavailable external applications, and disclosure presentation.

## 5. Localization And Documentation

- [x] 5.1 Add matching English, Simplified Chinese, and Traditional Chinese localization keys for Application Rules titles, actions, enabled state, add/edit/remove flows, validation/errors, manual entry, and source-attribution/privacy explanations; verify all three catalogs have identical key sets.
- [ ] 5.2 Update README/README_EN and the user guide with rule setup, action semantics, default Record behavior, precedence, migration behavior, and the best-effort attribution limitation.
- [ ] 5.3 Update the privacy policy to document local UserDefaults storage, foreground-source inference, payload-free policy diagnostics, legacy fail-safe retention through v1.1, and the absence of network transmission.
- [ ] 5.4 Update architecture/configuration/development documentation and changelog with the central policy boundary, versioned UserDefaults envelope, legacy migration/rollback behavior, `lastExternalApplication`, and explicitly deferred future rule actions.

## 6. GREEN Checkpoint And Focused Verification

- [ ] 6.1 Run all RED tests from section 1 and confirm they now pass; add edge-case coverage until the changed models, migration, policy, source attribution, and settings logic meet the project's relevant-service coverage target without deleting meaningful assertions.
- [ ] 6.2 Commit the minimal GREEN implementation and its focused tests separately from the RED checkpoint, then inspect the commit diff for unrelated refactors, placeholder policies, new permissions, network access, secret material, and clipboard-payload logging.
- [x] 6.3 Regenerate the Xcode project if source/resource membership changed and run `scripts/validate-xcode-file-references.sh` to prove all Swift and localization resources resolve.
- [x] 6.4 Run Debug and Release builds plus focused `UserDefaultsConfig`, migration, policy, `ClipboardMonitor`, `PrivacyService`, source-provider, `SettingsViewModel`, localization, and logging-safety test suites.

## 7. Full QA And Independent Review

- [x] 7.1 Run the complete documented macOS XCTest suite, privacy usage-description checks, payload/log-safety scans, and strict OpenSpec validation; preserve actionable evidence for any failure or waiver.
- [ ] 7.2 Manually verify fresh install and v1.0.5 upgrade flows for enabled/disabled legacy blocks, Record/Don't Record actions, missing/disabled default Record behavior, pause and sensitive-filter precedence, text/image capture, relaunch, and removal/edit persistence.
- [ ] 7.3 Manually verify source-attribution behavior with Settings frontmost, at least two external applications, rapid focus changes around copy, unavailable source identity, and the three localized Privacy interfaces without claiming exact origin detection.
- [x] 7.4 Obtain an independent subagent review of correctness, privacy/security, migration rollback safety, accessibility, localization, and missing tests; resolve every blocking finding and rerun affected focused/full validation.
- [ ] 7.5 Review the final diff for payload-free logs, unchanged legacy fail-safe data, no SQLite migration, no deferred policy placeholders, no unrelated edits, and accurate checkbox/evidence state before declaring the change ready for v1.1 integration QA.
