## MODIFIED Requirements

### Requirement: Basic Filtering
The system SHALL allow users to combine keyword search with content type, favorites, application, date, and tag filters; SHALL immediately filter compatible currently loaded items; and SHALL obtain complete indexed recall for FTS-compatible literal substrings before applying the existing Swift matcher and final ranking.

#### Scenario: Filter records
- **WHEN** the user selects a content type or favorites filter
- **THEN** only matching records are displayed

#### Scenario: Combine structured filters and keywords
- **WHEN** the user submits keywords together with application, date, content-type, favorite, or tag filters
- **THEN** the database candidate set satisfies all structured filters and the existing Swift matcher and ranker determine the final visible results

#### Scenario: Search beyond the recent candidate window
- **WHEN** an FTS-compatible literal substring matches a record anywhere in the retained history
- **THEN** the matching record is eligible for display regardless of its age or position relative to the former 500-record limit

#### Scenario: Preserve immediate and latest-result ownership
- **WHEN** search text changes while an earlier database request is pending
- **THEN** compatible loaded items may update immediately, superseded work is cancelled where possible, and only the latest SearchCoordinator generation may publish database results

#### Scenario: Preserve compatibility matching
- **WHEN** a keyword requires the short-term, Unicode, Emoji, Chinese, mixed-script, or fuzzy compatibility path
- **THEN** a bounded fallback supplies candidates to the same public matcher and ranker without exposing FTS syntax or silently broadening structured filters

#### Scenario: Search V2 readiness is unavailable
- **WHEN** runtime capability or the installed canonical V7 table-and-trigger contract is unavailable
- **THEN** search remains usable through newest-first relational recall capped at 500, and provider paging does not broaden or duplicate that bounded fallback set
