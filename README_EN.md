# 粘易

[简体中文](README.md) | [English](README_EN.md)

粘易 is a local-first clipboard history and high-frequency content workspace for macOS (current version **v1.1.4**). Living in the menu bar with a lightweight translucent overlay, it brings together text and image timeline history, SQLite FTS5 search, 1–9 Pinned Slots, Tags and Smart Collections, developer content actions, a global-shortcut Screenshot Workbench (scrolling long capture, Retina annotations/mosaic, Pin-to-Screen, multilingual Vision OCR, and QR detection), and explicitly triggered DeepSeek AI polishing and multi-language translation (with customizable Role Prompts).

> The screenshots below come from a Release build and use synthetic sample data. They do not contain real clipboard records.

## Download & Installation

- **Latest Release**: Download `MacPasteHistory-1.1.4-13.dmg` (Universal binary for Apple Silicon and Intel Macs) from [GitHub Releases](https://github.com/peibinliang/MacPasteHistory/releases/latest), open the disk image, and drag **粘易** into `Applications`.
- **Code Signing & First Launch**: `v1.1.4` is signed with `Developer ID Application: Guangzhou Yunhu Technology Co., Ltd (RB6HGK3K8S)` with Hardened Runtime and App Sandbox enabled (Apple notarization is skipped for this build). If macOS Gatekeeper blocks the first launch after downloading from a browser, Control-click the app in Finder and choose **Open**, or click **Open Anyway** under **System Settings → Privacy & Security**.
- **Upgrading**: Existing installations can update via **Settings → About & Updates → Check for Updates…** (Sparkle) or by installing the latest DMG. Users upgrading from `v1.1.0` or earlier ad-hoc builds only need to re-enable Accessibility permission for Automatic Paste one final time; subsequent Developer ID updates preserve that authorization.

## Screenshots

### Timeline-based clipboard history

![粘易 timeline-based clipboard history](docs/release/screenshots/01-history-overview.png)

### Image details

![粘易 image history details](docs/release/screenshots/02-image-history.png)

### Settings and privacy controls

<table>
  <tr>
    <td width="50%"><img src="docs/release/screenshots/03-settings-controls.png" alt="粘易 general settings"></td>
    <td width="50%"><img src="docs/release/screenshots/04-local-privacy.png" alt="粘易 privacy settings"></td>
  </tr>
</table>

## Implemented Features

### Text and image history (async background capture)

- Automatically records plain text and common image formats (PNG, TIFF, JPEG), including supported local image files copied from Finder with generated local thumbnails
- Deduplicates content by SHA-256 hash while refreshing the latest copy time and source app; binds one immutable source/timestamp snapshot per poll cycle with subsecond ordering for rapid recaptures
- Runs image normalization, thumbnail generation, hashing, sensitive-content detection, content classification, and SQLite writes on a serial `.utility` background queue so the main thread stays responsive
- Downsamples thumbnails, detail previews, and source-app icons via `ImageIO` backed by a bounded `NSCache` (up to 200 images / 32 MB preview cache and 64 app icons) to prevent full-resolution decode spikes
- Stores clipboard history, images, and preferences locally on your Mac; only text explicitly submitted to AI Polishing or AI Translation is sent to DeepSeek

### Timeline, FTS5 search, and structured filters

- Organizes history into **Just Now**, **Today**, and **Earlier** (`LazyVStack` on-demand rendering), paired with a quick filter ribbon for recently active source apps
- Supports keyword search, text/image type filters, time-range filters, and a favorites-only toggle
- Supports structured `app:`, `type:`, `fav:`, `before:`, `after:`, and `tag:` queries with autocomplete suggestions, keyword highlighting, and removable filter tokens
- **Search V2 (SQLite FTS5 trigram index)**: Recalls three-or-more-character stable letter/digit literals across your entire history beyond the former 500-candidate window, streaming `(last capture time, ID)` keyset pages of up to 2,000 rows with per-page cancellation checks; short terms, Chinese/mixed scripts, Emoji, Unicode normalization-sensitive terms, and fuzzy matches use a newest-500 compatibility path. Includes payload-free FTS5 index health diagnosis and transactional rebuild
- Supports quoted Tag names with spaces such as `tag:"Design System"`; distinct repeated `tag:` filters combine with `AND` semantics, Unicode-equivalent names resolve to one Tag identity, and malformed Tag tokens remain removable chips rather than broadening to all History
- Ranks results using text relevance, fuzzy matching, recency, usage count, favorite state, and source application signals, with long-text details, image previews, pagination, favorites, and per-item deletion

### Tags and Smart Collections

- Opens **Manage Tags** from any text or image History row's More Actions menu or detail view to create/reuse, attach, detach, rename, and confirm deletion of Tags (1–32 user-perceived characters per Tag, up to 20 distinct Tags per History item)
- Applies unified whitespace trimming, Unicode normalization, and locale-independent case folding; deleting a Tag removes only the Tag and its associations, never History payloads
- Provides a main-panel **Smart Collections** bar to create, open, edit, reorder (move up/down), and confirm deletion of up to 100 Collections, storing only a unique name (1–64 characters), original structured query (1–512 characters), and stable order—no membership rows or History payload copies
- Executes every open or refresh dynamically through the shared parser, filter, candidate-provider, and ranking pipeline; deleted referenced Tags yield zero matches, while malformed queries, unknown query versions, or provider errors fail closed while keeping the definition editable

### Pinned Slots (1–9)

- Provides nine persistent numbered slots (`1`–`9`) on the main panel for independent History text snapshots, slot-owned History image copies, or directly edited non-blank custom text (1–100,000 characters)
- Assigns History items from the row menu and requires confirmation plus a matching revision before replacing occupied content; cancellation or concurrent state changes preserve the existing snapshot
- Triggers slots `1`–`9` with local number keys when the History list holds focus without interfering with number input in search or custom-text editors
- **Copy Slot** writes only to the system pasteboard with zero Accessibility permission required; **Paste Slot** follows the Automatic Paste setting and falls back to clipboard-only copy with a manual `Command-V` prompt when disabled or unauthorized
- Keeps slots and their owned image copies independent from ordinary History deletion, retention, count, and storage cleanup; confirmed **Clear All Data** removes all slots and proven app-owned slot assets
- Configures optional global shortcuts per slot under **Settings → General → Pinned Slot Shortcuts** (all nine disabled by default, with isolated inline conflict feedback)

### Developer content actions and on-device OCR

- Classifies plain text, images, JSON, URLs, Base64, JWTs, timestamps, SQL, shell commands, and OCR text (bounded at 65,536 characters per inspection to prevent catastrophic regex backtracking) and recommends context-appropriate actions
- Opens the command palette via `Command + K`, the row type badge, or the More Actions menu:
  - **JSON**: 4-space pretty format, minify, syntax validation, string escape, and unescape
  - **URL**: Query-value percent-encoding, strict decoding, host extraction, and sorted query-parameter parsing
  - **Base64**: Text and image-file encoding, standard decoding, URL-safe decoding, and validity checking (rejecting non-printable binary output)
  - **JWT / Timestamp / SQL / Shell**: Local JWT header/payload inspection and expiry state (without verifying cryptographic signatures), bidirectional timestamp conversion (10-digit seconds, 13-digit milliseconds, ISO 8601, local time, and UTC with 5 one-click copy variants), SQL formatting (preserving comments), and safe shell argument quoting
  - **Text utilities**: Trim whitespace, remove empty lines, deduplicate lines, collapse to single line, uppercase, lowercase, and wrap in Markdown code fences
- Chains multiple actions in an editable syntax-highlighted session whose output can be copied, pasted directly, or saved as a new derived History item without overwriting the source record
- **On-device Image OCR**: Runs only when explicitly triggered, using macOS Vision locally with automatic multilingual detection (Simplified/Traditional Chinese, English, Japanese, Korean, French, German, Spanish, Portuguese, Russian); edited and saved OCR text becomes searchable and eligible for text actions
- **Global-Shortcut Screenshot Workbench, Scrolling Long Capture, Annotation/Mosaic & Pin-to-Screen**: Opt-in shortcuts under **Settings → Screenshot** for the interactive Screenshot Workbench (`Control + Shift + Command + A` by default), Direct Screenshot OCR (`Control + Shift + Command + O` by default), Direct Screenshot AI Translation (`Control + Shift + Command + T` by default), and Direct Long Screenshot (`Control + Shift + Command + S` by default). Uses macOS native crosshair selection with immediate temporary-file cleanup, featuring **Scrolling Long Screenshot (`⌘L` / `⌃⇧⌘S`)** (combining drag-selection tracking with multi-display sub-pixel region locking, click-through viewport border, and an auto-following live stitched preview powered by a 60 FPS `ScreenCaptureKit` `SCStream` background stitching pipeline that keeps up with fast trackpad/mouse flicks, scrollbar dragging, and keyboard paging, plus PixPin-style one-click **Auto Scroll / Pause** with automatic bottom detection, sticky header/footer stripping, right-edge scrollbar immunity, up to 90% single-frame shift tolerance, and final-frame tail flushing before loading back into the Workbench), **Retina non-destructive canvas annotations & mosaic redaction** (box, arrow, inline text notes, CoreImage `CIPixellate` mosaic brush, 6 colors, 3 stroke sizes, `⌘Z`/`⇧⌘Z` undo/redo, and privacy-aware OCR re-extraction on mosaic-redacted pixels so masked secrets never reach AI), **Pin to Screen (`⌘P`)** (multi-instance floating desktop pins with scroll/pinch zoom `25%–300%`, opacity presets, hover mini-HUD, and context menu), automatic QR/barcode detection (with safe `http/https` link opening), editable OCR source alongside instant target-language AI translation (defaulting to Simplified Chinese and reusing the custom translation Role Prompt), and **Copy & Paste** back to the previous app—leaving your clipboard and history untouched when cancelling, pinning, or merely viewing translations

### Fast restore and opt-in Automatic Paste

- Opens the history overlay above full-screen apps in the active Space via a customizable global shortcut (`Command + Shift + V` by default)
- **Automatic Paste is off by default**: clicking, double-clicking, or pressing `Enter` restores the item to the clipboard first and prompts for manual `Command + V` (no Accessibility permission needed)
- Reactivates the previous external app and dispatches `Command + V` only after you enable Automatic Paste and grant Accessibility permission; launch never prompts for Accessibility access

### DeepSeek AI text polishing and translation

- Offers explicitly triggered **AI Polishing** (`deepseek-v4-flash` by default, customizable in Settings) and **AI Translation** (Simplified Chinese, Traditional Chinese, English, Japanese, and Korean)
- **Inline Selected-Text AI Polishing & Translation**: When enabled under **Settings → AI**, select text in any app (such as WeChat, browsers, or editors) and press customizable global shortcuts for **Inline Polishing** (`Control + Command + M` by default) or **Inline Translation** (`Control + Command + T` by default, defaulting to English with an independent Simplified/Traditional Chinese, English, Japanese, and Korean target picker), each backed by an editable **custom Role Prompt** (with `{{target_language}}` placeholder support for translation and one-click reset to defaults). Reads the selection (Accessibility API first, isolated `Command + C` fallback), shows a non-activating progress HUD, transforms via DeepSeek, and replaces the selection in place—**restoring your previous clipboard afterward without adding intermediate items to clipboard history** (cancels replacement automatically if window focus changes while waiting)
- Displays a clear remote-processing disclosure before the first request; declining leaves every local clipboard and content-action feature intact
- Persists the API key in an atomic owner-only (`0600`) local file inside Application Support so app relaunches and updates never trigger Keychain prompts
- Tracks provider-reported input, output, and total tokens for the current model and across all models under **Settings → AI** without storing prompt or response text

### Privacy and security controls

- Toggles text and image capture independently or pauses all recording at any time
- **Application Rules**: Manages per-app **Record** and **Don't Record** rules by app name and Bundle ID under **Settings → Privacy → Application Rules** (with a **Use Last External App** helper); unmatched apps default to **Record**, and legacy blocked-app entries migrate automatically to **Don't Record** rules
- Enforces the fixed capture pipeline **Global Pause → Application Rule → Sensitive Filter → Normal Capture**; a **Record** rule never bypasses sensitive-content filtering or disabled content types (source-app attribution is best-effort from the foreground app at capture time)
- **Sensitive-Content Filtering V2 (enabled by default)**: Uses structured credential, Authorization-header, Luhn payment-card, identity-checksum, and contextual-secret detectors to block high-confidence secrets while avoiding false positives on UUIDs, hashes, and long technical text; first-time disablement warns about unencrypted local SQLite storage
- Never writes clipboard payloads, Tag names, or search queries to application logs

### Storage governance, personalization, and updates

- Configures retention days (30 days by default, 1–365), max text items (1,000 by default, 100–5,000), max image items (100 by default, 10–500), per-image size limit (20 MB by default), and total image storage cap (250 MB by default, up to 1 GB)
- Runs automatic retention/limit cleanup both at launch and periodically during long menu-bar sessions (every 50 captures or 30 minutes), removing unreferenced image files while protecting Favorited records from count eviction
- Performs conservative asynchronous database/image storage reconciliation after launch, rebuilding only provably safe missing thumbnails and removing app-owned temporary files older than 24 hours
- Supports **Clear All Data** to atomically remove History, Tags and associations, Smart Collections, images, AI token usage, Pinned Slots, and slot-owned image assets (Tags do not exempt History from ordinary cleanup)
- Supports launch at login, showing/hiding the Dock icon, instant Follow System / Light / Dark appearance switching, and Simplified Chinese, Traditional Chinese, and English interfaces
- Integrates Sparkle 2.9.2 (Ed25519 signature verification) for automatic and manual update checks against a fixed GitHub Pages `appcast.xml` and GitHub Releases without uploading local data

## Product Roadmap

粘易 is evolving from a clipboard history utility into a local-first macOS content workspace:

| Milestone | Focus | Key Capabilities | Status |
| --- | --- | --- | --- |
| V1.0.x | Core Stability | Capture consistency, Sensitive Detector V2, storage reconciliation, async capture, preview cache, AI polishing & translation | Released (`v1.0.0` – `v1.0.6`) |
| V1.1.x | High-Frequency Content | 1–9 Pinned Slots, Tags, Smart Collections, Application Rules, FTS5 Search V2, Inline AI Polishing & Translation (Role Prompts), Screenshot Workbench & Scrolling Long Capture, Developer ID signing | Released (`v1.1.0` – `v1.1.4`) |
| V1.2 | Developer Clipboard | Snippets, template variables, YAML/XML/IP/CIDR/Cron/cURL actions, Paste Queue | Planned |
| V1.3 | Workflow Automation | Multi-step workflows, saved action chains, execution engine, shortcut triggers, import/export | Planned |
| V1.4 | AI & Privacy Platform | Multi-provider AI, OpenAI-compatible & Ollama endpoints, AI Actions, Privacy Vault, Temporary History, Backup/Restore | Planned |

See the [V1.0 → V1.4 Product Roadmap](docs/roadmap/V1.0-V1.4-PRODUCT_ROADMAP.md) for full details.

## Requirements

- macOS 14.0 (Sonoma) or later (Apple Silicon / Intel)
- Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen) for building from source
- Optional Automatic Paste requires granting **粘易** access under **System Settings → Privacy & Security → Accessibility**

