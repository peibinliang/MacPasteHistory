# 粘易

[简体中文](README.md) | [English](README_EN.md)

粘易 is a local-first clipboard history app for macOS. It presents text and image history in a lightweight menu-bar overlay, supports opt-in automatic paste, and can explicitly send selected text to DeepSeek for polishing.

> The screenshots below come from the current Release build and use synthetic sample data. They do not contain real clipboard records.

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

### Text and image history

- Automatically records text and common image formats, including PNG, TIFF, and JPEG
- Captures supported local image files copied from Finder and creates local thumbnails for previews
- Deduplicates content by hash while retaining the latest copy time and source application
- V1.0.3 keeps one immutable source/time snapshot per observed capture and orders rapid recaptures with subsecond precision
- Stores history, images, and non-secret preferences locally; only text explicitly submitted to AI Polishing is sent to DeepSeek

### Timeline, search, and filters

- Organizes history into **Just Now**, **Today**, and **Earlier**, with quick filters for recently used source apps
- Supports text search, text/image filters, time-range filters, and a favorites-only view
- Supports structured `app:`, `type:`, `fav:`, `before:`, `after:`, and `tag:` queries, with suggestions and removable filter tokens
- V1.1 Search V2 uses a local SQLite FTS5 trigram index to recall stable three-or-more-character letter/digit literals beyond the former 500-candidate window. Indexed results use `(last capture time, ID)` keyset pages of at most 2,000 with cancellation checks between pages; short terms, Chinese or mixed scripts, Emoji, normalization-sensitive terms, and fuzzy matching retain a newest-500 compatibility path
- Quotes Tag names containing spaces as `tag:"Design System"`; distinct repeated `tag:` conditions use AND semantics, Unicode-equivalent names share one identity, and invalid Tag conditions never broaden to all History
- Ranks results using text relevance, fuzzy matching, recency, usage, favorites, and source application signals
- Includes long-text details, image previews, pagination, favorites, and per-item deletion

### Tags and Smart Collections

- Opens **Manage Tags** from a text or image History row's More Actions menu or its detail view to create or reuse, attach, detach, rename, and confirm deletion of Tags; Tag names contain 1–32 user-perceived characters and each History item accepts at most 20 distinct Tags
- Uses one Unicode trimming, normalization, and locale-independent case-folding contract; deleting a Tag removes only the Tag and its associations, never History payloads
- Uses the main panel's **Smart Collections** bar to create, open, edit, move up or down, and confirm deletion of Collections. Each definition stores a unique name, original structured query, and stable order without membership rows or History payload copies; names contain 1–64 characters, queries 1–512, and the app permits at most 100 Collections
- Dynamically executes every open or refresh through the same parser, filter, candidate-provider, and ranking pipeline as ordinary search; deleted referenced Tags produce zero matches and malformed queries, unknown query versions, or provider failures fail closed
- These interfaces are connected on the current branch. Release readiness still requires the manual QA record for accessibility, all three languages, relaunch persistence, cleanup boundaries, and error feedback; automated tests are not presented as real GUI evidence

### Pinned Slots

- Provides exactly nine numbered slots, 1–9, for independent History text/image snapshots or directly edited, non-blank custom text of 1–100,000 characters
- Assigns a History item to a chosen slot and requires confirmation before replacing occupied content; cancellation or stale state preserves the prior snapshot
- Reuses slots with local number keys `1`–`9` while the History list owns keyboard focus; number entry in search and custom-text editors remains ordinary text input
- **Copy Slot** writes only to the clipboard and needs no Accessibility permission; **Paste Slot** follows Automatic Paste and keeps a manual `Command-V` fallback when disabled or unauthorized
- Keeps slots and their owned image copies independent from ordinary History deletion, retention, count, and storage cleanup; **Clear All Data** also removes all slots and proven app-owned slot assets
- Configures each global slot shortcut independently in Settings, with all nine disabled by default and inline conflict feedback isolated to the affected slot

### Local content actions and OCR

- Classifies plain text, images, JSON, URLs, Base64, JWTs, timestamps, SQL, shell content, and OCR text, then presents actions suited to the current type
- Opens the action panel with `Command + K`, the type icon, or the More Actions menu
- Supports JSON formatting and validation, URL encoding and decoding, Base64 encoding and decoding, JWT field inspection, timestamp conversion, SQL formatting, shell argument quoting, and common text transformations
- Chains actions with editable results that can be copied, pasted directly, or saved as new derived history without overwriting the original record
- Runs image text recognition only when requested, using macOS Vision on the device; corrected and saved OCR text becomes searchable and available to content actions
- Decodes visible JWT fields and expiration state without verifying the signature or establishing trust

### Fast restore and paste

