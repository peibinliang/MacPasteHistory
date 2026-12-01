## Context

Search currently builds `LIKE '%term%'` predicates over canonical `searchable_text`, orders a maximum of 500 candidates, and then delegates matching and final order to Swift. That protects responsiveness but loses older matches. The database already updates canonical search text for OCR and derived records, and `SearchCoordinator` plus the ViewModel own cancellation and latest-generation publication. V1.1 also introduces relational Tags and `tag:` parsing; this design consumes that public parser contract without making Tags part of FTS syntax.

## Goals / Non-Goals

**Goals:**

- Remove the fixed recent-row recall gap for ordinary literal substrings.
- Preserve current structured filters, Unicode compatibility, Swift matching/ranking, cancellation, and generation ownership.
- Make the index a transactionally maintained, rebuildable derivative of `clipboard_history`.
- Prove correctness and responsiveness at 10k, 50k, and 100k rows while retaining the released `DELETE` journal policy.

**Non-Goals:**

- A public FTS query language, FTS ranking in the UI, semantic/vector search, or changing SearchRanker behavior.
- Storing Tags in the FTS document, replacing relational tag filtering, enabling WAL, or adding a network service.
- Destructively rewriting history during migration or treating an FTS index as authoritative user data.

## Decisions

### 1. Migration V7 creates one trigram external-content table

V7 adds `clipboard_history_fts` with `content='clipboard_history'`, `content_rowid='id'`, one unindexed row identity supplied by FTS, and one indexed canonical `searchable_text` column using the FTS5 `trigram` tokenizer. The base table remains the source of truth; source application, type, favorite, dates, and Tags stay relational so their existing indexes and exact semantics remain authoritative.

Before schema mutation, migration verifies that the bundled SQLite supports FTS5 and the selected trigram tokenizer. V7 is append-only and runs in one transaction: create virtual table, create triggers, invoke the external-content `rebuild`, run FTS integrity verification plus base/index row-coverage checks, then advance `user_version`. A failure rolls back the entire V7 transaction and leaves pre-V7 history and version intact.

A recorded V7 migration is not sufficient readiness evidence on a later launch. Migration re-probes the current runtime and compares the installed external-content table plus the exact three trigger definitions with the canonical V7 SQL. Missing, stale, or additional FTS trigger state, a changed table definition, or unavailable runtime capability reports Search V2 as unavailable without rewriting the deployed schema or History. This readiness check does not automatically diagnose or rebuild the index; repair remains an explicit operation.

### 2. Bound a generated literal MATCH expression

Only keyword terms emitted by the existing safe structured-query parser reach the FTS adapter. Each normalized non-empty term is encoded as a quoted FTS phrase, embedded quotes are doubled, terms are joined with an internally generated `AND`, and the resulting expression is passed as a bound value. User input is never concatenated into SQL and cannot select FTS columns, operators, prefixes, proximity rules, or auxiliary commands. `app:`, `type:`, `fav:`, date filters, and `tag:` remain bound relational predicates.

The adapter treats syntax/prepare failures as safe search failures and emits only error categories and counts; it never logs the query, clipboard text, generated MATCH expression, or index payload.

### 3. Use indexed recall plus an explicit compatibility union

Trigram recall is the complete path only when tokenizer analysis proves every normalized literal term can form stable trigrams. Those candidates are joined back to `clipboard_history`, constrained by all structured filters, and are not truncated by the old 500-row ceiling. The existing `SearchTextMatcher` rejects false positives and `SearchRanker` owns final order, so FTS score is not product behavior.

Terms shorter than three tokenizer characters and cases whose normalization or grapheme behavior is not proven complete—including Emoji, short Chinese terms, mixed-script boundaries, and fuzzy-only matches—activate the existing bounded, newest-first compatibility query under the same structured filters. The same fallback is used when startup readiness marks Search V2 unavailable. It materializes at most the newest 500 relational candidates, then pages only within that fixed bounded set by exact `(last_captured_at, id)` cursor identity; paging cannot expand the fallback beyond 500 or repeat a candidate. Indexed and fallback IDs are unioned and deduplicated before Swift matching/ranking. This deliberately preserves the prior bounded semantics for matches that cannot be indexed completely while removing the cap for proven literal substring recall. The analyzer and fallback policy are separately testable; unsupported or stale-V7 input never degrades into an unbounded full-table scan.

### 4. Synchronize through three trigger classes

V7 installs `AFTER INSERT`, `AFTER DELETE`, and `AFTER UPDATE OF searchable_text` triggers on `clipboard_history`, using the FTS5 external-content delete command for old values. Trigger execution shares the caller's transaction, so rollback restores base and index state together.

This covers normal capture inserts, deduplicated content refreshes that change canonical text, OCR completion updates, derived-record inserts, individual deletion, retention cleanup, and clear-all. Tests also exercise updates that do not change searchable text, replacement values including `NULL`/empty text, cascaded cleanup, and all repository entrypoints so no manual dual-write path can drift.

### 5. Treat rebuild as safe derived-state recovery

