## Purpose

Let users save bounded, named structured searches as dynamic local collections without copying or owning History records.

## ADDED Requirements

### Requirement: Persisted Collection Definition And Order
The system SHALL persist each Smart Collection as a unique normalized display name, an original structured-search query, a supported query-format version, and a stable user-visible order, with at most 100 Smart Collections.

#### Scenario: Create a valid Collection
- **WHEN** the user saves a unique name of 1 to 64 user-perceived characters and a non-empty query of at most 512 user-perceived characters that the shared parser accepts without issues
- **THEN** the system stores the original query, current query-format version, and a deterministic order without storing History payload or membership rows.

#### Scenario: Reject an invalid definition
- **WHEN** the name or query is blank after trimming, exceeds its bound, the name duplicates an existing normalized Collection name, the query has any parse issue, or 100 Collections already exist
- **THEN** the system rejects the save with localized guidance and preserves all existing Collections.

#### Scenario: Reorder Collections
- **WHEN** the user reorders Smart Collections
- **THEN** the system persists a unique deterministic order transactionally and retains that order after relaunch.

### Requirement: Dynamic Collection Membership
The system SHALL execute a Smart Collection's original query through the same public parser, filter merger, candidate provider, and ranking lifecycle used by History search every time the Collection is opened or refreshed.

#### Scenario: Newly matching History appears
- **WHEN** new or updated History begins to satisfy a saved Collection query
- **THEN** that History appears the next time the Collection executes without copying the History or editing the Collection.

#### Scenario: History stops matching or is deleted
- **WHEN** History no longer satisfies the query or is deleted by the user or cleanup
- **THEN** it no longer appears in the Collection and no Collection-owned copy remains.

#### Scenario: Collection refers to a deleted Tag
- **WHEN** a valid saved query filters by a Tag that no longer exists
- **THEN** the Collection returns no match for that Tag condition and does not recreate the Tag or broaden the query.

### Requirement: Invalid Collections Fail Closed
The system SHALL return no results and an actionable localized error when a persisted Collection query has any parse issue or declares an unsupported query-format version.

#### Scenario: Open a malformed persisted query
- **WHEN** stored data contains a malformed or no-longer-valid known structured-search condition
- **THEN** the Collection shows no History, identifies that its query must be edited, and does not execute only the remaining valid fragments.

#### Scenario: Open a future query version
- **WHEN** a Collection's `query_version` is newer than the running app supports
- **THEN** the Collection returns no History and reports that the query format is unsupported without rewriting or deleting the stored definition.

#### Scenario: Search execution fails
- **WHEN** the shared candidate provider fails while executing a valid Collection
- **THEN** the Collection does not substitute an unfiltered History list and presents a retryable error.

### Requirement: Collection Lifecycle And Clear Data
The system SHALL let users edit and delete Smart Collection definitions independently of History and SHALL include all Collection definitions in confirmed Clear All Data.

#### Scenario: Edit or delete a Collection
- **WHEN** the user saves a valid edit or deletes a Collection
- **THEN** only the Collection definition and order change; History records, Tags, and History payloads remain unchanged.

#### Scenario: Clear all app data
- **WHEN** the user confirms Clear All Data
- **THEN** all Smart Collection definitions are removed together with History and Tag organization data.

### Requirement: Additive V6 Collection Persistence
The system SHALL introduce Smart Collections in the reserved additive SQLite migration V6 and SHALL preserve their query version and stable order across relaunches.

#### Scenario: Upgrade an existing database
- **WHEN** a database with migrations V1 through V5 starts the new version
- **THEN** V6 creates the Smart Collection table transactionally with no copied History membership.

#### Scenario: Roll back and upgrade again
- **WHEN** an older compatible app ignores the additive V6 table and the user later returns to the new version
- **THEN** the Collection definitions, query versions, and order remain available without a destructive downgrade or duplicate migration.
