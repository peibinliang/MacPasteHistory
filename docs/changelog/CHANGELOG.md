# CHANGELOG

[简体中文](CHANGELOG_ZH.md) | [English](CHANGELOG.md)

## 1.1.6 - 2026-12-10

### Fixed & Changed

- **Fixed 8-Frame Scrolling Stall, Auto-Scroll UX & Output Image Sharpness (64,000 px Max)**: Replaced `VTCreateCGImageFromCVPixelBuffer` zero-copy references with detached heap-backed `CGImage` copies and compact strip buffers so `SCStream`'s `queueDepth = 8` pool never exhausts after 8 frames; removed per-tick `CGEvent.location` writes, added periodic `Began → Changed → Ended` scroll gesture cycles for virtualized lists, and automatically paused + synced HUD status when moving the cursor out of the viewport or onto the HUD; enforced lossless `32BGRA` capture (avoiding default `4:2:0` YUV subsampling), integer-point `sourceRect` alignment (`scalesToFit = false`), `.none` 1:1 stitch blitting, full-width scrollable Workbench browsing for tall screenshots, and aspect-aware `PreviewImageCache` downsampling up to `64,000 px`.

## 1.1.5 - 2026-12-04

### Changed & Fixed

- **60 FPS Live-Stream Scrolling Capture & PixPin-Style Auto-Scroll**: Replaced low-rate one-shot snapshot polling with a 60 FPS `ScreenCaptureKit` `SCStream` + background `ScrollingStitchSessionWorker` actor pipeline, upgraded `ScrollingImageStitcher` with multi-peak coarse-to-fine vertical-gradient matching (up to 90% single-frame shift tolerance), semi-repetitive table/code downward disambiguation, two-stage pending checkpoint chaining, and guaranteed final-frame tail flushing on Finish so fast trackpad/mouse flicks, scrollbar drags, and keyboard paging capture without gaps; added one-click **Auto Scroll / Pause** with automatic bottom detection, seamless manual-scroll takeover, and an auto-bottom-following live preview in the HUD.

## 1.1.4 (Build 14) - 2026-12-04

### Fixed

- **Exclusive Global Hotkey Conflict Detection & Low-Conflict Screenshot Defaults**: Updated `SystemCarbonHotKeyBackend` and `CarbonShortcutRegistrationManager` to register Carbon hotkeys with `kEventHotKeyExclusive` and check `CopySymbolicHotKeys`, preventing silent non-firing registrations when a shortcut is already owned by macOS or another app. Changed default shortcuts for Screenshot Workbench (`Control + Shift + Command + A`) and Direct Screenshot OCR (`Control + Shift + Command + O`) with automatic conflict fallback migration from legacy `1.1.4` defaults, surfaced startup hotkey conflicts in Settings, and auto-enabled screenshot shortcuts when recording a new key combination while disabled.
- **Multi-Display & High-PPI 4K Coordinate Precision for Scrolling Capture + Workbench Front Activation**: Recorded live cursor drag bounds and target display `backingScaleFactor` during interactive selection, passed `-o` to `screencapture` to omit window shadow padding, upgraded `ScrollingRegionLocator` with drag-rect anchoring, dual-axis gradient 1:1 pixel refinement, and multi-display lookup, aligned `ScreenRegionCaptureService` with `SCContentFilter.pointPixelScale`, and ensured `ScreenshotWorkbenchPanel` reliably orders front and becomes key in menu-bar-only mode.

## 1.1.4 - 2026-12-04

### Added

