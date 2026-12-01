## Purpose

Allow users to organize local clipboard history with reusable, bounded Tags without changing the lifetime or ownership of the underlying History records.

## ADDED Requirements

### Requirement: Normalized Tag Identity
The system SHALL store a Tag with a user-visible name and an app-generated Unicode normalized key, SHALL treat Tags with the same normalized key as one Tag regardless of case or canonically/compatibly equivalent Unicode input, and SHALL NOT rely on SQLite `NOCASE` for Unicode identity.

#### Scenario: Create a valid Tag
- **WHEN** the user creates a Tag whose trimmed display name contains between 1 and 32 user-perceived characters
- **THEN** the system preserves a normalized display name, computes its normalized key in the application, and persists one reusable Tag.

#### Scenario: Reuse an equivalent Tag
- **WHEN** the user enters a Tag name whose app-generated normalized key already exists
- **THEN** the system reuses the existing Tag instead of creating a duplicate.

#### Scenario: Reject an invalid Tag name
- **WHEN** a Tag name is blank after trimming, exceeds 32 user-perceived characters, contains a control character, or cannot produce a non-empty normalized key
- **THEN** the system rejects the mutation with localized guidance and does not persist a partial Tag.

### Requirement: Bounded History Tag Associations
The system SHALL allow each text or image History record to have at most 20 distinct Tags and SHALL persist each History-to-Tag association at most once.

#### Scenario: Attach and remove Tags
- **WHEN** the user attaches or removes a valid Tag from a History record
- **THEN** the association and the displayed Tag state update atomically without changing the History payload.

#### Scenario: Reach the per-record limit
- **WHEN** a History record already has 20 Tags and the user attempts to attach another distinct Tag
- **THEN** the system rejects the new association, preserves the existing associations, and explains the limit.

#### Scenario: Concurrent duplicate attachment
- **WHEN** overlapping operations attempt to attach the same Tag to the same History record
- **THEN** the persisted relationship remains unique and the operation does not create duplicate visible Tags.

### Requirement: Tag Lifecycle Does Not Protect History
The system SHALL keep Tag ownership separate from History ownership: deleting a Tag or association SHALL NOT delete History, while deleting History SHALL remove its Tag associations, and the presence of Tags SHALL NOT exempt History from retention or count cleanup.

#### Scenario: Delete a Tag
- **WHEN** the user confirms deletion of a reusable Tag
- **THEN** the Tag and all of its associations are deleted while every associated History record and payload remains intact.

#### Scenario: Delete or clean tagged History
- **WHEN** tagged History is deleted explicitly or selected by ordinary retention or count cleanup
- **THEN** the History and its associations are deleted according to normal History rules, without treating Tags as protection, while the reusable Tag remains available.

#### Scenario: Clear all app data
- **WHEN** the user confirms Clear All Data
- **THEN** History, Tags, History-to-Tag associations, and Smart Collections are deleted as one intentional organization-data cleanup.

### Requirement: Additive V6 Tag Persistence
The system SHALL introduce Tags and History-to-Tag associations through the reserved additive SQLite migration V6 with foreign-key cascades in the association-to-parent direction.

#### Scenario: Upgrade an existing database
- **WHEN** a database with migrations V1 through V5 starts the new version
- **THEN** V6 creates the Tag and association tables transactionally without changing existing History rows or payload files.

#### Scenario: Reopen or roll back
- **WHEN** migration V6 is already recorded, or the user temporarily opens the database with an older compatible app version
- **THEN** V6 is not reapplied, the older version ignores the additive organization tables, and no destructive downgrade removes Tag data.
