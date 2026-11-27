# History Experience

## Background

This document covers the implemented text/image browsing and structured-search lifecycle, including the V1.1 public Tag query contract. Tags and Smart Collections are local organization metadata. Text and image History rows/details open the shared Tag-management flow, and the main-panel Collection bar supports create, open, edit, reorder, and confirmed deletion.

## User Flow

1. `ClipboardHistoryViewModel` loads the first page asynchronously through `DatabaseHistoryListSnapshotLoader` (falling back to `ClipboardHistoryRepository` when injected directly in unit tests) while reusing a single panel ViewModel instance across overlay invocations.
2. Search text, favorites-only state, content type, and structured conditions are parsed and merged into one request. `tag:` uses the shared Unicode identity contract.
3. `MainPanelView` and `HistoryTimelineView` render chronological `LazyVStack` sections with bounded preview text, downsampled `PreviewImageCache` thumbnails, cached source-application icons, and row actions.
4. Selecting the detail button opens `HistoryDetailView` with full text or downsampled preview image and available metadata.
5. Scrolling to the last row of the final timeline section calls `loadMoreIfNeeded(currentItem:)` to request the next page; closing the panel suppresses background reloads and trims loaded items back to the first page.

## Overlay Presentation

The history surface is hosted in `HistoryPanelWindow`, a nonactivating `NSPanel` positioned at the top center of the screen containing the pointer. The panel uses a translucent rounded background and behaves like a temporary system overlay instead of a document window.

- `.canJoinAllSpaces` and `.fullScreenAuxiliary` allow it to appear over the current fullscreen Space.
- `.nonactivatingPanel` avoids activating the app as a normal window and prevents an unwanted Space switch.
- `.popUpMenu` keeps the panel above the fullscreen application while it is visible.
- Escape, double-click paste, clicking outside the panel, or selecting a paste target closes the overlay.
- Opening the detail Sheet temporarily transfers key-window status without dismissing the parent panel; outside-click dismissal is deferred until AppKit has attached the Sheet.
- The settings surface remains a standard titled window because it is a persistent editing workflow rather than a quick overlay.

## Modules

| Module | Responsibility |
| --- | --- |
| `HistoryQuery` | Carries keyword, favorite, content type, limit, and offset query inputs. |
| `SearchQueryParser` | Parses public structured syntax, including quoted/escaped repeated `tag:` conditions with normalized-key deduplication and AND semantics. |
| `SearchCoordinator` | Owns generation, immediate loaded-item filtering, debounced database candidates, ranking, and stale Tag snapshot suppression. |
| `HistoryTagRepository` | Owns bounded Tag mutation and the process-local monotonic association revision. |
| `SmartCollectionRepository` | Persists ordered saved-query definitions without membership or payload copies. |
| `HistoryDisplayFormatter` | Formats bounded previews and today/yesterday/exact timestamps. |
| `ClipboardHistoryRepository` | Applies search, favorite, type, and pagination filters with bound SQL parameters. |
| `ClipboardHistoryViewModel` | Owns filter state, favorite updates, refreshes, and incremental loading. |
| `MainPanelView` | Presents filters, rows, actions, and the detail sheet. |
| `HistoryPanelWindow` | Configures fullscreen-safe overlay behavior, active-screen positioning, and automatic dismissal. |

## Search V2 Recall

Migration V7 supplies an external-content FTS5 trigram index whose source of truth is `clipboard_history.searchable_text`. The application never forwards raw user text as FTS syntax: parsed non-empty terms are encoded as bound quoted literals, while application, type, favorite, date, and V6 Tag conditions remain bound relational predicates.

FTS5/trigram support is optional at startup rather than an all-or-nothing database gate. When the probe reports either capability unavailable, migration stops cleanly at V6, leaves History and capture writable, and exposes the unavailable capability to the search provider. Search continues through the existing bound relational/`LIKE` compatibility path with the same structured filters and a newest-first 500-candidate ceiling. No V7 table, trigger, or migration record is created, so a later capable launch can retry V7 normally.

For stable letter/digit literals of at least three characters, indexed recall removes the former newest-500 candidate ceiling. Short terms, Chinese or mixed-script boundaries, Emoji/symbols, normalization-sensitive input, and fuzzy-only matches preserve compatibility through a newest-first fallback capped at 500 candidates. Indexed and compatibility IDs are deduplicated before the unchanged matcher and ranker determine visible membership and ordering. Immediate loaded-item filtering remains visible during database work, and only the latest `SearchCoordinator` generation may publish.

The indexed provider now pages candidate hydration in batches of at most 2,000 with composite keyset cursors, using `(last_captured_at, id)` to avoid duplicates when many records share a timestamp. `SearchCoordinator` checks cancellation before and after each page and rejects stale generations before publication. Final ranking still receives the complete matched candidate set so Search V2 does not hide older valid matches or change visible ordering through partial top-N ranking. Compatibility recall remains separately capped at the newest 500 structured-filtered candidates. This preserves product ordering but is not strict O(page) memory; PD-014 tracks whether V1.1 should accept measured peak RSS or require a different result-pagination contract.

The final 2026-08-13 Release scale matrix uses fixed seed `21761844554519349`, 20 samples, SQLite `3.51.0`, local FTS5/trigram support, and `DELETE` journal mode. Search p95 latency passed at 10k/50k/100k rows: 7.146 ms, 40.872 ms, and 92.390 ms respectively, below the 100/250/500 ms gates. The complete environment, provider/ranker phases, every-tier correctness matrix, backfill, rebuild, peak RSS, and retained XCTest evidence is in [FTS5 Search V2 Scale Gate](../testing/fts5-search-v2-scale-gate.md); supported-macOS and manual QA gates are still tracked separately.

An off-main-actor health service diagnoses missing, stale, extra, and corrupt derived state by streaming a vocabulary comparison against a temporary trigram shadow index, and can rebuild the persistent index transactionally from base History. Failure or cancellation retains base History and the last committed index; summaries are payload-free.

## Behavior

- Long text previews are limited to three lines and a bounded character count.
- Today and yesterday records show a short friendly label; older records show an exact date and time.
- Favorite and unfavorite update `is_favorite` through the repository and refresh the current query.
- Favorites-only and content type filters are executed at query time so pagination stays consistent.
- Detail view shows full text, type, created time, text length, source app, and bundle id when available.
- Restore, delete, and favorite actions are available from both row and detail surfaces.
- `tag:"Design System"` safely represents a name containing spaces. Repeated distinct Tags require all requested normalized keys; malformed conditions remain removable issues and never broaden the query.
- History loads batch-hydrate Tag snapshots. Immediate Tag filtering publishes only revision-current rows; database filtering binds normalized parameters, and request/generation ownership rejects superseded responses.
- Smart Collections validate and preserve the original query, then dynamically use the same parser, filter merger, provider, and ranker on every open/refresh. Invalid stored state and provider failures fail closed; a deleted referenced Tag yields zero matches.

## Testing

Automated tests cover preview truncation, date display, repository favorite persistence, content type filtering, pagination, ViewModel filter/loading behavior, overlay behavior, Unicode Tag parsing/suggestions, immediate/database Tag consistency, revision freshness, dynamic Collection execution, and fail-closed errors.

Manual verification is still needed for visual smoothness with a large real dataset, final row/detail interaction polish, native/third-party fullscreen applications, and the not-yet-connected Tag/Collection UI, accessibility, keyboard, relaunch, and compact/light/dark flows.
