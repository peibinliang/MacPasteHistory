# Overall Architecture

粘易 is a local-first macOS menu-bar clipboard history app. The app process owns all writes; asynchronous search uses a separate read-only SQLite connection so typing does not contend with clipboard capture.

```mermaid
flowchart LR
    PB[NSPasteboard] --> MON[ClipboardMonitor]
    CFG[Versioned Application Rules in UserDefaults] --> POLICY[Capture policy path]
    SRC[Foreground snapshot + lastExternalApplication] --> POLICY
    MON --> POLICY
    POLICY --> REP[ClipboardHistoryRepository]
    REP --> DB[(SQLite + image files)]
    DB --> SEARCH[Read-only SearchCandidateProvider]
    DB --> RECON[Read-only Storage Reconciliation]
    SEARCH --> VM[ClipboardHistoryViewModel]
    VM --> PANEL[History panel]
    PANEL --> ACTION[Content action session]
    ACTION --> REP
    ACTION -->|explicit AI polishing / translation| AI[DeepSeek HTTPS]
    AI --> TOKEN[(Token usage only)]
    ACTION --> KEY[Owner-only local AI credential file]
    PANEL --> OCR[Manual Vision OCR]
    OCR --> REP
    SLOTREP[PinnedSlotRepository CAS] --> SLOTDB[(pinned_slots V5)]
    SLOTREP --> SLOTIMG[PinnedSlotImageStorage]
    SLOTIMG --> SLOTFILES[PinnedSlots staging/assets/trash]
    TAGREP[HistoryTagRepository + revision] --> ORGDB[(Tags / associations V6)]
    COLREP[SmartCollectionRepository] --> ORGDB
    ORGDB --> SEARCH
```

## Module boundaries

| Module | Responsibility |
|---|---|
| `App` | App lifecycle, status item and fullscreen-safe `HistoryPanelWindow`. |
| `Clipboard` | Pasteboard observation, single-snapshot source attribution, ordered capture-policy orchestration, writes and restoration suppression. |
| `Database` | Schema migration, transactional writes, local history metadata/capture events, Tags, associations, and Smart Collection definitions. |
| `Search` | Parse structured input including public `tag:` conditions, merge controls, issue bound read-only candidate queries, and rank results. |
| `ContentActions` | Classification, deterministic local transforms, session history and syntax tokens. |
| `Services` | Application Rules/configuration, foreground-source provider, privacy checks, automatic-paste policy, downsampled `PreviewImageCache`, local AI credential boundary, and explicit DeepSeek text-processing client. |
| `OCR` | Explicit user-triggered Vision request for one managed image at a time. |
| `Services` | Shared application services, including the testable Sparkle update boundary. |
| `ViewModels` / `Views` | Main-actor state and SwiftUI/AppKit presentation. |

## Data and concurrency

`DatabaseInitializer` opens the writer connection, which serializes handle and statement operations through an `NSRecursiveLock` (`DatabaseConnection.synchronized`). `SearchCandidateProvider` and `DatabaseHistoryListSnapshotLoader` open, use, and close short-lived read-only SQLite connections off the main thread so ordinary list reloads and structured search never block UI rendering. `ClipboardMonitor` samples `NSPasteboard.changeCount`, restoration suppression, foreground source application, and raw pasteboard payload snapshots on the main run loop, then dispatches `ImageIO` PNG normalization/thumbnail generation, SHA-256 hashing, linear-time sensitive/content classification, SQLite writes, and periodic retention cleanup (`PeriodicCleanupController`, every 50 captures or 30 minutes) onto a serial `.utility` queue. SQLite remains in default `DELETE` journal mode with a 1,000 ms busy timeout and `BEGIN IMMEDIATE` write transactions; WAL was tested with the same correctness matrix but rejected for V1.0.3 because its sidecars remained after the tested shutdown lifecycle. After synchronous retention cleanup, startup dispatches storage reconciliation to a utility queue with its own read-only SQLite connection, so history opening and clipboard monitoring do not wait for image decoding. Reconciliation inventories canonical `images`, `thumbnails`, and `temporary` roots, reports drift using counts, retains ordinary orphaned or uncertain files, and mutates only a safely referenced missing thumbnail or an unreferenced `mph-image-*.tmp` file older than 24 hours. Clipboard capture, search, deterministic actions, OCR, and reconciliation remain local. The sole network path is an explicitly selected AI polishing or translation action: after first-use disclosure, the current action text is sent over HTTPS to DeepSeek. The API key is stored in an owner-only plaintext file under Application Support instead of the default Keychain runtime path, trading weaker at-rest protection for no Keychain access after relaunch. SQLite stores provider/model/token counts only, never prompts, source text, responses, or credentials.