## Build Locally

```bash
xcodegen generate
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  xcodebuild \
  -project MacPasteHistory.xcodeproj \
  -scheme MacPasteHistory \
  -destination 'platform=macOS,arch=arm64' \
  build
```

## Run Tests

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  xcodebuild \
  -project MacPasteHistory.xcodeproj \
  -scheme MacPasteHistory \
  -destination 'platform=macOS,arch=arm64' \
  test
```

## Privacy

Clipboard history, images, Pinned Slots, Tags, Smart Collections, Application Rules, and preferences remain on your Mac inside the App Sandbox and Application Support directories by default. Tags, Smart Collections, and the FTS5 search index live in local SQLite without copying History payloads or adding network requests or system permissions. Update checks request fixed GitHub-hosted appcast, release-note, and update-archive resources without uploading clipboard data. AI Polishing and AI Translation are explicit remote actions that send only the currently selected text to DeepSeek after first-use disclosure. The local SQLite database, app-managed image files, and local API key file do not use application-layer encryption; enable macOS account security and FileVault if you require full-disk protection at rest. See the [Privacy Policy](docs/privacy-policy.md) and [User Guide](docs/user-guide.md) for details.

## Documentation

- [Changelog (English)](docs/changelog/CHANGELOG.md) | [更新日志（中文）](docs/changelog/CHANGELOG_ZH.md)
- [V1.1.4 Release Notes](docs/release/V1.1.4-release-notes.md) | [V1.1.3 Release Notes](docs/release/V1.1.3-release-notes.md) | [V1.1.2 Release Notes](docs/release/V1.1.2-release-notes.md) | [V1.1.1 Release Notes](docs/release/V1.1.1-release-notes.md) | [V1.1 Release Notes](docs/release/V1.1-release-notes.md)
- [Current Feature List](docs/feature-list.md)
- [User Guide](docs/user-guide.md)
- [Privacy Policy](docs/privacy-policy.md)
- [Documentation Index](docs/README.md)
- [Architecture](docs/architecture/overall-architecture.md)
- [Database Schema (V1–V7)](docs/database/schema.md)
- [Product Roadmap V1.0 → V1.4](docs/roadmap/V1.0-V1.4-PRODUCT_ROADMAP.md)
- [Release Preparation Guide](docs/release/RELEASE_PREP_GUIDE.md)