- Added an opt-in **Screenshot Workbench** (`Control + Command + S` default), **Direct Screenshot OCR** (`Control + Command + O` default), **Direct Screenshot AI Translation** (`Control + Shift + Command + T` default, Simplified Chinese default target), and **Direct Long Screenshot** (`Control + Shift + Command + S` default) under a new **Settings → Screenshot** tab, featuring macOS native interactive crosshair selection, Screen Recording permission guidance, `ScreenCaptureKit`-powered **Scrolling Long Screenshot (`⌘L`)** (with automatic screen-region lock, click-through viewport border, downsampled live stitched preview, sticky header/footer stripping, and scrollbar immunity), Retina non-destructive canvas annotations (box, arrow, inline text, and CoreImage `CIPixellate` mosaic redaction with `⌘Z`/`⇧⌘Z` undo/redo and privacy-aware mosaic OCR redaction), multi-window floating **Pin to Screen (`⌘P`)** (with `25%–600%` scroll/pinch zoom and opacity presets), upgraded multilingual Vision OCR, automatic QR/barcode detection (restricted to `http/https` link opening), an editable source/translation dual-column floating panel with instant target-language switching, **Copy & Paste** back to the previous app, Powerbox-sandboxed PNG saving, and strict clipboard/history isolation when cancelling, pinning, or merely viewing results.
- Added customizable Role Prompts (up to 4,000 characters, with one-click default reset and `{{target_language}}` placeholder interpolation for translation) to both Inline Selected-Text AI Polishing and Inline Selected-Text AI Translation under **Settings → AI**.

## 1.1.3 - 2026-12-03

### Added

- Added opt-in inline selected-text AI translation via a customizable global shortcut (`Control + Command + T` by default, defaulting to English with an independent 5-language target selector) under **Settings → AI**, sharing the non-activating HUD, focus-change mispaste guard, single-flight cancellation, and prior-clipboard restoration without polluting clipboard history.

## 1.1.2 - 2026-12-02

### Added

- Added opt-in inline selected-text AI polishing via a customizable global shortcut (`Control + Command + M` by default) under **Settings → AI**, combining Accessibility/isolated-`Command+C` selection capture, a non-activating progress HUD, focus-change mispaste protection, sensitive-content outbound blocking, and automatic restoration of the pre-trigger clipboard without polluting clipboard history.

### Fixed

- Filtered Carbon global hotkey dispatch by signature and registered key ID in `SystemCarbonHotKeyBackend` so multiple shortcut services coexist without swallowing unrelated hotkeys.

## 1.1.1 - 2026-12-01

### Changed

- Signed the Release app with the `Developer ID Application` identity of team `RB6HGK3K8S`, enabling Hardened Runtime and secure timestamps.
- Re-signed the embedded Sparkle helpers (`Autoupdate`, `Updater.app`, `Installer.xpc`, `Downloader.xpc`) with the same Developer ID identity through the new post-build `scripts/sign-embedded-sparkle.sh`.
- Distributed Developer ID-signed DMG/ZIP artifacts (Apple notarization skipped for this release). Functionality is unchanged from 1.1.0; users upgrading from an ad-hoc build re-grant Accessibility one final time, and future Developer ID updates keep that permission.

## 1.1.0 - 2026-12-01

### Added

- Added local FTS5 Search V2 with append-only migration V7, trigram indexed recall beyond the former newest-500 window for stable literal terms, and a bounded compatibility path for short or Unicode-uncertain queries.
- Added payload-free FTS index health diagnosis and transactional rebuild from authoritative History, with failure and cancellation rollback.
- Added fixed-seed Release scale evidence for Search V2 at 10k, 50k, and 100k rows, including exact membership, ranking, compatibility bounds, corruption/rebuild, p95 latency, journal mode, and peak RSS measurements.
- Added local Application Rules with exactly **Record** and **Don't Record** actions, editable enabled state, normalized Bundle-ID matching, default-Record behavior, and a best-effort last-external-app setup shortcut.
- Added exactly nine Pinned Slots for independent History text/image snapshots and custom text, with main-panel previews, History assignment, replacement confirmation, clear controls, and panel-local `1`–`9` reuse.
- Added typed Pinned Slot copy/paste routing, exact-once usage attribution, and a Settings editor for disabled-by-default per-slot global shortcuts with inline isolated conflict feedback.
- Added immutable SQLite migration V6, Unicode-normalized reusable Tags, batch-hydrated revisioned Tag snapshots, and safe quoted/repeated `tag:` search with identical immediate/database AND semantics.
- Added ordered Smart Collection definitions and dynamic fail-closed execution through the existing parser, filter, candidate-provider, and ranker pipeline without membership rows or History payload copies.
- Added user-visible **Manage Tags** entry points to text/image History rows and details, with create/reuse, attach/detach, rename, and confirmed delete flows.
- Added the main-panel **Smart Collections** bar with create/open/edit, move-up/move-down ordering, confirmed deletion, and strict empty-result error presentation for invalid or failed saved queries.

