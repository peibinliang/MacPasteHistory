## Why

The current search recall path caps SQL candidates at 500 and relies on `%term%` `LIKE` predicates, so relevant older records can disappear as a library grows. V1.1 needs an indexed recall layer that scales to large histories without weakening the current structured filters, Unicode substring behavior, or Swift ranking semantics.

## What Changes

- Add an SQLite FTS5 index over the canonical searchable history text, with append-only migration, old-row backfill, transactional synchronization, integrity checks, and an explicit rebuild path.
- Replace the fixed 500-row keyword recall bottleneck with FTS-backed recall followed by the existing `SearchRanker` for final ordering.
- Preserve structured SQL filters before/alongside recall, including application, content type, favorite, date, and the V1.1 tag filter.
- Preserve existing case-insensitive substring behavior for Chinese, Latin text, mixed scripts, Emoji, OCR text, and queries shorter than the selected FTS tokenizer can recall through a bounded compatibility fallback.
- Keep FTS `MATCH` syntax internal; user-entered queries continue through the existing safe query parser and never become raw SQL or raw FTS expressions.
- Cover insert, deduplicated content refresh, delete, clear-all, OCR update, derived-record creation, upgrade, rollback, corruption/rebuild, cancellation, and large-dataset search behavior.
- Do not enable WAL or change the already verified database concurrency policy as part of this change.

## Capabilities

### New Capabilities

- `fts5-search-recall`: Indexed, migration-safe, Unicode-compatible history recall and rebuild behavior for Search V2.

### Modified Capabilities

- `improve-history-experience`: History keyword search changes from a fixed-size `LIKE` candidate window to complete indexed recall while retaining structured filters, latest-result ownership, and Swift ranking.

## Impact

- Affects `MigrationManager`, `ClipboardHistoryRepository`, OCR/history mutation paths, `SearchCandidateSQLBuilder`, `SearchCandidateProvider`, `SearchCoordinator`, search tests, database fixtures, release smoke coverage, and database/search documentation.
- Depends on the V1.1 schema-version allocation and on the tag-query contract from `add-v1-1-tags-and-smart-collections`.
- Introduces no network access and keeps all indexing and search data inside the existing local SQLite database.
