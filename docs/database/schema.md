# Database Schema

## Current State

The app initializes a SQLite database file at:

```text
~/Library/Application Support/MacPasteHistory/clipboard.db
```

The database is migrated on startup by `MigrationManager`.

Published V1–V4 migrations remain immutable, V5 owns Pinned Slots, additive V6 owns Tags and Smart Collections, and additive V7 owns the derived FTS5 Search V2 index.

## Tables

### `schema_migrations`

Tracks applied database migrations.

| Field | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `version` | INTEGER | Yes | None | Migration version primary key. |
| `name` | TEXT | Yes | None | Migration name. |
| `applied_at` | DATETIME | Yes | `CURRENT_TIMESTAMP` | Apply time. |

### `clipboard_history`

Stores local clipboard history records. The current implementation writes text records only.

| Field | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `id` | INTEGER | Yes | Auto increment | Primary key. |
| `content_type` | TEXT | Yes | None | Active values: `text`, `image`. |
| `text_content` | TEXT | No | `NULL` | Plain text clipboard content. |
| `file_path` | TEXT | No | `NULL` | Stored image file path for image history. |
| `thumbnail_path` | TEXT | No | `NULL` | Stored thumbnail file path for image history. |
| `source_app` | TEXT | No | `NULL` | Frontmost app name when available. |
| `source_bundle_id` | TEXT | No | `NULL` | Frontmost app bundle id when available. |
| `content_hash` | TEXT | Yes | None | SHA-256 hash for deduplication. |
| `text_length` | INTEGER | Yes | `0` | Sanitized text character count. |
| `file_size` | INTEGER | No | `NULL` | Stored image file size in bytes. |
| `image_width` | INTEGER | No | `NULL` | Stored image pixel width. |
| `image_height` | INTEGER | No | `NULL` | Stored image pixel height. |
| `image_format` | TEXT | No | `NULL` | Normalized stored image format, currently `png`. |
| `is_favorite` | INTEGER | Yes | `0` | Favorite flag used by favorites-only filtering. |
| `is_sensitive` | INTEGER | Yes | `0` | Sensitive flag for later privacy controls. |
| `created_at` | DATETIME | Yes | `CURRENT_TIMESTAMP` | Copy time and list sort key. |
| `updated_at` | DATETIME | Yes | `CURRENT_TIMESTAMP` | Last update time. |

### `ai_token_usage`

Stores provider-reported accounting metadata for successful AI responses. It never stores source text, prompts, model output, history IDs, or API keys.

| Field | Type | Required | Description |
| --- | --- | --- | --- |
| `id` | INTEGER | Yes | Auto-increment primary key. |
| `request_id` | TEXT | Yes | Provider response ID; unique for exact-once accounting. |
| `provider` | TEXT | Yes | Provider identifier, currently `deepseek`. |
| `model_identifier` | TEXT | Yes | Configured model identifier captured when the provider request starts. |
| `input_tokens` | INTEGER | Yes | Non-negative provider-reported input tokens. |
| `output_tokens` | INTEGER | Yes | Non-negative provider-reported output tokens. |
| `total_tokens` | INTEGER | Yes | Non-negative provider-reported total tokens. |
| `cached_input_tokens` | INTEGER | No | Optional non-negative cached-input tokens. |
| `created_at` | DATETIME | Yes | Local insertion time. |

### `pinned_slots`

Migration V5 stores stable Pinned Slot snapshots. Slot numbers are limited to
1–9 and are the primary key. An empty slot is an absent row; repository reads
still return nine ordered logical slots. History IDs are provenance only, not a
foreign-key ownership relationship.

