## 1. Baseline And TDD Guardrails

- [x] 1.1 Run the current full unit-test suite, Debug build, Xcode file-reference validation, `git diff --check`, and privacy-log scan; record any pre-existing failure before changing production behavior
- [x] 1.2 Inventory the current V1–V4 migration chain, History text/image persistence, cleanup and Clear All Data boundaries, `PasteCoordinator` request/accounting model, main-panel keyboard policy, shortcut registration, and dependency assembly so the implementation reuses existing seams
- [x] 1.3 Add failing model and repository tests for exactly nine logical slots, 1–9 validation, empty-slot projection, text/custom-text/image snapshots, persistence across reopen, and one populated row per slot; run the focused suite to prove RED
- [x] 1.4 Add failing replacement and asset-lifecycle tests for unapproved occupied-slot writes, stale expected state, cancelled replacement, transactional rollback, slot-owned image copies, superseded asset cleanup after commit, and ordinary History cleanup independence; run the focused suite to prove RED
- [x] 1.5 Add failing integration tests for copy/automatic-paste outcomes, exact-once slot usage attribution, missing Accessibility fallback, keyboard conflict isolation, explicit slot clearing, and confirmed Clear All Data; commit the complete failing-test RED checkpoint before modifying production code

## 2. V5 Schema, Models, And Repository

- [x] 2.1 Add append-only migration V5 for `pinned_slots` with `slot_number` as the 1–9 primary key, snapshot kind/content, provenance-only source fields, slot-owned image metadata and paths, usage timestamps, and created/updated timestamps; leave V1–V4 immutable
- [x] 2.2 Add migration tests for a fresh database, V4-to-V5 upgrade, the shipped V1.0.2 build-4 fixture, failed-migration rollback/version recording, schema constraints, and reopen persistence
- [x] 2.3 Add typed slot number, snapshot-kind, snapshot payload, provenance, expected-state/replacement-authorization, and repository error models with bounded non-blank custom-text validation and no forced unwraps
- [x] 2.4 Implement the slot repository behind parameter-bound SQL so it projects nine ordered logical slots, rejects invalid numbers, supports read/assign/clear/clear-all operations, and never allows an occupied row to change without a matching explicit replacement precondition
- [x] 2.5 Make assign/replace compare-and-swap operations transactional, preserve the old row on validation or database failure, expose actionable errors without logging content, and run the V5/model/repository focused suite to GREEN
- [x] 2.6 Commit the schema, migration, model, and repository GREEN checkpoint after reviewing the focused diff and test evidence

## 3. Slot-Owned Image Snapshot Storage

- [x] 3.1 Add a dedicated `PinnedSlots` Application Support storage boundary with canonical-root checks, restrictive directory creation, deterministic unique asset naming, configured per-image limits, and separate original/thumbnail handling; do not store image blobs in SQLite
- [x] 3.2 Implement validated staging and atomic promotion for image assignment so a slot owns copies independent of History paths, failed validation/transactions remove staged files, and old assets are deleted only after the new row commits
- [x] 3.3 Implement clear, replace, clear-all, and conservative orphan-reconciliation cleanup that deletes only proven canonical children of the slot root, preserves uncertain paths, reports per-item failures without sensitive values, and remains idempotent
- [x] 3.4 Verify text snapshots create no files, image snapshots survive source History deletion and ordinary retention/count/storage cleanup, missing/corrupt assets fail safely, and slot storage is reported separately from History storage
- [x] 3.5 Run image-store, repository rollback, History cleanup, and reconciliation focused tests to GREEN and commit the slot-image-storage checkpoint

## 4. Shared Copy And Automatic-Paste Coordination

- [x] 4.1 Generalize paste attribution from mandatory History identity to a typed reusable source that supports History and Pinned Slot while preserving all existing History restore/action-output behavior and accounting
- [x] 4.2 Route slot text and image copy through the existing clipboard writer/restoration suppression path so copy requires no Accessibility permission and cannot be captured as a new History item
- [x] 4.3 Route slot automatic paste through the existing `PasteCoordinator` permission gate, target activation, cancellation, clipboard-only fallback, feedback, and outcome semantics; do not add a second synthetic-paste or Accessibility implementation
- [x] 4.4 Update slot usage exactly once for successful copy or accepted paste coordination according to the established outcome contract, and never increment for validation failure, cancellation before clipboard write, or rejected replacement
- [x] 4.5 Run focused characterization/regression tests for History sources plus slot text/image copy, disabled Automatic Paste, missing Accessibility, missing target, dispatch failure, cancellation, and success; commit the shared-paste GREEN checkpoint

## 5. Main-Panel Pinned Experience