### Changed

- Preserved the public structured-query parser, relational V6 Tag intersections, existing matcher/ranker ordering, immediate loaded-item filtering, and latest-generation publication while moving compatible literal recall to the local index.
- Paged indexed recall with a composite newest-first cursor and 2,000-row database batches, checking cancellation/generation around every page while retaining the separate 500-candidate compatibility bound.
- Batched FTS health diagnosis through a temporary trigram shadow index and streaming vocabulary comparison.
- Replaced the Blocked Apps settings UI with an ordered capture policy: **Global Pause → Application Rule → Sensitive Filter → Normal Capture**. A Record rule does not bypass sensitive or normal content gates.
- Migrated valid legacy blocked-app entries idempotently into versioned UserDefaults rules while retaining the legacy key through V1.1 for downgrade compatibility and malformed-new-data deny fallback.
- Reused one foreground-application snapshot for each clipboard change's rule lookup and stored metadata; attribution remains best-effort because the pasteboard does not identify its producer.
- Kept Pinned Slots independent from ordinary History deletion and cleanup, while confirmed Clear All Data removes slot rows and proven slot-owned assets. Copy needs no Accessibility permission; Automatic Paste continues to use the existing permission gate and manual fallback.
- Kept Tags from protecting History during ordinary retention/count/storage cleanup, while confirmed Clear All Data now deletes Smart Collections, associations, Tags, and History atomically before existing best-effort file cleanup.

### Fixed

- Unified `DatabaseConnection.operationLock` and `TagRevisionRegistry` lock ordering plus `database.synchronized` guards across V5/V6 repositories to prevent background-capture deadlocks and concurrent SQLite statement races.
- Restored cancelled in-flight searches and multi-page ranked search pagination when hiding and reopening the single-instance History panel, and preserved subsecond cursor fidelity across legacy 19-character and microsecond SQLite timestamps.

### Security

- Kept generated `MATCH`, queries, Tag values, clipboard payloads, and indexed text out of public diagnostics. Search V2 stays inside the existing local unencrypted SQLite boundary, retains `DELETE` journal mode, and adds no network path or system permission.
- Kept Application Rules and migration local and payload-free, with no new network access, system permission, entitlement, or SQLite migration. Future retention, preferred-content, temporary, encrypted, and other rule actions remain out of scope.
- Kept Tag/Collection names, normalized keys, saved queries, and clipboard payloads out of public logs. V6 organization metadata stays in local Application Support SQLite and adds no network, Keychain, Accessibility, automation permission, entitlement, analytics, or external storage.

## 1.0.6 - 2026-11-27

### Added

- Added downsampled `PreviewImageCache` (`ImageIO` + bounded `NSCache`), asynchronous read-only history snapshot loading, and periodic runtime retention cleanup for long-running menu bar sessions.

### Changed

- Moved timer-driven clipboard image normalization, thumbnail generation, hashing, sensitive-content checks, classification, and SQLite persistence onto a background serial utility queue while reusing a single history panel ViewModel across invocations and rendering timeline sections lazily.

### Fixed

- Fixed `String.Index` out-of-bounds crashes when editing or clearing search text with active `SearchToken` chips, sandbox relaunch failures after changing language, premature overlay dismissal behind modal alerts, and the unconnected empty-state Open Settings button.
- Fixed multi-second main-thread hangs and `1 GB+` memory spikes caused by catastrophic regex backtracking in `ContentClassifier` on `200 KB+` single-line text, uncached full-resolution image decoding, and eager multi-section pagination storms.

