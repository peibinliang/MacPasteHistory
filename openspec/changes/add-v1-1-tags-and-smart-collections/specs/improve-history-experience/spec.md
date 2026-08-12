## ADDED Requirements

### Requirement: Tag-Aware Structured History Search
The system SHALL extend the safe structured-search grammar with `tag:<name>`, SHALL compare Tag identity using the same app-generated Unicode normalized key used for persistence, and SHALL apply repeated Tag conditions with AND semantics alongside keywords and other structured filters.

#### Scenario: Filter by one or more Tags
- **WHEN** the user searches with one or more valid `tag:` conditions, including a quoted Tag name containing spaces
- **THEN** only History associated with every requested normalized Tag is returned together with any other active search conditions.

#### Scenario: Suggest a Tag condition
- **WHEN** the user enters a Tag prefix or Tag value eligible for completion
- **THEN** suggestions use existing Tag display names and insert an escaped `tag:` condition without exposing raw SQL or FTS syntax.

#### Scenario: Enter an invalid Tag condition
- **WHEN** an interactive search contains a blank, oversized, malformed, or unterminated `tag:` condition
- **THEN** the parser reports a removable localized issue, does not treat that condition as a broad match, and preserves the existing interactive-search behavior for other valid conditions and terms.

#### Scenario: Match immediate and database results
- **WHEN** a Tag-filtered search has both an immediate loaded-item result and a later database result for the same current request
- **THEN** both paths evaluate the same normalized Tag keys and AND semantics, and an immediate result is published only from a Tag snapshot current with the latest association mutation.

#### Scenario: Tag association changes during search
- **WHEN** a Tag is attached, removed, renamed, or deleted while a Tag-filtered search is active
- **THEN** stale immediate results are invalidated, the current search is re-executed, and an older asynchronous response cannot replace the newer Tag state.
