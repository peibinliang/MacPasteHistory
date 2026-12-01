## ADDED Requirements

### Requirement: Indexed History Recall
The system SHALL maintain an SQLite FTS5 external-content index of each history record's canonical searchable text and use it to recall every record matched by an FTS-compatible literal substring query without a fixed recent-record window.

#### Scenario: Find an older indexed record
- **WHEN** an FTS-compatible keyword matches a record older than the former 500-candidate window
- **THEN** the record is recalled and remains eligible for the existing Swift matcher and ranker

#### Scenario: Keep structured filters authoritative
- **WHEN** keyword recall is combined with application, content-type, favorite, date, or tag filters
- **THEN** only records satisfying every structured filter are returned as candidates

### Requirement: Safe Private MATCH Construction
The system SHALL convert parsed keyword terms into bound, quoted literal `MATCH` operands and SHALL NOT expose or accept raw FTS syntax through the public search query language.

#### Scenario: Search text resembles FTS syntax
- **WHEN** a user enters quotes, operators, punctuation, parentheses, column selectors, or other FTS metacharacters as keyword text
- **THEN** the system escapes and searches the text as literals or reports the existing safe parser error without executing user-controlled FTS syntax

#### Scenario: Structured query contains a tag
- **WHEN** a parsed query contains `tag:<name>` plus keyword terms
- **THEN** the tag is applied through the structured relational filter and is never interpolated into `MATCH` or SQL

### Requirement: Unicode And Compatibility Recall
The system SHALL preserve the existing case-insensitive substring and Swift fuzzy-ranking behavior for Latin text, Chinese text, mixed scripts, Emoji, OCR text, and terms that the trigram index cannot safely or completely recall.

#### Scenario: Search term is shorter than three tokenizer characters
- **WHEN** a normalized keyword cannot form a trigram
- **THEN** the system uses the bounded compatibility fallback and the existing Swift matcher rather than returning a false empty result

#### Scenario: Compatibility fallback is paged
- **WHEN** the bounded compatibility set requires more than one provider page
- **THEN** the system pages only within the newest 500 structured-filtered candidates by exact cursor identity, returns each candidate at most once, and does not expand the fallback window

#### Scenario: Search uses Emoji, Chinese, or mixed scripts
- **WHEN** tokenizer analysis determines that a keyword's grapheme or normalization behavior cannot guarantee complete indexed recall
- **THEN** the system unions a bounded compatibility candidate set with indexed candidates, deduplicates by history ID, and applies the existing matcher and ranker

#### Scenario: Fuzzy ranking needs non-literal candidates
- **WHEN** the existing Swift ranking semantics may accept a candidate that literal `MATCH` cannot recall
- **THEN** the system evaluates the bounded compatibility set without changing the public matching or ranking rules

### Requirement: Transactional Index Synchronization
The system SHALL synchronize the FTS index in the same SQLite transaction as every history mutation that can create, change, or remove canonical searchable text.

#### Scenario: Insert or deduplicated refresh
- **WHEN** a history record is inserted or a deduplicated record is refreshed with changed searchable content
- **THEN** the committed index row reflects the committed base row

#### Scenario: OCR or derived content changes search text
- **WHEN** OCR updates canonical searchable text or a derived history record is created
- **THEN** the corresponding FTS row is updated or inserted before that transaction commits

#### Scenario: Delete or clear history
- **WHEN** one history record is deleted or all history is cleared
- **THEN** the same transaction removes every affected FTS entry and no deleted content remains searchable

#### Scenario: Mutation rolls back
- **WHEN** a history mutation fails and its transaction is rolled back
- **THEN** its trigger-driven FTS changes are also rolled back and the pre-transaction index remains consistent

### Requirement: Upgrade, Integrity, And Recovery
The system SHALL add the FTS schema through append-only migration V7, backfill existing rows transactionally, verify index integrity, and provide an idempotent explicit rebuild path that preserves the base history table.

#### Scenario: Upgrade an existing database
- **WHEN** V7 opens a valid pre-V7 database
- **THEN** the migration creates the external-content table and synchronization triggers, backfills all existing searchable rows, verifies them, and advances the schema version only after success

#### Scenario: Migration or backfill fails
- **WHEN** table creation, trigger creation, backfill, or validation fails
- **THEN** the migration rolls back without deleting or rewriting existing history and the prior schema version remains recorded

#### Scenario: Index inconsistency is detected
- **WHEN** startup diagnostics or an explicit integrity check detects missing, stale, extra, or corrupt FTS state
- **THEN** the system reports recoverable derived-state damage without automatically rebuilding and can rebuild and revalidate from `clipboard_history` only through the explicit repair path without resetting user history

#### Scenario: Recorded V7 is not currently ready
- **WHEN** migration 7 is recorded but the current runtime lacks FTS5/trigram support or the installed FTS table and exact trigger set do not match canonical V7
- **THEN** the system reports Search V2 unavailable, preserves the recorded schema and History unchanged, performs no automatic repair, and uses bounded relational fallback

#### Scenario: History write arrives during explicit rebuild
- **WHEN** an app-owned History mutation reaches persistence while an explicit FTS rebuild owns maintenance
- **THEN** the mutation waits synchronously for rebuild commit or rollback, then executes once under the same shared coordinator instead of competing for SQLite's busy timeout

### Requirement: Search V2 Performance Gates
The system SHALL pass repeatable search correctness and responsiveness gates at 10,000, 50,000, and 100,000 history records before FTS recall is enabled for release.

#### Scenario: Run the large-dataset matrix
- **WHEN** indexed literal, structured-filter, fallback, cancellation, and rebuild fixtures run at 10,000, 50,000, and 100,000 records
- **THEN** expected IDs and ordering are correct, no query blocks the main thread, superseded work remains cancellable, and recorded p95 latency stays within the approved gate for each dataset

#### Scenario: A release gate fails
- **WHEN** any correctness, integrity, cancellation, memory, or latency threshold fails at a required dataset size
- **THEN** Search V2 is not released until the regression is fixed or an explicit pending product decision changes the gate