## 1.0.5 - 2026-08-12

### Added

- Added explicit DeepSeek AI Translation with persisted Simplified Chinese, Traditional Chinese, English, Japanese, and Korean targets, shared disclosure, editable results, cancellation, and provider-reported Token accounting.

### Changed

- Replaced the default Keychain AI credential path with an atomic owner-only Application Support file so relaunches do not access Keychain; the local file is plaintext and existing Keychain items are not migrated or deleted.
- Clarified that clipboard restore is permission-free while universal cross-application Automatic Paste still requires macOS Accessibility authorization.

## 1.0.4 - 2026-08-12

### Added

- Added a cross-version Developer ID identity gate for bundle ID, Team ID, designated requirement, hardened runtime, and notarization before public updates.

### Fixed

- Prevented release readiness from treating ad-hoc builds as evidence that macOS Accessibility permission can survive an application update.
- Parameterized formal update packaging and appcast generation so new version/build pairs no longer inherit V1.0.2-specific gates.

## 1.0.3 - 2026-08-12

### Added

- Added conservative asynchronous storage reconciliation with canonical-path, symlink, age, ownership, reference, and idempotency guards.
- Added a unified typed paste coordinator for history and content-action output, including explicit fallback, cancellation, and exact-once usage outcomes.
- Added SQLite DELETE/WAL comparison coverage and retained the current DELETE mode after WAL sidecars failed the shutdown lifecycle gate.

### Changed

- Captures now share one immutable observed source/time context throughout privacy checks, history writes, and capture events.
- Sensitive filtering now uses focused credential, Luhn card, identity, secret, and local user-rule detectors with structured confidence and safe reason codes.
- Search and history UI state now have explicit Task ownership, cancellation, list pagination, and selection collaborators.
- New timestamps retain subsecond precision while remaining compatible with V1.0.2 second-only database values.

### Fixed

- Prevented superseded or released ViewModel searches from overwriting newer or repository-refreshed results.
- Prevented same-second duplicate recaptures from remaining below newer IDs because of timestamp truncation.
- Refreshed AI token totals immediately after a newly persisted polishing response or Clear All Data, and attributed usage to the configured request model even when the provider returns a model alias.

## 1.0.2 - 2026-08-11

### Added

- Added opt-in Automatic Paste, disabled by default, with Accessibility guidance only after enablement and clipboard-only fallback on every paste path.
- Added explicit DeepSeek AI text polishing with configurable default model `deepseek-v4-flash`, Keychain-backed API credentials, first-use remote-processing disclosure, cancellable preview flow, localized errors, and provider-reported token statistics.
- Added migration-backed exact-once AI token accounting and clear-all-data integration without silently deleting the separately managed Keychain credential.
- Added a checksum-paired DMG installer containing the universal V1.0.2 build 4 application and an Applications shortcut.

### Fixed

- Made inline history-row actions use the same content suitability rules as All Actions, so URL records only show URL-specific operations while plain text retains AI polishing.

## 1.0.1 - 2026-08-11

### Added

- Added a user-controlled sensitive-content filter that remains enabled by default and requires an explicit local-storage risk confirmation before first being disabled.
- Added an About & Updates settings page with Bundle-derived application name, version, and build information.
- Added automatic and on-demand update checks plus Sparkle-based verification, installation, and relaunch support for formally published GitHub-hosted updates.

### Fixed

- Fixed intentional local capture of long technical text, including multiline cURL-style commands and documentation containing URLs, Chinese text, quotes, and Emoji, when sensitive-content filtering has been explicitly disabled.
- Kept ordinary long text eligible while filtering is enabled; length alone is not treated as a sensitive-content match.

### Security

- Preserved sensitive filtering as the missing-preference default for new and upgraded installations.
- Added a warning that disabling filtering may save password- or token-like text in the local unencrypted SQLite history database.
- Kept clipboard payloads out of application logs and update requests; update checks contact only the configured GitHub-hosted update endpoints.
- Added fail-closed Sparkle configuration, sandbox, archive, checksum, appcast, version, and bundle verification tooling. Developer ID signing, notarization, genuine EdDSA release artifacts, and end-to-end public upgrade evidence remain release gates rather than claimed completion.