| Field | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `slot_number` | INTEGER | Yes | None | Primary key constrained to 1–9. |
| `snapshot_kind` | TEXT | Yes | None | `text`, `customText`, or `image`. |
| `text_content` | TEXT | No | `NULL` | Independent text/custom-text snapshot. |
| `source_kind` | TEXT | No | `NULL` | Provenance category, currently `history` or `custom`. |
| `source_history_id` | INTEGER | No | `NULL` | Provenance-only History ID; no foreign key. |
| `file_path` | TEXT | No | `NULL` | Slot-owned original image path. |
| `thumbnail_path` | TEXT | No | `NULL` | Slot-owned thumbnail path. |
| `image_format` | TEXT | No | `NULL` | Normalized image format. |
| `file_size` | INTEGER | No | `NULL` | Non-negative original byte count. |
| `image_width` | INTEGER | No | `NULL` | Positive image width. |
| `image_height` | INTEGER | No | `NULL` | Positive image height. |
| `revision` | INTEGER | Yes | `1` | Positive compare-and-swap revision. |
| `reuse_copy_count` | INTEGER | Yes | `0` | Non-negative reserved reuse counter. |
| `paste_count` | INTEGER | Yes | `0` | Non-negative reserved paste counter. |
| `last_reuse_copied_at` | DATETIME | No | `NULL` | Last reuse-copy time when later integrated. |
| `last_pasted_at` | DATETIME | No | `NULL` | Last paste time when later integrated. |
| `created_at` | DATETIME | Yes | `CURRENT_TIMESTAMP` | First assignment time. |
| `updated_at` | DATETIME | Yes | `CURRENT_TIMESTAMP` | Latest successful assignment time. |

Pinned image blobs remain outside SQLite under
`~/Library/Application Support/MacPasteHistory/PinnedSlots/`. UUID-owned
directories move through `staging/`, `assets/`, and `trash/`. Canonical-root,
direct-child, regular-file, and symlink checks constrain source reads and managed
deletion. Assignment cleans failed staging/promotion, removes the previous asset
only after row commit, and uses quarantine restoration when a clear/delete rolls
back. Ordinary History rows and image files do not own slot snapshots.

### `tags`

Migration V6 stores reusable local Tag identity. The application—not SQLite `NOCASE`—generates `normalized_key` through the shared Unicode normalizer.

| Field | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `id` | INTEGER | Yes | Auto increment | Primary key. |
| `name` | TEXT | Yes | None | Display name validated to 1–32 user-perceived characters. |
| `normalized_key` | TEXT | Yes | None | Unique compatibility-normalized locale-independent case-folded identity. |
| `created_at` | TEXT | Yes | None | Canonical SQLite timestamp. |
| `updated_at` | TEXT | Yes | None | Canonical SQLite timestamp. |

### `history_tags`

Stores the many-to-many association only. Each History item has at most 20 distinct Tags, enforced inside the repository write transaction.

| Field | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `history_id` | INTEGER | Yes | None | References `clipboard_history(id) ON DELETE CASCADE`. |
| `tag_id` | INTEGER | Yes | None | References `tags(id) ON DELETE CASCADE`. |
| `created_at` | TEXT | Yes | None | Association creation time. |

The composite primary key is `(history_id, tag_id)`. Foreign keys point from associations to their parents: deleting History or a Tag removes association rows only; deleting a Tag cannot delete History.

### `smart_collections`

Stores dynamic saved-query definitions, never membership rows or History payload copies.

| Field | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `id` | INTEGER | Yes | Auto increment | Primary key. |
| `name` | TEXT | Yes | None | Display name validated to 1–64 characters. |
| `normalized_name_key` | TEXT | Yes | None | Unique shared-normalizer identity. |
| `query` | TEXT | Yes | None | Original query validated to 1–512 characters and zero parser issues. |
| `query_version` | INTEGER | Yes | None | Public query contract version; current value is `1`. |
| `sort_order` | INTEGER | Yes | None | Unique contiguous zero-based order. |
| `created_at` | TEXT | Yes | None | Canonical SQLite timestamp. |
| `updated_at` | TEXT | Yes | None | Canonical SQLite timestamp. |

## Indexes

| Index | Fields | Purpose |
| --- | --- | --- |
| `idx_clipboard_hash` | `content_hash` | Unique deduplication lookup. |
| `idx_clipboard_created_at` | `created_at` | Reverse chronological history list. |
| `idx_clipboard_content_type` | `content_type` | Type-specific queries and clear actions. |
| `idx_clipboard_favorite` | `is_favorite` | Favorites-only filtering. |
| `idx_clipboard_text_content` | `text_content` | Keyword search support. |
| `idx_ai_token_usage_model_created_at` | `model_identifier`, `created_at` | Per-model aggregation. |
| `idx_ai_token_usage_created_at` | `created_at` | Time-ordered aggregation. |
| `idx_history_tags_tag_history` | `tag_id`, `history_id` | Tag filtering and reverse association lookup. |

