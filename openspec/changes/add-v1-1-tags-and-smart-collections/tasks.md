## 1. Dependency And Baseline Guardrails

- [x] 1.1 Confirm `add-v1-1-pinned-slots` has landed migration V5 on `release/v1.1`, record the V1–V5 schema baseline, and reserve this change exclusively for immutable additive migration V6.
- [x] 1.2 Inventory the existing structured-search parser, immediate loaded-item filter, database candidate provider, generation ownership, History hydration, cleanup, Clear All Data, localization, and repository transaction boundaries without changing production behavior.
- [ ] 1.3 Run the current file-reference validation, focused search/database tests, complete test suite, Debug build, and privacy-log scan; record baseline failures separately from this change.
- [ ] 1.4 Prepare fresh, V1.0.5 V4, and Pinned Slots V5 database fixtures plus Unicode Tag/Collection fixtures covering composed/decomposed, compatibility, non-ASCII case, whitespace, Emoji, control characters, and length boundaries.

## 2. TDD RED Checkpoint

- [x] 2.1 Add failing unit tests for one shared Unicode identity normalizer covering trimmed canonical display values, locale-independent compatibility/case-folded keys, user-perceived character limits, control-character rejection, and empty-key rejection.
- [x] 2.2 Add failing migration and repository tests for the exact V6 tables, indexes, constraints, foreign-key direction, V4/V5 upgrades, retry after transactional failure, reopen behavior, Tag reuse, association uniqueness/limit, and concurrent duplicate mutations.
- [x] 2.3 Add failing parser and search-contract tests for quoted/escaped `tag:` values, repeated normalized-key deduplication with AND semantics, suggestions, malformed tokens, and identical immediate/database results across Unicode fixtures.
- [x] 2.4 Add failing Tag-revision tests proving stale loaded snapshots are suppressed, association/rename/delete mutations re-execute active searches, and superseded asynchronous responses cannot replace newer Tag state.
- [x] 2.5 Add failing Smart Collection tests for normalized unique names, definition bounds, the 100-item limit, original-query preservation, strict parser validation, query-version rejection, deterministic reorder, dynamic membership, deleted Tags, and provider-error fail-closed behavior.
- [x] 2.6 Add failing lifecycle tests proving Tag/association/Collection deletion never deletes History payloads, ordinary retention/count cleanup ignores Tag protection, History deletion cascades associations only, and confirmed Clear All Data removes all organization data atomically.
- [ ] 2.7 Run the new focused tests and verify every intended failure is caused by missing V1.1 behavior rather than broken fixtures; commit the tests and fixtures as the required TDD RED checkpoint before editing production implementation.

## 3. Shared Unicode Identity

- [x] 3.1 Implement one application-level Unicode identity normalizer that trims Unicode whitespace/newlines, rejects control characters, canonically composes display text, and creates a stable compatibility-normalized locale-independent case-folded key.
- [x] 3.2 Add bounded validation APIs for Tag names (1–32 user-perceived characters), Collection names (1–64), and Collection queries (1–512), with typed errors that never contain clipboard payloads or full saved queries.
- [x] 3.3 Make models, repositories, parser bindings, immediate matching, and suggestions consume the shared normalizer; remove any proposed SQLite `NOCASE`, locale-sensitive lowercase, or duplicate normalization path.
- [x] 3.4 Run the Unicode normalizer and validation test matrix on English, Simplified Chinese, Traditional Chinese, composed/decomposed accents, compatibility forms, non-ASCII case pairs, whitespace, and Emoji.

## 4. Additive V6 Persistence