An index health service performs FTS5 integrity verification and deterministic coverage checks against the base row IDs/content expected to be indexed. Diagnosis is read-only and must not delete or rewrite base history. Missing, extra, stale, or corrupt derived state is reported as recoverable; neither launch nor diagnosis starts a rebuild automatically. Only an explicit rebuild request enters repair.

The application injects one shared persistence-maintenance coordinator into its History repository and health service. Every app-owned `clipboard_history` mutation acquires the coordinator's capture-persistence ownership, while explicit rebuild acquires exclusive maintenance ownership before opening its repair connection and transaction. Ownership is implemented as a synchronous in-process lock: a History write that arrives during rebuild waits locally until rebuild commits or rolls back, then executes once. The rebuild invokes the external-content rebuild command, rechecks integrity and coverage, and publishes success only after commit. This serialization avoids a competing writer exhausting SQLite's busy timeout while preserving trigger-driven transaction ownership; it is not a background queue, automatic retry, or automatic rebuild policy.

Failed or cancelled rebuilds roll back, retain the prior database/history, and return a non-sensitive recoverable error. Rebuild is idempotent. If V7 application code is rolled back, older code can continue reading the unchanged base schema; the extra derived table/triggers contain no irreplaceable data. A future forward migration, rather than editing V7, is required for any deployed schema correction.

### 6. Preserve concurrency and result ownership

The database remains in the already verified `DELETE` journal mode with its current busy timeout and repository transaction ownership. Search and diagnosis execute on the existing database/search isolation boundary, never the main actor. Explicit repair may synchronously defer app-owned History persistence on its calling threads through the shared maintenance coordinator; it does not run implicitly during startup. The ViewModel still retains and cancels its current task, while `SearchCoordinator` generation remains the sole authority allowed to publish results. Cancellation checks occur before database work, between indexed/fallback phases, and before ranking/publication; dependencies that ignore cancellation still cannot commit a stale generation.

### 7. Gate release with a deterministic scale matrix

Fixed-seed fixtures at 10k, 50k, and 100k rows include old matches, high/low-frequency Latin, Chinese, mixed scripts, Emoji, one- and two-character terms, OCR text, derived content, Tags, deletes, and controlled corruption. Each tier verifies exact expected ID membership, structured-filter intersections, ranking equivalence, cancellation, migration/backfill, rebuild, and bounded memory on the release test machine.

The initial approved p95 end-to-end search budgets are 100 ms at 10k, 250 ms at 50k, and 500 ms at 100k for the selective/common-query fixture set, measured after warm-up outside the main actor. Rebuild/backfill duration and peak memory are recorded separately rather than hidden in query latency. Any missed ID, stale publication, integrity failure, main-thread work, unbounded fallback, or exceeded tier budget blocks release; hardware and command details accompany results so later changes remain comparable.

## Risks / Trade-offs

- [Trigram behavior varies with SQLite build or Unicode shape] → Probe capability before V7, classify uncertain queries into fallback, and keep matcher-based correctness fixtures for every script class.
- [External-content triggers can drift if a mutation path bypasses them] → Use database triggers rather than repository dual writes, test every mutation path, and provide coverage/integrity checks plus rebuild.
- [Common terms can return many indexed IDs] → Stream/page database reads where implementation permits, cancel between batches, measure controlled common-query fixtures, and do not reintroduce a silent 500-row correctness cap.
- [Fallback cannot be both universal and unbounded at 100k] → Preserve its documented bounded compatibility semantics, keep structured filters ahead of it, and track any product request for complete fuzzy/short-term recall separately.
- [Migration failure could prevent startup] → Apply all V7 work transactionally, retain the old schema version on failure, surface a recoverable diagnostic, and never reset history.
- [Tag work may land in a different order] → Depend only on the public parsed tag filter contract; build the relational tag join conditionally from the accepted Tags schema and keep FTS independent.

## Migration Plan

1. Add characterization tests for existing matching, ranking, filters, cancellation, and latest-generation publication.
2. Add V7 capability probing, external-content schema/triggers, pre-V7 fixtures, transactional backfill, and rollback tests.
3. Add literal MATCH encoding tests, indexed recall, structured joins including Tags, and compatibility-union tests.
4. Cover insert/update/delete, dedupe refresh, OCR, derived content, cleanup/clear, failed mutations, integrity detection, and idempotent rebuild.
5. Run the 10k/50k/100k correctness/performance matrix under `DELETE` journal mode and record reproducible evidence.
6. Update database/search/privacy documentation and release smoke coverage; enable Search V2 only after all gates and independent review pass.

Rollback before release disables Search V2 and reverts application code while preserving the base table; the unused V7 derivative is harmless. After release, repair is forward-only: rebuild derived state or ship a new append-only migration, never edit V7 or delete user history.

## Resolved Boundaries

- The V1.1 migration allocation is frozen as V5 Pinned Slots, V6 Tags and Smart Collections, and V7 FTS5 Search V2; implementation must not renumber or edit an earlier migration.
- Complete short-term or semantic fuzzy recall is outside this change. Any future request for it requires a separate indexing/product decision because an unbounded compatibility scan would violate this release's scale gate.