## 1.0.0 - 2026-08-10

### Added

- Added persistent Follow System, Light, and Dark appearances with immediate whole-app updates.
- Added classification-driven content action sets for plain text, images, JSON, URL, Base64, JWT, timestamps, SQL, shell, and OCR text.
- Added structured clipboard search, developer-content classification, local content transformations, editable action sessions, derived-history metadata, and local manual image OCR.
- Added progressive action-panel layouts, keyboard navigation, syntax-aware editing, usage attribution, and OCR-aware image search.

- Added an Accessibility permission reminder on first launch and whenever direct paste is blocked, with a shortcut to the correct System Settings pane.
- Added the Context Timeline interface: recent-source ribbon, chronological record groups, inline keyboard selection, compact filters, and persistent paste shortcuts.
- Added timeline organization coverage for recent, today, and earlier groups plus deduplicated recent application sources.
- Redesigned the 粘易 app icon as an original monochrome folded-paper loop mark, with a matching simplified menu bar template icon for clear small-size rendering.
- Added single-click direct paste from the history list, including clipboard replacement, previous-app reactivation, and Command+V dispatch.
- Initialized macOS SwiftUI app project foundation.
- Added XcodeGen project configuration.
- Added menu bar app shell with main and settings windows.
- Added Application Support directory creation and SQLite database opening.
- Added initial unit tests.
- Added text clipboard monitoring, local SQLite persistence, hash deduplication, search, restore, delete, and clear support.
- Added migration tracking and `clipboard_history` table.
- Added text history unit tests.
- Added bounded previews, friendly time display, detail viewing, favorites, favorites-only filtering, content type filtering, and paginated history loading.
- Added PNG/TIFF image history capture, local image and thumbnail storage, image metadata persistence, image restore, image delete cleanup, and image previews.
- Added Finder image file copy detection for supported local image files.
- Added persisted total storage cap configuration for cleanup rules.
- Added user guide and privacy policy drafts for release preparation.
- Added XcodeGen-managed sandbox entitlements and Release build settings for local release validation.
- Added a local Release smoke-test script for synthetic text and image clipboard capture validation.
- Extended Release smoke validation to cover large text, large images, and expired image cleanup.
- Extended Release smoke validation to cover installed-copy launch, restart persistence, count-limit cleanup, favorite preservation, and storage-cap cleanup with an isolated temporary App Support directory.
- Extended Release smoke validation to cover oversized-image skip behavior without database or file residue.
- Added an Application Support override path for isolated release smoke and test runs.
- Added a Release preview helper script with optional isolated data mode for manual QA.
- Added a manual release QA record template for device, common-app, restore, privacy, and final decision evidence.
- Added a release environment report script and local environment snapshot for signing, Xcode, architecture, macOS, and common-app QA readiness.
- Added cleanup regression tests for text count limits, image count limits, favorite preservation, and image storage limits.
- Added service-level coverage for clearing all history records and image files.
- Added system login item registration for the settings launch-at-login toggle, backed by service and ViewModel tests.
- Added reproducible synthetic App Store screenshot assets for release preparation.
- Added double-click paste from the history list, including previous-app reactivation and Command+V dispatch after restore.
- Added manual Release QA coverage for double-click paste and made the QA validator require that workflow row.
- Added manual Release QA validation for required environment, common-app, and privacy/safety matrix rows.
- Added section-scoped manual Release QA row validation so misplaced required rows are rejected.
- Added release screenshot asset verification for expected PNG dimensions.
- Added synthetic manual QA fixture verification for common-app and large-content testing inputs.
- Added Info.plist privacy usage description verification to release readiness checks.
- Added Release install preflight coverage to the final release readiness report.
- Added Release smoke-test coverage to the final release readiness report.
- Added ordered static-check and readiness-report guidance to generated manual Release QA session READMEs.
- Added machine-readable JSON output support for release readiness reports.
- Added strict final release readiness mode that treats warnings as blockers.
- Added supported macOS target consistency verification to release readiness checks.
- Added release version/build consistency verification to release readiness checks.
- Added release entitlement boundary verification to release readiness checks.
- Added release identity verification to release readiness checks.
- Added explicit Xcode authorization verification to release readiness checks.
- Added explicit signing identity verification with internal QA ad-hoc warnings.
- Added explicit Release app signature verification with formal distribution blocking.
- Added manual Release QA session directory verification.
- Added release readiness validation for generated manual QA session directories.
- Added Release QA baseline evidence verification.
- Added Release QA package manifest verification.
- Added Package manifest tracking to manual Release QA records.
- Added Package manifest file validation to manual Release QA record checks.
- Added dirty-worktree manifest blocking for manual Release QA records.
- Added App path to Packaged app cross-checking for manual Release QA records.
- Added Package SHA-256 cross-checking for manual Release QA records.
- Added Package verification summary cross-checking for manual Release QA records.
- Added Fixture directory validation for manual Release QA records.
- Added Git commit cross-checking against Package manifests for manual Release QA records.
- Added Version / build cross-checking against Package manifests for manual Release QA records.
- Added Signing identity cross-checking against Package manifests for manual Release QA records.
- Added `Filled` placeholder rejection for manual Release QA records.
- Added required final Decision row validation for manual Release QA records.
- Added OpenSpec remaining-task reporting to release readiness summaries.