- [x] 4.1 Add immutable transactional migration V6 creating `tags`, `history_tags`, and `smart_collections` with the frozen columns, checks, unique keys, foreign keys, and only the non-redundant indexes specified by the design.
- [x] 4.2 Verify `PRAGMA foreign_key_list` and index metadata prove cascades run from association rows to History/Tag parents only and cannot delete a History row through Tag ownership.
- [x] 4.3 Implement Tag models and repository reads/create-or-reuse/rename/delete operations with application-generated normalized keys, preflight bounds, typed constraint errors, and race-safe transaction handling.
- [x] 4.4 Implement atomic History-Tag attach/detach operations, enforce at most 20 distinct Tags per History record inside the write transaction, and return the affected hydrated History snapshot.
- [x] 4.5 Implement Smart Collection models and repository create/read/edit/delete operations with normalized name uniqueness, original query plus `query_version = 1`, the 100-item bound, and payload-free rows.
- [x] 4.6 Implement append, reorder, and delete compaction with `BEGIN IMMEDIATE`, a collision-safe temporary ordering phase, and final contiguous zero-based unique `sort_order` values.
- [ ] 4.7 Verify fresh, V4-to-V6, and V5-to-V6 databases converge on the same schema/data behavior; verify a failed migration leaves no partial tables or migration record and an older compatible binary can ignore V6 without destructive downgrade.

## 5. Tag Hydration And Mutation Freshness

- [x] 5.1 Extend History repository reads to hydrate each loaded text or image item with deterministic Tag display names and normalized keys without introducing per-row query amplification.
- [x] 5.2 Add a process-local monotonic Tag-association revision owned by the repository boundary and advance it for attach, detach, rename, and Tag deletion mutations.
- [x] 5.3 Update loaded History snapshots atomically from Tag mutation results, invalidate the active search generation, and re-execute any active Tag-aware query.
- [x] 5.4 Suppress speculative immediate Tag-filtered results whenever a loaded snapshot revision is older than the repository revision while preserving current behavior for searches without Tag conditions.
- [x] 5.5 Verify overlapping Tag mutations, History loading, pagination, and search responses preserve latest-generation ownership and never expose duplicate or stale visible Tags.

## 6. Tag-Aware Structured Search

- [x] 6.1 Extend the single public `SearchQueryParser` with known `tag:` conditions using existing quoted/escaped value rules; retain repeated Tags, deduplicate them by normalized key, and combine distinct Tags with AND semantics.
- [x] 6.2 Emit removable localized parse issues for blank, oversized, malformed, control-character, or unterminated Tag values without converting the invalid condition into a keyword or match-all predicate.
- [x] 6.3 Add Tag suggestions sourced from persisted display names and insert correctly quoted/escaped public `tag:` syntax without exposing raw SQL or future FTS syntax.
- [x] 6.4 Implement immediate loaded-item Tag filtering from revision-current normalized snapshots and combine it with keywords, app/type/date/favorite filters using the existing filter-merger semantics.
- [x] 6.5 Implement database Tag filtering with normalized bound parameters and one existence predicate per distinct requested Tag (or an equivalent grouped distinct-count plan), never interpolating user input into SQL.
- [x] 6.6 Run one shared fixture matrix through parser, immediate filtering, and database candidate filtering to prove identical Unicode identity, repeated-Tag AND semantics, malformed-query safety, pagination, and mixed-filter results.

## 7. Tag Management Experience

- [x] 7.1 Add reusable Tag management and assignment actions for both text and image History rows/details, including create-or-reuse, attach, detach, rename, and confirmed delete flows.
- [x] 7.2 Present current Tags in deterministic accessible form, update affected rows immediately after successful mutations, and preserve History payload/selection state on rejected or failed operations.
- [x] 7.3 Surface localized guidance for invalid names, equivalent-name reuse, the 20-Tag limit, uniqueness conflicts, deleted History races, and retryable repository failures without logging user-entered content.
- [ ] 7.4 Add accessibility labels, keyboard navigation, focus restoration, VoiceOver-readable Tag state, and light/dark/compact-layout verification for all new Tag controls.

## 8. Smart Collection Execution And UI