- Opens history with a customizable global shortcut; the default is `Command + Shift + V`
- Displays the history overlay above full-screen apps without switching to a standard window
- Keeps Automatic Paste off by default; selecting an item restores it first and prompts for manual `Command-V` while disabled
- Returns to the previous app and sends `Command-V` only after the user enables Automatic Paste and grants Accessibility access
- Supports clipboard-only restore plus favorite, paste, and delete actions from details or the More Actions menu
- Does not request Accessibility access at launch; guidance appears only after Automatic Paste is enabled

### AI text polishing and translation

- Adds an explicitly initiated AI Polishing action with configurable model and `deepseek-v4-flash` as the default
- Adds AI Translation with Simplified Chinese, Traditional Chinese, English, Japanese, and Korean targets
- Discloses DeepSeek remote processing before the first request; declining leaves all local features available
- Stores the API key as an owner-only local plaintext configuration file so relaunches do not access Keychain, and reuses the editable copy/save/paste result flow
- Displays and aggregates provider-reported input, output, and total tokens without storing source or response text in usage records

### Privacy and security controls

- Enables text and image recording independently, with an option to pause all recording
- Manages per-application **Record** or **Don't Record** rules under **Settings → Privacy → Application Rules**, including add, edit, enable/disable, and remove controls; applications without an enabled matching rule default to **Record**
- Evaluates capture in the fixed order **Global Pause → Application Rule → Sensitive Filter → Normal Capture**. **Record** only continues to later gates and never bypasses sensitive-content or text/image recording settings
- Migrates legacy blocked apps once into **Don't Record** rules while retaining the V1.1 legacy preference as a downgrade and malformed-new-data deny fail-safe
- Offers the last valid external foreground app for quick setup. Because macOS pasteboard data does not identify the process that copied it, attribution is best-effort and can be wrong around focus changes
- Enables sensitive-content filtering by default, skipping common password, token, identity, and payment-card patterns
- V1.0.3 uses structured categories, confidence, and safe reason codes to avoid treating developer IDs, hashes, and ordinary long text as secrets
- Allows filtering to be disabled under **Settings → Privacy**; the first disable request warns that sensitive text may be written to the local unencrypted SQLite history database. Re-enable the same switch at any time for immediate protection
- Never writes complete clipboard contents to application logs

### About and updates

- Shows the running app name, version, and build under **Settings → About & Updates**
- Uses Sparkle for automatic checks and the **Check for Updates…** button for manual checks; after a formally signed update is published, Sparkle verifies, installs, and relaunches the app
- Contacts a fixed GitHub Pages appcast and GitHub Releases update resources during update checks; clipboard history, images, content hashes, and preferences are never uploaded

### Storage and personalization

- Configures retention days, text/image count limits, per-image size limits, and a total storage cap
- Cleans up expired or excess records on startup and removes their local image files
- Reconciles database/image storage asynchronously after startup, rebuilding only provably safe thumbnails and removing app-owned temporary files older than 24 hours
- Clears text history separately or deletes all local history, Tags and associations, Smart Collections, images, token usage, Pinned Slots, and slot-owned images at once
- Does not let Tags protect History from ordinary retention, count, or storage cleanup; deleting History cascades only its associations and leaves reusable Tags available
- Supports launch at login and showing or hiding the Dock icon
- Supports Follow System, Light, and Dark appearances with immediate updates
- Provides Simplified Chinese, Traditional Chinese, and English interfaces

## Requirements

- macOS 14.0 or later
- Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen)
- Automatic paste requires granting 粘易 access under **System Settings → Privacy & Security → Accessibility**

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

Clipboard history, images, Tags, Smart Collections, Application Rules, and preferences stay on the device by default. Tag and Collection definitions live in local SQLite, copy no History payload, and add no network request or system permission. Application Rules are stored in local UserDefaults and policy diagnostics exclude clipboard payloads. Update checks request GitHub-hosted appcast, release-note, and update-package resources, but those requests do not contain clipboard history. AI Polishing and AI Translation are explicit remote features that send only the current selected text to DeepSeek after first-use disclosure. The current release does not encrypt its local history database or app-managed image files; disabling sensitive-content filtering may store password- or token-like text in that database. Enable macOS account security and FileVault if you require device-level protection. See the [Privacy Policy](docs/privacy-policy.md) and [User Guide](docs/user-guide.md) for details.

## Documentation

- [Documentation Index](docs/README.md)
- [User Guide](docs/user-guide.md)
- [Architecture](docs/architecture/overall-architecture.md)
- [Database Schema](docs/database/schema.md)
- [Changelog](docs/changelog/CHANGELOG.md)
- [Current Feature List](docs/feature-list.md)
- [V1.1 Candidate Release Notes](docs/release/V1.1-release-notes.md)
- [Release Preparation Guide](docs/release/RELEASE_PREP_GUIDE.md)
