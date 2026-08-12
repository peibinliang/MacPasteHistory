## Why

Content type and favorites are not enough to organize a growing clipboard library, and users currently have to reconstruct recurring structured searches each time. V1.1 needs user-defined Tags plus dynamic Smart Collections so important content can be classified once and revisited through saved queries without duplicating history data.

## What Changes

- Add reusable Tags that can be attached many-to-many to text or image History records, shown and edited from history workflows.
- Normalize Tag input with trimmed Unicode text and a case-insensitive uniqueness key; enforce explicit length/count bounds and reject blank or malformed values.
- Add `tag:<name>` to the safe structured search grammar, suggestions, SQL filtering, immediate-result behavior, and localized error handling.
- Ensure deleting a Tag or a Tag association never deletes the underlying History record; deleting History removes only its associations.
- Add Smart Collections that persist a unique display name, the original structured search query, stable ordering metadata, and a query-format version.
- Execute a Collection's query dynamically through the shared search pipeline every time it is opened so newly matching History appears automatically and no History payload is copied into a Collection.
- Validate saved and edited Collection queries. An invalid or no-longer-supported query displays an actionable error and returns no results rather than silently broadening the search.
- Include Tags and Smart Collections in intentional Clear All Data behavior while keeping ordinary retention/count cleanup semantics explicit: Tags do not implicitly protect a History record from cleanup.

## Capabilities

### New Capabilities

- `history-tags`: Bounded, normalized many-to-many Tags for History records, including lifecycle and `tag:` filtering behavior.
- `smart-collections`: Persisted named structured queries that dynamically execute through the shared search pipeline without duplicating History.

### Modified Capabilities

- `improve-history-experience`: Structured history search gains safe `tag:` parsing, suggestions, filtering, and consistent immediate/database result semantics.

## Impact

- Adds append-only SQLite tables, repositories, models, and migrations for Tags, History associations, and Smart Collections.
- Affects `ClipboardHistoryItem` presentation data, search parsing/filtering/candidate recall, history detail/row actions, the main-panel organization UI, clear-data behavior, localization, and documentation.
- Establishes the Tag query contract consumed by `add-v1-1-fts5-search-v2`; Smart Collections must continue to use the public parser rather than raw SQL or FTS syntax.
- Requires migration, normalization, cascade, malformed-query, dynamic-membership, cleanup, concurrency, and cross-feature search tests.