- [x] 8.1 Add create/edit UI that validates normalized name bounds, query bounds, Collection count, and zero parser issues before opening a repository write transaction while preserving the user's original query text.
- [x] 8.2 Add ordered Collection navigation plus keyboard-accessible reorder and confirmed delete actions; verify order survives relaunch and deleting a definition does not mutate History or Tags.
- [x] 8.3 Execute a Collection through the same public parser, filter merger, database candidate provider, and ranker every time it opens or refreshes; do not store membership rows, History IDs, or payload copies.
- [x] 8.4 Implement strict fail-closed presentation for malformed persisted queries, unsupported `query_version`, and candidate-provider failures: publish no History, preserve the stored definition, and offer localized edit or retry guidance.
- [x] 8.5 Verify newly matching History appears dynamically, no-longer-matching/deleted History disappears, a deleted referenced Tag yields zero matches, and Collection execution never falls back to an unfiltered list.
- [x] 8.6 Verify Collection query execution remains compatible with current search generations and with the public Tag-filter contract required by the later V7 FTS5 change.

## 9. Cleanup, Privacy, And Recovery

- [x] 9.1 Keep ordinary retention, count, and storage cleanup based on existing History/favorite policies so Tags never protect History; verify deleted History associations cascade while reusable unused Tags remain.
- [x] 9.2 Extend confirmed Clear All Data to delete Collections, associations, Tags, and History in one database transaction before existing image/payload file cleanup proceeds.
- [x] 9.3 Add failure-injection coverage proving database rollback preserves all organization and History rows when Clear All Data cannot complete, and existing payload-file recovery behavior remains retryable.
- [x] 9.4 Run static and runtime privacy checks proving Tag/Collection names, saved queries, normalized keys, and clipboard payloads are not written to public logs, analytics, crash breadcrumbs, or external storage.
- [x] 9.5 Verify all organization metadata stays within the app's local Application Support database and that no new network, Keychain, Accessibility, or automation permission is introduced.

## 10. Documentation And Localization

- [x] 10.1 Add English, Simplified Chinese, and Traditional Chinese strings for Tag/Collection controls, bounds, parser issues, fail-closed states, confirmations, empty states, accessibility labels, and retry guidance; run missing-key and placeholder consistency checks.
- [x] 10.2 Update the Chinese and English README, User Guide, feature list, CHANGELOG, and V1.1 release notes with Tag assignment, `tag:` quoting/AND semantics, dynamic Collections, bounds, and deleted-Tag behavior.
- [x] 10.3 Update architecture, database/migration, search, cleanup, development-log, and rollback documentation with Unicode normalization, V6 ownership/cascades, revision freshness, Collection ordering, and the V7 consumer contract.
- [x] 10.4 Update privacy and data-clear documentation to state that Tags/Collections are local metadata, Tags do not protect History from cleanup, and confirmed Clear All Data removes organization data.

## 11. GREEN Verification And Independent Review

- [ ] 11.1 Run the focused Unicode, V6 migration, repository, parser, dual-path search, Tag revision, Smart Collection, cleanup, and localization tests until the complete RED matrix is GREEN; commit the production implementation as the required TDD GREEN checkpoint.
- [ ] 11.2 Run Xcode file-reference validation, `git diff --check`, Debug and Release builds, the complete unit/integration test suite with relevant new-code coverage of at least 80%, migration fixture upgrades, and the privacy/log scans.
- [ ] 11.3 Execute manual macOS QA for text/image Tag assignment, Unicode-equivalent reuse, 20-Tag rejection, `tag:` search/suggestions, active-search mutation, Collection create/edit/reorder/delete/relaunch, dynamic membership, fail-closed errors, cleanup, and Clear All Data.
- [x] 11.4 Have an independent QA subagent verify acceptance evidence and an independent reviewer subagent audit Unicode correctness, SQL safety, migration immutability/cascade direction, transaction races, search consistency, fail-closed behavior, privacy, accessibility, and documentation.
- [x] 11.5 Fix every blocking review finding, add regression tests before each fix, rerun affected and full verification, and obtain clean follow-up QA and reviewer sign-off.
- [ ] 11.6 Validate `add-v1-1-tags-and-smart-collections` with OpenSpec strict mode, confirm every checkbox and Definition of Done gate has evidence, and hand the public Tag parser/filter contract to `add-v1-1-fts5-search-v2` without reinterpreting saved queries.
