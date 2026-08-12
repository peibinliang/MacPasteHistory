# History Experience

## Background

This document now covers the implemented text/image browsing and structured-search lifecycle, including the V1.1 public Tag query contract. Tags and Smart Collections are local organization metadata; the current branch has their persistence and ViewModel execution boundaries but not connected History/Collection SwiftUI controls.

## User Flow

1. `ClipboardHistoryViewModel` loads the first page through `ClipboardHistoryRepository`.
2. Search text, favorites-only state, content type, and structured conditions are parsed and merged into one request. `tag:` uses the shared Unicode identity contract.
3. `MainPanelView` renders a compact row with metadata, bounded preview text, and row actions.
4. Selecting a row opens `HistoryDetailView` with full text and available metadata.
5. Scrolling to the last loaded row calls `loadMoreIfNeeded(currentItem:)` to request the next page.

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