Automatic paste is controlled by a persisted default-off preference and live Accessibility trust. `PasteCoordinator` is the single MainActor orchestration boundary for history items and content-action output: it writes the clipboard, evaluates the shared policy, prepares the panel for dispatch, activates the captured target app, waits for focus transfer, sends `Command-V`, and records exactly one paste or reuse outcome. `AppDelegate` reuses one `HistoryPanelWindow`, one `ClipboardHistoryViewModel`, one `ContentActionPanelViewModel`, and one mutable `DynamicPasteTarget` across invocations; while the panel is hidden, background capture notifications mark the ViewModel dirty instead of reloading SQLite, and closing the panel trims in-memory rows back to the first page while `PreviewImageCache` bounds decoded thumbnail/detail bitmaps via `NSCache`. The policy returns clipboard-only, permission-required, or ready; every path writes the clipboard first, while only ready may activate and dispatch. Cancellation and target/command failure keep a typed clipboard-available fallback instead of retrying or double-counting.

## Application Rules capture policy

`ClipboardMonitor.pollOnce()` is the single capture-policy path. It consumes an internal-restore suppression marker, applies global pause, snapshots the foreground application exactly once through `SourceApplicationProvider`, resolves the normalized **Record** / **Don't Record** action through `PrivacyService`, and only then reads eligible image or text payloads. Sensitive-text filtering and the existing content-type/validation/deduplication path remain mandatory after **Record**. This enforces **Global Pause → Application Rule → Sensitive Filter → Normal Capture** without allowing **Record** to force persistence.

Application Rules use a versioned Codable envelope under `config.applicationRules` in `UserDefaults`; they do not use SQLite. Bundle IDs are trimmed and lowercased at configuration and lookup boundaries. The first read migrates valid `config.blockedApps` entries additively to **Don't Record**, including disabled entries, without overwriting later new-rule edits. V1.1 retains the legacy key unchanged for downgrade and malformed-envelope deny fallback; a malformed new envelope is not overwritten with an empty list. `SourceApplicationProvider.lastExternalApplication` remembers only valid external foreground identities and excludes this app so Settings can offer a useful best-effort candidate while it is frontmost.

The pasteboard provides no producer identity, so the foreground snapshot can race with focus changes and must not be represented as guaranteed origin. Rules, migration, and policy diagnostics are payload-free and remain local. This feature adds no network path, entitlement, system permission, or SQLite migration. Retention, preferred content type, temporary, encrypted, and other future rule actions remain outside V1.1.

## Pinned Slots architecture

Migration V5 and `PinnedSlotRepository` establish nine logical slots.
`pinned_slots` contains rows only for occupied
slots; `slot_number` is a 1–9 checked primary key and missing rows project to
empty slots. Text and custom text are copied into the row. Image paths refer to
slot-owned copies, while `source_history_id` remains provenance only, so History
deletion and its normal file cleanup do not own the slot snapshot.

Repository assignment is compare-and-swap inside a SQLite transaction. An empty
expectation cannot overwrite an existing row, and occupied replacement requires
the current positive revision. `PinnedSlotImageAssignmentService` stages a
validated History image and thumbnail under `PinnedSlots/staging/<UUID>`, promotes
them to `PinnedSlots/assets/<UUID>`, commits their paths, and only then removes a
superseded slot asset. A failed commit removes the promoted candidate. Clear
moves an owned asset into `PinnedSlots/trash` before deleting its row and restores
the quarantine if deletion fails.

Source reads require regular, decodable files inside the canonical History image
and thumbnail roots with matching byte counts. Managed deletes require canonical
direct children of the slot asset root and reject symlink/path escapes. This P0
boundary is local and adds no network access or macOS permission. Owner-only
directories and configured image limits are wired through app startup, while
`PinnedSlotImageReconciliationService` and `PinnedSlotImageStorage.storageUsage()`
provide conservative orphan reconciliation and separate original/thumbnail
storage accounting boundaries.

`PinnedSlotsViewModel` is the MainActor presentation boundary. It loads nine
ordered slots, moves repository/image work off the main actor, assigns History
text/images or validated custom text, captures the current revision for explicit
replacement confirmation, clears one slot, and creates typed paste requests.
`MainPanelView` renders bounded numbered previews and layers unmodified `1`–`9`
reuse only over History-list focus, leaving search/text editing and existing
commands unchanged.

Pinned requests carry `.pinnedSlot(number)` through the shared clipboard writer,
restoration suppression, `PasteCoordinator`, Accessibility policy, fallback, and
usage router. Copy never needs Accessibility; automatic paste keeps the existing
permission. `PinnedSlotShortcutRuntime` registers only enabled, configured slots
with independent Carbon identities. Settings shares the runtime service, applies
successful edits immediately, and displays conflicts only for the affected slot.
Persisted defaults project nine disabled entries. Confirmed Clear All
uses `PinnedSlotDataClearService`; ordinary History deletion and cleanup never
enumerate slot rows or `PinnedSlots` assets.