The `history_tags` composite primary key already supplies the `(history_id, tag_id)` lookup/uniqueness contract, so V6 does not add a redundant second index.

## V7: `clipboard_history_fts`

V7 creates an FTS5 external-content virtual table:

| Setting | Value |
|---|---|
| Indexed column | `searchable_text` |
| Authoritative content table | `clipboard_history` |
| Row identity | `clipboard_history.id` via `content_rowid='id'` |
| Tokenizer | `trigram` |

`clipboard_history_fts_ai`, `clipboard_history_fts_ad`, and `clipboard_history_fts_au_searchable_text` synchronize inserts, deletes, and updates of `searchable_text`. Delete and update use FTS5's external-content delete protocol with the old indexed value. Capture, deduplication refresh, OCR save, derived-record creation, individual deletion, retention cleanup, and clear operations therefore share the base write transaction; unrelated-column updates do not require a second repository write.

Migration first probes FTS5 and trigram support, then creates, backfills with the FTS rebuild command, integrity-checks, verifies exact base/index row-ID coverage, and versions the schema in one transaction. An unsupported capability returns an unavailable Search V2 capability without throwing, leaves initialization at V6 with the database connection and ordinary History writes usable, and creates no V7 table, trigger, or migration record. Search then uses the bounded newest-first relational compatibility path, and a later launch may retry V7 when both capabilities are available. Tested DDL and verification failures after V7 work begins remain transactional errors and non-destructive.

For an already-recorded V7, initialization re-probes runtime support and validates the canonical external-content table plus exact three-trigger schema. A stale or unsupported installed V7 reports Search V2 unavailable without changing the migration record, `user_version`, installed schema, or History, and it does not automatically rebuild. The fallback materializes at most the newest 500 structured-filtered relational candidates; provider pages slice only that fixed set by exact `(last_captured_at, id)` cursor identity and cannot enlarge the bound.

The index is derived local data: diagnosis builds a temporary trigram shadow index and streaming-compares its vocabulary with the persistent index. Diagnosis is read-only and never starts repair automatically. An explicit transactional rebuild shares one persistence-maintenance coordinator with every app-owned History mutation. Repair acquires exclusive ownership before opening its write transaction; an arriving History write waits synchronously for repair to commit or roll back and then executes once. Rebuild preserves base History and rolls back on failure or cancellation. V7 retains SQLite `DELETE` journal mode and introduces no network or new macOS permission.

Indexed reads use a composite `(last_captured_at, id)` keyset cursor with at most 2,000 rows per database/hydration batch. This batch bound does not restore an overall age/count cutoff for FTS-compatible literals; the separate compatibility path remains capped at the newest 500 candidates. The fixed-seed 10k/50k/100k Release evidence is recorded in [FTS5 Search V2 Scale Gate](../testing/fts5-search-v2-scale-gate.md).

## V6 Migration And Cleanup

Fresh databases and tested V4/V5 upgrades create the same three V6 tables without changing existing History or Pinned Slot rows. V6 runs transactionally; injected failure leaves no partial table or migration record and a later startup can retry. Reopen preserves organization rows and a single V6 record. Rollback is non-destructive: an older compatible binary ignores the additive V6 tables rather than deleting them or marking the schema down.

Confirmed Clear All deletes `smart_collections`, `history_tags`, `tags`, and `clipboard_history` in one transaction before existing best-effort file cleanup. A database failure rolls back all organization and History rows. Ordinary retention/count/storage cleanup ignores Tags, deletes eligible History and cascading associations, and keeps unused reusable Tags.

## Planned Tables

Later OpenSpec changes will add or activate:

- `blocked_apps`
- `app_settings`

The Pinned Slots schema and asset boundary include conservative orphan
reconciliation and independent promoted-asset storage statistics. They do not
yet imply completed slot UI, copy/paste, or shortcuts.
