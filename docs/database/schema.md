# Database Schema

## Current State

The app initializes a SQLite database file at:

```text
~/Library/Application Support/MacPasteHistory/clipboard.db
```

The database is migrated on startup by `MigrationManager`.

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

## Planned Tables

Later OpenSpec changes will add or activate:

- `blocked_apps`
- `app_settings`

The Pinned Slots schema and asset boundary include conservative orphan
reconciliation and independent promoted-asset storage statistics. They do not
yet imply completed slot UI, copy/paste, or shortcuts.