## Tags And Smart Collections architecture

Additive migration V6 creates `tags`, `history_tags`, and `smart_collections`. `UnicodeIdentityNormalizer` is the single application-level identity boundary: it trims Unicode whitespace/newlines, rejects control characters, canonically composes display text, and derives compatibility-normalized locale-independent case-folded keys. Tag names accept 1–32 user-perceived characters, Collection names 1–64, Collection queries 1–512, each History at most 20 Tags, and the database at most 100 Collections. SQLite `NOCASE` is not part of this identity contract.

`ClipboardHistoryRepository` batch-hydrates loaded text and image rows with deterministic Tag display/key snapshots. `HistoryTagRepository` advances a process-local monotonic revision after effective attach, detach, rename, or delete mutations. `HistoryTagManagementViewModel` refreshes the affected snapshot, while `ClipboardHistoryViewModel.applyTagMutation` replaces loaded rows, invalidates search ownership, and re-executes an active query. Immediate Tag results are suppressed when a loaded revision is stale; database filtering binds normalized keys and requires every distinct requested Tag. Existing request/generation ownership prevents older asynchronous responses from replacing newer state.

`SmartCollectionRepository` stores only a normalized unique name, original query, `query_version = 1`, contiguous zero-based `sort_order`, and timestamps. Append, reorder, and delete compaction use `BEGIN IMMEDIATE` plus collision-safe temporary ordering. There are no membership rows or payload copies. Opening or refreshing a Collection uses the same public parser, filter merger, candidate provider, and ranker as ordinary search. Malformed saved queries, unsupported versions, and provider failures publish zero History while preserving the definition; a valid reference to a deleted Tag also yields zero matches.

Confirmed Clear All deletes Collections, associations, Tags, and History in one database transaction before existing best-effort file cleanup. Ordinary retention/count/storage cleanup ignores Tags, deleting eligible History and its associations while retaining reusable Tags. All organization metadata stays in local Application Support SQLite, is excluded from public logs, and adds no network path, Keychain access, entitlement, Accessibility request, or automation permission. V7 Search V2 consumes this public parser/filter contract without reinterpreting saved queries.

The persistence, search, Tag-management ViewModel, dynamic Collection execution, App repository wiring, History row/detail Tag controls, and Collection navigation are implemented. Automated accessibility coverage is in place; direct running-app, VoiceOver, and cross-version manual QA remain open.

## Search, action and OCR lifecycle

Additive migration V7 creates `clipboard_history_fts` as an external-content FTS5 trigram table over authoritative `clipboard_history.searchable_text`. Insert, delete, and `searchable_text` update triggers use the FTS external-content protocol inside the caller's transaction. Migration probes FTS5 and trigram support before schema mutation, rebuilds existing rows, verifies integrity, and advances the version only after success. On later launches, initialization also re-probes runtime support and validates the canonical table plus exact trigger set rather than trusting the V7 record alone. A stale or unsupported installed V7 is retained unchanged, reports Search V2 unavailable, performs no automatic repair, and routes search to bounded relational fallback. SQLite remains in `DELETE` journal mode.

`FTSQueryAnalyzer` divides parsed literal terms between indexed recall and compatibility-required classes. `FTSLiteralQueryEncoder` creates only private quoted phrases, doubles embedded quotes, joins terms with internal `AND`, and passes the result as a bound value. Indexed SQL intersects application, content type, favorite, date, and relational V6 Tag predicates without interpolating user values. Stable three-or-more-character letter/digit literals are not capped by the former 500-candidate window; short, Unicode-uncertain, mixed-script, Emoji/symbol, normalization-sensitive, and fuzzy-only queries use a newest-first compatibility path capped at 500. The two paths are deduplicated by History ID and then pass through the existing matcher and ranker.

The read-only provider performs indexed and compatibility phases off the MainActor. Indexed recall uses `(last_captured_at, id)` composite keyset pages of at most 2,000 candidates and cancellation checks before and after each batch; compatibility and unavailable/stale-V7 recall remain explicitly capped at the newest 500 structured-filtered candidates. Fallback paging uses exact cursor identity to slice that already-bounded set, so it neither repeats candidates nor widens the 500-row window. `SearchCoordinator` retains generation ownership, so an older dependency cannot request another page or publish stale results. Final ranking still consumes the complete matched candidate set to preserve existing product ordering, so strict O(page) memory remains a product decision rather than a completed implementation claim. The final current-code 2026-08-13 Release matrix passed fixed-seed 10k/50k/100k correctness and p95 latency gates of 7.146/40.872/92.390 ms under `DELETE` journal mode.

