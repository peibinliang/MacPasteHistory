# Database Schema

`clipboard.db` is local SQLite storage. Migration V3 extends `clipboard_history` with searchable/classification metadata, capture and usage counters, OCR data, and derived-record lineage. Migration V4 adds `ai_token_usage` for provider-reported accounting metadata. Append-only migration V5 adds `pinned_slots` for internal stable-snapshot persistence.

| Group | Columns |
|---|---|
| Search/classification | `searchable_text`, `detected_type`, `user_override_type`, confidence, version and timestamp |
| Capture/usage | first/last capture, capture count, reuse/paste counts and timestamps |
| OCR | status, text, update timestamp and stable error code |
| Derived | origin ID, action ID/summary, source preview/hash and derived timestamp |

`derived_from_history_id` is a self-reference with `ON DELETE SET NULL`; its action summary remains after the origin is deleted. Capture events are separate rows that can be aggregated for display. The content hash deduplicates normalized values but is not encryption; the SQLite database and app-managed image files remain unencrypted at application level.

`ai_token_usage` stores a unique provider request ID, provider/model identifiers, non-negative input/output/total token counts, optional cached-input tokens, and insertion time. Model/time indexes support settings summaries. It deliberately has no history reference and stores no prompt, source text, response text, or API key. Clear All Data deletes these rows; the separately managed local AI credential file requires explicit removal.

## Pinned Slots V5

`pinned_slots.slot_number` is the primary key and is constrained to 1–9. Empty
slots have no database row; the repository projects absent rows into a stable
nine-slot logical result. `snapshot_kind` accepts `text`, `customText`, or
`image`. Text snapshots store their own content. Image snapshots store paths and
metadata for copies under the separate `PinnedSlots` Application Support root;
image blobs are not stored in SQLite. `source_kind` and `source_history_id` are
provenance only and intentionally have no foreign-key ownership, so ordinary
History deletion does not delete or invalidate the snapshot.

The positive `revision` column is the compare-and-swap token. Assignment runs in
a transaction and requires either an absent row or the current revision; stale
and unapproved replacement attempts preserve the old row. Reuse/paste counters
and their timestamps are present for later consumer integration, but this P0
slice does not claim that UI, copy/paste, or shortcuts are complete.

Slot-owned image files use UUID directories under `PinnedSlots/assets`, with
temporary copies under `PinnedSlots/staging` and deletion quarantine under
`PinnedSlots/trash`. Canonical-root and symlink checks bound source reads and
managed deletion. Image assignment removes staged/promoted files on failure and
deletes a superseded asset only after its new row commits; clear restores a
quarantined asset when the database delete rolls back. Conservative orphan
reconciliation and independent promoted-asset storage accounting are included;
UI and reuse commands remain pending.

## Image storage reconciliation

Image rows retain absolute original and thumbnail paths for compatibility. Startup reconciliation treats those database values as untrusted: both paths must resolve inside their canonical managed roots before any repair is planned. Missing and corrupted originals, ordinary orphan files, symlinks, and paths with uncertain ownership are retained and summarized. A valid referenced original may regenerate only its missing managed thumbnail. The dedicated `temporary` directory uses the `mph-image-*.tmp` ownership contract; only unreferenced regular files older than 24 hours may be deleted. Reconciliation does not change schema or migration history.

V1.0.3 retains SQLite's default `DELETE` journal mode with a 1,000 ms busy timeout and `BEGIN IMMEDIATE` write ownership. A deterministic matrix proved committed-snapshot search reads during an open capture write, bounded competing-writer failure, rollback, reopen, and clean sidecar shutdown. The same WAL experiment passed data-correctness and busy bounds but retained `-wal` and `-shm` sidecars after the tested close/reopen lifecycle, so WAL and checkpoint policy were not enabled. Existing V1–V4 migrations remain immutable, and V5 is append-only. New application-written timestamps use fixed-width fractional seconds while the reader accepts both fractional and legacy second-only values.
