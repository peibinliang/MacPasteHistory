## Context

V1.0.5 has a safe structured-search pipeline (`SearchQueryParser` → filter merge → immediate loaded-item filtering → database candidates → Swift ranking), but History has no reusable organization metadata and recurring queries cannot be saved. SQLite migrations V1–V4 are published, V5 is reserved for Pinned Slots, V6 is reserved here, and V7 is reserved for FTS5 Search V2. Tags and Collections must remain local, must not copy History payloads, and must preserve ordinary cleanup behavior.

The current immediate path filters only fields already carried by `ClipboardHistoryItem`. Adding a database-only Tag predicate would make the first result set disagree with the debounced database response, so Tag snapshots and mutation freshness are part of the search contract rather than a UI-only concern.

## Goals / Non-Goals

**Goals:**

- Add normalized, reusable many-to-many Tags with explicit input and association bounds.
- Add dynamic Smart Collections backed only by validated saved search definitions.
- Extend the public structured parser with safe `tag:` conditions and identical immediate/database semantics.
- Reserve one immutable, additive V6 migration and define cleanup, upgrade, and rollback behavior.
- Keep all organization metadata local and payload-free in logs and diagnostics.

**Non-Goals:**

- Protecting tagged History from retention, count cleanup, or explicit deletion.
- Materializing Collection membership or copying History content into a Collection.
- Exposing raw SQL/FTS syntax, adding FTS5 itself, cloud sync, sharing, or Tag hierarchy.
- Modifying published migrations or adding a destructive downgrade.

## Decisions

### Generate Unicode identity keys in the application

For Tag names and Collection names, the application trims surrounding Unicode whitespace/newlines, rejects control characters, produces the display form with canonical composition, and computes a stable key using Unicode compatibility normalization plus locale-independent case folding. The same normalizer is used by repositories, the parser, immediate matching, SQL bindings, and suggestions. SQLite `NOCASE` is not used as the identity contract because it is ASCII-oriented and would make composed/decomposed or non-ASCII case variants inconsistent.

Tag display names are 1–32 user-perceived characters and each History record may have at most 20 Tags. Collection names are 1–64 characters, queries are non-empty and at most 512 characters, and at most 100 Collections may exist. Bounds are checked before opening a write transaction and database constraints/unique keys provide the final race-safe guard.

### Freeze the additive V6 schema

V6 creates exactly these organization tables (timestamps use the existing canonical SQLite date codec):

```sql
CREATE TABLE tags (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT NOT NULL,
    normalized_key TEXT NOT NULL UNIQUE,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    CHECK(length(name) > 0),
    CHECK(length(normalized_key) > 0)
);

CREATE TABLE history_tags (
    history_id INTEGER NOT NULL REFERENCES clipboard_history(id) ON DELETE CASCADE,
    tag_id INTEGER NOT NULL REFERENCES tags(id) ON DELETE CASCADE,
    created_at TEXT NOT NULL,
    PRIMARY KEY (history_id, tag_id)
);

CREATE TABLE smart_collections (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT NOT NULL,
    normalized_name_key TEXT NOT NULL UNIQUE,
    query TEXT NOT NULL,
    query_version INTEGER NOT NULL,
    sort_order INTEGER NOT NULL UNIQUE,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    CHECK(length(name) > 0),
    CHECK(length(normalized_name_key) > 0),
    CHECK(length(query) > 0),
    CHECK(query_version > 0),
    CHECK(sort_order >= 0)
);
```

Indexes on `history_tags(tag_id, history_id)` and `history_tags(history_id, tag_id)` support Tag filtering and hydration; the composite primary key supplies the latter uniqueness/index contract, so implementation SHALL avoid a redundant index if SQLite already provides it. Foreign keys point from associations to parents: deleting History or a Tag cascades only association rows and can never cascade from a Tag into History. Retention leaves unused reusable Tags intact. Confirmed Clear All Data deletes Collections, associations, Tags, and History in one transaction before existing payload-file cleanup proceeds.

