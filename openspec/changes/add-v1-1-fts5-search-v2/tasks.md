## 1. Dependency And Baseline

- [x] 1.1 Confirm migration V6 and the accepted `tag:` parser/filter contract from `add-v1-1-tags-and-smart-collections` are present, then record V7 as the next append-only SQLite migration without changing the released `DELETE` journal policy.
- [x] 1.2 Run strict OpenSpec validation and capture the current search architecture, 500-candidate `LIKE` ceiling, structured-filter SQL, matcher/ranker ownership, cancellation boundary, and all canonical `searchable_text` mutation entrypoints in implementation notes.
- [ ] 1.3 Add deterministic pre-V7 database fixtures covering old records beyond position 500, Latin and case variants, Chinese, mixed scripts, Emoji, OCR text, derived records, tags, empty/`NULL` searchable text, and every supported structured filter.
- [x] 1.4 Add characterization tests proving the existing parser, `SearchTextMatcher`, `SearchRanker`, immediate loaded-item filtering, cancellation, and latest-generation publication semantics before changing recall.

## 2. TDD RED Checkpoint

- [ ] 2.1 Add failing V7 tests for FTS5/trigram capability probing, external-content schema and three triggers, transactional backfill, integrity/coverage verification, schema-version advancement, and complete rollback on every migration-stage failure.
- [x] 2.2 Add failing search tests for quoted literal `MATCH` encoding, embedded quotes and FTS metacharacters, bound parameters, old-record recall beyond 500, and rejection of raw user-controlled FTS syntax.
- [x] 2.3 Add failing tests for application, content-type, favorite, date, and relational V6 tag filter intersections, including `tag:<name>` values that resemble SQL or FTS syntax.
- [x] 2.4 Add failing compatibility tests for one- and two-tokenizer-character terms, Chinese, mixed-script boundaries, Emoji, normalization edge cases, fuzzy-only candidates, bounded fallback behavior, union deduplication, and final matcher/ranker equivalence.
- [x] 2.5 Add failing lifecycle tests for capture insert, deduplicated searchable-text refresh, OCR update, derived-record creation, irrelevant-column update, individual delete, retention cleanup, clear-all, failed mutation rollback, and `NULL`/empty replacements.
- [x] 2.6 Add failing health/recovery tests for missing, stale, extra, and corrupt FTS state; idempotent rebuild; failed/cancelled rebuild rollback; base-history preservation; and non-sensitive recoverable errors.
- [x] 2.7 Run the focused new tests to prove the intended RED failures are caused by missing Search V2 behavior rather than fixture, compile, or infrastructure defects, then commit the test-only RED checkpoint before editing production code.

## 3. V7 Schema And Migration

- [x] 3.1 Implement a testable capability/readiness probe that verifies FTS5 and the selected trigram tokenizer before V7 mutation and, for recorded V7, verifies the canonical external-content table plus exact three-trigger schema; unsupported or stale installed state returns a recoverable unavailable capability without automatic repair or History mutation.
- [x] 3.2 Implement migration V7 with `clipboard_history_fts` as a trigram external-content table whose authoritative source is `clipboard_history.searchable_text` and whose row identity maps to the base history ID.
- [x] 3.3 Add `AFTER INSERT`, `AFTER DELETE`, and `AFTER UPDATE OF searchable_text` triggers using the required external-content delete protocol so base and index mutations share the caller transaction.
- [x] 3.4 Backfill pre-V7 rows with the FTS5 external-content rebuild command, verify FTS integrity plus deterministic base/index coverage, and advance `user_version` only after every check succeeds.
- [ ] 3.5 Prove with migration fault injection that capability, DDL, trigger, rebuild, and verification failures roll back atomically, retain the prior schema version, and never delete or rewrite base history.
- [ ] 3.6 Verify fresh-database creation and upgrades from every supported prior schema version reach identical V7 schema, trigger, row-coverage, journal-mode, and history-content states.

## 4. Safe Indexed Recall

- [x] 4.1 Implement a separately testable tokenizer/query analyzer that classifies normalized literal terms as FTS-complete or compatibility-required without treating unsupported input as permission for an unbounded scan.
- [x] 4.2 Implement the private literal `MATCH` encoder so parsed non-empty keyword terms become quoted phrases, embedded quotes are doubled, operands are internally joined with `AND`, and the final expression is always passed as a bound value.
- [x] 4.3 Replace the fixed 500-row keyword recall path with an FTS-to-history join for FTS-compatible terms while leaving user input, tags, and all structured filter values outside raw SQL and raw FTS syntax.
- [x] 4.4 Apply application, content-type, favorite, date, and V6 relational tag predicates authoritatively to indexed recall, including multiple simultaneous filters and empty-result intersections.
- [ ] 4.5 Stream or page common indexed candidate sets with cancellation checks and bounded memory, without restoring a silent age/count ceiling that can hide valid literal matches.
- [x] 4.6 Route indexed candidates through the unchanged public `SearchTextMatcher` and `SearchRanker`, and prove FTS score never changes visible product ordering.
- [ ] 4.7 Map parser, prepare, bind, and FTS execution failures to existing safe search errors while logging only categories and counts, never queries, generated `MATCH`, clipboard content, tags, or index payloads.

## 5. Compatibility Recall And Result Ownership