- [x] 5.1 Add a focused Pinned Slots ViewModel/controller boundary that loads nine ordered slots, assigns History text/image snapshots, validates custom text, requests occupied-slot confirmation, clears one slot, and surfaces non-sensitive loading/success/failure feedback without database or pasteboard logic in Views
- [x] 5.2 Add the main-panel Pinned area with numbered identity, bounded text/image preview, explicit empty state, assign/edit/replace/clear controls, selection/focus behavior, and accessible labels; keep layout usable at the supported minimum panel size
- [x] 5.3 Add History-item actions to choose a destination slot and custom-text entry/edit flow; ensure cancelling confirmation leaves the prior snapshot byte-for-byte unchanged and creates no orphan asset
- [x] 5.4 Layer panel-local number-key actions over the existing main-panel keyboard policy without breaking search, list navigation, content-action commands, or text-entry focus
- [x] 5.5 Extend the existing shortcut service to register configurable per-slot global actions independently, preserve the main panel shortcut, report the exact conflicting slot, and leave all other working registrations unchanged
- [x] 5.6 Wire slot repository, image storage, ViewModel, PasteCoordinator source/accounting, cleanup, shortcuts, and app lifecycle through dependency assembly; keep I/O off the main thread and UI state changes on the main actor
- [x] 5.7 Add ViewModel, keyboard-policy, shortcut-conflict, layout, accessibility, relaunch, and end-to-end slot tests; run the focused UI/integration suite to GREEN and commit the Pinned experience checkpoint

## 6. Deletion, Migration, And Regression Boundaries

- [x] 6.1 Prove ordinary History item deletion, retention cleanup, count cleanup, image-storage cleanup, and reconciliation never enumerate, delete, or invalidate slot records or slot-owned assets
- [x] 6.2 Extend the confirmed Clear All Data coordinator to remove all slot rows and proven slot-owned assets together with other managed application data, with deterministic partial-failure reporting and safe repeat execution
- [x] 6.3 Verify empty-slot clear, populated text/image clear, occupied replacement, relaunch, upgrade, rollback, missing asset, and cleanup race scenarios under representative database and filesystem fixtures
- [x] 6.4 Run the focused migration, cleanup, Clear All Data, paste, shortcut, and end-to-end regression suites and commit the deletion/integration GREEN checkpoint

## 7. Localization And Documentation

- [x] 7.1 Add English, Simplified Chinese, and Traditional Chinese strings for the Pinned area, nine slot labels, empty/custom-text states, assign/replace confirmation, clear actions, shortcut conflicts, copy/paste feedback, Accessibility fallback, validation, and storage errors
- [x] 7.2 Add localization-key parity, interpolation, accessibility-label, and unsupported-locale fallback tests for every new user-visible state
- [x] 7.3 Update README, English README, user guide, feature list/roadmap references, and CHANGELOG with the exact nine-slot text/image/custom-text scope, ordinary-cleanup independence, replacement confirmation, and Accessibility requirements for automatic paste only
- [x] 7.4 Update the v1.1 feature design, overall architecture, database schema/migration history, image-storage design, shortcut/automatic-paste behavior, privacy policy, test plan/manual QA record, and development log; document the V5 table, slot asset root, deletion boundaries, local-only storage, and rollback behavior
- [x] 7.5 Review documentation against implemented code and record any genuinely external/manual evidence gap in `docs/planning/PENDING_DECISIONS.md` instead of marking it complete

## 8. Full QA, Privacy, And Independent Review

- [x] 8.1 Run Xcode file-reference validation, `git diff --check`, Debug and Release builds, the complete unit/integration test suite with relevant coverage evidence, all V1–V5 migration/upgrade fixtures, and release-readiness checks applicable before packaging
- [x] 8.2 Run the privacy/log scan and manual source review to prove slot text/image bytes, previews, canonical paths, and replacement payloads are never uploaded or logged; verify no new permission is requested for copy and existing Accessibility gating remains limited to automatic paste
- [ ] 8.3 Run manual macOS QA for all nine empty/populated slots, History and custom-text assignment, text/image copy, successful and fallback automatic paste, occupied replacement cancel/confirm, local/global keyboard actions and conflicts, History cleanup independence, clear-one, Clear All Data, relaunch, and V4-to-V5 upgrade
- [x] 8.4 Have an independent QA subagent inspect acceptance evidence and test gaps, and have a separate independent reviewer subagent audit correctness, transaction/asset safety, privacy, concurrency, migration compatibility, shortcut regressions, localization, and documentation consistency
- [x] 8.5 Fix every blocking review finding, add regression tests first for discovered defects, rerun affected focused suites plus full verification, and obtain clean follow-up QA and review results
- [ ] 8.6 Confirm every Pinned Slots scenario and Definition of Done gate has evidence, run OpenSpec strict validation, review the final diff for unrelated changes, and mark tasks complete only after the implementation and documentation are actually delivered