### Keep Tag snapshots revisioned across both search paths

Repository reads hydrate each loaded `ClipboardHistoryItem` with Tag display values and normalized keys. Tag mutations return the affected History snapshot and advance a process-local monotonic Tag-association revision. The ViewModel updates loaded rows, invalidates the current search generation, and re-executes an active query.

Immediate filtering uses the same normalized keys and repeated-condition AND semantics as SQL. It may publish Tag-filtered results only when the loaded snapshot revision equals the current repository revision; otherwise it publishes no speculative Tag result and waits for the database response. The database query binds normalized keys and uses one correlated/existence predicate per distinct requested Tag (or an equivalent grouped `HAVING COUNT(DISTINCT ...)` plan). Search generation ownership continues to prevent an older response from replacing newer state.

### Extend one parser and give Collections a strict execution policy

`tag:` becomes a known structured prefix and supports existing quoted/escaped value rules. Unlike singleton dimensions such as `app:`, repeated Tag tokens are retained, deduplicated by normalized key, and combined with AND semantics. Invalid interactive Tag values become parse issues and removable error tokens; they never become a match-all condition, while existing valid interactive terms continue under current search behavior.

Smart Collections persist the original query plus `query_version = 1` and call the same public parser and search coordinator every time they open or refresh. Creation and editing require a non-empty query with no parse issues. Reading a malformed stored query or unsupported query version is stricter: it returns no results and an actionable edit error. It never drops an invalid fragment and runs a broader query. A syntactically valid query for a deleted Tag simply has zero matches.

### Persist deterministic Collection order without membership

Collections use a contiguous zero-based `sort_order`. Create appends after the current maximum; reorder, delete compaction, and conflicting writes run in one `BEGIN IMMEDIATE` transaction and use a collision-safe temporary ordering phase before assigning final unique values. Collection rows contain no History ID, content, or membership cache, so newly matching History appears through ordinary query execution and cleanup needs no Collection repair.

## Risks / Trade-offs

- [Unicode behavior drifts between code paths] → Put normalization in one application service and lock composed/decomposed, compatibility, non-ASCII case, whitespace, and Emoji fixtures across model, parser, and repository tests.
- [Immediate Tag results briefly show stale membership] → Carry normalized Tag snapshots plus a revision and suppress speculative Tag results when freshness is unknown.
- [Cascade direction accidentally deletes History] → Verify `PRAGMA foreign_key_list`, delete a Tag and an association in migration tests, and assert History payloads remain.
- [Invalid saved queries silently expose all History] → Treat every parse issue, unsupported query version, and provider failure as a fail-closed empty Collection state.
- [Ordering uniqueness conflicts during reorder] → Serialize writes with `BEGIN IMMEDIATE` and assign collision-safe temporary values before final contiguous order.
- [Tags create an expectation of retention] → State in UI/docs/tests that only Favorites or future durable assets have their separately specified policies; Tags never protect History.

## Migration Plan

1. Keep published V1–V4 unchanged and land Pinned Slots as reserved V5 before this change.
2. Add one transactional, immutable V6 migration that creates `tags`, `history_tags`, `smart_collections`, their constraints/indexes, and the `schema_migrations` record. Fresh databases and V1.0.5/V5 upgrade fixtures must converge on the same schema.
3. Ship repositories and the shared Unicode normalizer before exposing Tag or Collection UI. Validate foreign keys, cascade direction, bounds, duplicate races, ordering, and Clear All Data in tests.
4. Add Tag hydration/revisions and both search paths together; do not enable `tag:` until immediate and database results pass the same fixtures.
5. Add Collection UI only after strict parser validation and fail-closed execution are covered. FTS5 V7 must consume this public Tag-filter contract rather than reinterpret saved queries.
6. Rollback is non-destructive: an older compatible binary ignores the additive V6 tables and continues reading core History. It must not delete organization rows or mark V6 down. Re-upgrade sees the existing migration record and data. A failed V6 transaction leaves neither partial tables nor a recorded migration and can retry safely.