- [x] 5.1 Implement the bounded newest-first compatibility query under the same structured filters for short, Unicode-uncertain, Emoji, mixed-script, normalization, fuzzy-only, and unavailable/stale-V7 cases; cap the relational set at 500 and page only within that fixed set without duplicates.
- [x] 5.2 Union indexed and compatibility candidate IDs, deduplicate by history ID, fetch canonical candidates consistently, and preserve the existing matcher and final ranking semantics.
- [x] 5.3 Add explicit bounds and tests showing compatibility recall never degrades to an unbounded full-table scan, including high-frequency terms at the 100k fixture size.
- [x] 5.4 Preserve immediate filtering of compatible loaded items while database recall runs, and keep `SearchCoordinator` generation as the sole authority allowed to publish database results.
- [x] 5.5 Check cancellation before database work, between indexed and fallback phases, between streamed batches, and before ranking/publication; prove a dependency that ignores cancellation still cannot publish a stale generation.
- [x] 5.6 Run focused recall tests proving complete FTS-compatible literal recall beyond the former 500-row window and documented bounded compatibility behavior for every supported script/query class.

## 6. Mutation Lifecycle And Recovery

- [x] 6.1 Verify trigger-driven synchronization for capture inserts, deduplicated content refreshes, OCR completion, derived-record inserts, and updates that do not change `searchable_text`, with no repository-level dual-write path.
- [x] 6.2 Verify individual deletion, retention/count cleanup, clear-history, and Clear All Data remove corresponding FTS entries while unrelated history and V6 tag behavior remain correct.
- [x] 6.3 Verify failed and explicitly rolled-back base mutations also roll back trigger changes and leave index integrity and base/index coverage unchanged.
- [x] 6.4 Implement an off-main-actor index health service that detects missing, stale, extra, and corrupt derived state without mutating or exposing base history during diagnosis.
- [x] 6.5 Implement an explicit exclusive-owner transactional rebuild from `clipboard_history`, serialize it with app-owned History mutations through one shared persistence-maintenance coordinator, synchronously defer arriving History writes until repair finishes, re-run integrity and coverage checks before commit, and publish success only after the rebuilt state is durable.
- [x] 6.6 Prove rebuild is idempotent and that failure or cancellation retains base history and the last committed database state; keep launch/diagnosis free of automatic rebuild and document explicit forward-only repair instead of editing deployed V7.

## 7. GREEN Checkpoint And Focused Verification

- [x] 7.1 Run all V7 migration, safe-query, indexed recall, structured-filter, compatibility, mutation, integrity, rebuild, cancellation, and ranking tests until the complete focused suite is GREEN.
- [x] 7.2 Review production changes for main-actor database work, accidental WAL enablement, unbounded fallback, raw SQL/FTS interpolation, sensitive logging, destructive migration behavior, and unrelated refactors.
- [ ] 7.3 Commit the GREEN implementation checkpoint only after the same focused tests used for the RED checkpoint pass and the test-to-requirement traceability matrix is complete.

## 8. Scale And Performance Gates

- [x] 8.1 Build fixed-seed 10k, 50k, and 100k fixtures with old and recent matches, high/low-frequency Latin, Chinese, mixed scripts, Emoji, short terms, OCR, derived content, V6 tags, deletes, and controlled index corruption.
- [ ] 8.2 At each dataset tier, verify exact expected ID membership and SearchRanker ordering for indexed literals, every structured-filter intersection, compatibility queries, cancellation, migration/backfill, and rebuild.
- [x] 8.3 After warm-up outside the main actor, measure end-to-end selective/common-query p95 latency and block release unless it is at most 100 ms for 10k, 250 ms for 50k, and 500 ms for 100k rows.
- [x] 8.4 Record hardware, OS, SQLite capabilities, command, fixture seed, sample count, `DELETE` journal confirmation, latency distribution, rebuild/backfill duration, and peak memory so results are reproducible.
- [ ] 8.5 Fail the release gate for any missed ID, unexpected ordering, stale publication, integrity failure, main-thread work, unbounded fallback, memory regression, or exceeded tier budget, and record any requested gate exception in the pending-decision list before proceeding.

## 9. Integration, Documentation, QA, And Review

- [x] 9.1 Integrate Search V2 with V5 Pinned Slots, V6 Tags and Smart Collections, and Application Rules, then prove ordinary and saved structured queries return equivalent results before and after indexed recall is enabled.
- [ ] 9.2 Update database, search architecture, migration/recovery, privacy, user-guide, changelog, README, and release-smoke documentation in Simplified Chinese, Traditional Chinese, and English where user-facing behavior appears.
- [ ] 9.3 Regenerate the Xcode project, validate every file reference, run strict OpenSpec validation, and run the complete XCTest suite plus Debug and Release builds on the supported macOS destinations.
- [x] 9.4 Run privacy usage-description and log-safety scans, inspect the full diff for clipboard text, queries, generated `MATCH`, tag values, index payloads, secrets, accidental dependencies, WAL changes, and unrelated edits, and verify no sensitive data is emitted.
- [ ] 9.5 Perform manual QA for old-record recall, all structured-filter combinations, short/Chinese/mixed-script/Emoji/fuzzy queries, rapid query replacement, OCR/derived updates, deletes/cleanup/clear-all, upgrade, detected corruption, rebuild success/failure, and unsupported-capability recovery.
- [x] 9.6 Obtain an independent subagent correctness, migration-safety, privacy, performance, and test-coverage review; resolve every blocking finding and rerun affected focused, full-suite, strict-validation, build, privacy, and scale gates.
- [ ] 9.7 Record final cross-change integration evidence and any unresolved human-decision items; enable Search V2 for the V1.1 release candidate only when all correctness, integrity, cancellation, memory, latency, localization, documentation, and review gates pass.