### Fixed

- Completed the developer content actions with strict JSON, JWT, SQL, timestamp, URL, Base64, and text handling, including useful copy variants and explicit validation failures.
- Fixed OCR image records using image bytes for text actions, raw images offering inapplicable text actions, and failed actions exposing empty success controls.
- Fixed untranslated action names, extracted-content labels, detected types, action summaries, shortcut keys, preview controls, notices, and errors in Chinese environments.
- Fixed the System language option ignoring the current Simplified or Traditional Chinese preference.
- Fixed Base64 actions for Unicode text, binary validity checks, and direct image-file encoding.
- Fixed intelligent action filtering for Base64 values that decode to Chinese or other printable Unicode text.
- Completed JWT claim/expiry inspection, date-to-timestamp conversion, SQL comment preservation, strict URL decoding, four-space JSON formatting, and non-printable Base64 rejection.
- Fixed OCR-backed image actions, action failure presentation, per-variant copy controls, applicable-action filtering, syntax highlighting, and missing action localizations.
- Fixed URL query-value encoding so reserved characters and Unicode text are percent-encoded.
- Removed the blue keyboard focus ring that appeared as two horizontal dividers around the history list.
- Fixed direct paste by retaining the last external foreground application, bringing it back to the front, and allowing focus to settle before sending `Command + V`.
- Fixed custom shortcut registration by sharing the app's single `ShortcutService` with every Settings entry point instead of registering a competing Carbon hotkey.
- Fixed the clipboard history overlay becoming unresponsive when opening a record detail Sheet.
- Moved record details to a dedicated button so row clicks can paste without conflicting with the detail Sheet gesture.

### Changed

- Renamed the user-facing application and executable from MacPasteHistory to 粘易 while preserving the bundle identifier, Swift module, and Application Support path for compatibility.
- Fixed history shortcut invocation over fullscreen applications by presenting a nonactivating top overlay in the current Space instead of activating a standard window.
- Stabilized image dimension tests across Retina and non-Retina environments.
- Fixed cleanup storage-limit wiring to use the total storage cap instead of the single-image size limit.
- Fixed expired image cleanup so original and thumbnail files are removed with expired database records.
- Fixed cleanup count-limit eviction so favorites count toward the configured total limit while remaining protected from deletion.
- Fixed main-list restore actions so mouse restore writes the selected item before showing feedback.
- Fixed launch-at-login settings behavior so failures roll back the toggle instead of silently persisting an unavailable state.
- Fixed image capture so the single-image size limit setting is applied dynamically when saving images.