`FTSIndexHealthService` diagnoses missing, stale, extra, or corrupt derived index state without changing base History. It builds a temporary trigram shadow index and streaming-merges expected and actual `fts5vocab` entries with periodic cancellation checks, avoiding a separate phrase query per History row. Launch and diagnosis do not rebuild automatically. Explicit repair and app-owned History writes share one `PersistenceMaintenanceCoordinator`: rebuild takes exclusive ownership before its repair transaction, while an arriving History mutation waits synchronously for commit or rollback and then executes once. The rebuild derives the persistent index again from `clipboard_history`, verifies the result before commit, and rolls back on failure or cancellation. This local serialization prevents repair/capture write contention; it is not an automatic retry or background rebuild policy. Diagnostics and errors contain only categories, counts, and identifiers, never clipboard payloads, queries, generated `MATCH`, Tags, or index text. Reproducible performance evidence is in [FTS5 Search V2 Scale Gate](../testing/fts5-search-v2-scale-gate.md).

`ClipboardHistoryViewModel` remains the stable SwiftUI-facing MainActor facade. Focused collaborators own ordinary/ranked pagination (`HistoryListCoordinator`), retained Task plus request ownership (`SearchTaskLifecycle`), and derived-item selection (`HistorySelectionState`) behind narrow injectable protocols. A list reload invalidates the active search before fetching, and the search Task captures the ViewModel weakly so replacing or closing a panel releases the old facade and cancels its work. Views continue to call the facade and do not access SQLite or paste accounting directly.

```mermaid
sequenceDiagram
    participant U as User
    participant S as SearchCoordinator
    participant R as Read-only SQLite
    participant A as ActionSession
    participant W as Writer SQLite
    U->>S: structured query
    S->>R: candidates + filters
    R-->>S: history items
    U->>A: execute local transform
    A-->>U: editable output
    U->>W: copy, paste, save derived, or save OCR
```

`ActionSession` retains only the active transformation branch. Copy increments reuse count; a successfully dispatched direct paste increments paste count; save-derived does not increment source usage. OCR is never an automatic historical scan: a user selects one image, edits the recognition, and explicitly saves it. Saving preserves image storage type but enables OCR text search and type-aware actions.

`ClipboardHistoryViewModel` owns exactly one search `Task`. Every new input cancels the superseded task and advances a request ID; immediate results remain visible while the full candidate query is pending, and only the latest request may update results, errors, or loading state. `SearchCoordinator` keeps its separate generation check around debounce and read-only candidate retrieval. Explicit Task cancellation avoids wasted work, while generation and request ownership prevent late results from dependencies that do not promptly honor cancellation.

## Software update subsystem

The application links Sparkle at the exact package version `2.9.2`. `AppDelegate` owns one lazy `UpdateService` backed by one `SparkleUpdateDriver` and injects that same service into both Settings entry points. This keeps Sparkle's updater controller alive for the application lifecycle and prevents duplicate update sessions.

```mermaid
flowchart LR
    AD[AppDelegate] --> US[UpdateService]
    SV[SettingsView] --> US
    US --> UD[UpdateDriving]
    SD[SparkleUpdateDriver] --> UD
    SD --> SPU[SPUStandardUpdaterController]
    SPU --> UI[Sparkle standard update UI]
```

`UpdateDriving` is the test boundary. It publishes `canCheckForUpdates`, `automaticallyChecksForUpdates`, and `UpdateStatus`; `SparkleUpdateDriver` supplies the preference streams from Sparkle's KVO-compliant updater properties and the status stream from `SPUUpdaterDelegate` events. `UpdateService` mirrors these values as `@Published` main-actor state, exposes whether a manual check can start, and reports checking, up-to-date, update-available, and failure outcomes. User preference writes travel through `setAutomaticallyChecksForUpdates(_:)` to Sparkle, while driver-originated changes only update service state. This one-way subscription prevents feedback loops and keeps the About toggle synchronized when Sparkle's authorization UI changes the preference.

The app owns only the About controls and a concise status summary. `SPUStandardUpdaterController` remains responsible for the complete update-check progress, release notes, download, authorization, installation, cancellation, and relaunch UI. Because the app normally runs as an `LSUIElement`, `SparkleUpdateDriver` also implements Sparkle's gentle scheduled-reminder capability: it temporarily promotes an accessory app to a regular Dock application, badges the Dock icon for scheduled updates, clears the badge when the update receives attention, and restores accessory mode after the update session unless the user enabled the Dock icon preference.

`AppVersionProviding` is the test boundary for the About version label. `AppVersionInfo` is its Bundle-backed implementation, while `SettingsView` accepts any provider so tests and previews do not depend on hard-coded release values.

The current branch configures and statically validates the fixed HTTPS feed, public EdDSA key, and sandboxed Sparkle XPC services. Private signing material remains outside the repository. A genuine signed/notarized release archive and end-to-end V1.0.0 → V1.0.1 upgrade remain release evidence gates rather than responsibilities of the observable updater boundary.
