# 粘易 Privacy Policy

Last updated: 2026-08-12

粘易 is designed as a local-first macOS clipboard history tool. This policy describes what the app records, where data is stored, and what controls are available.

## Data The App Processes

The app may process clipboard text, supported clipboard images, image file URLs copied from Finder, source application names, source bundle identifiers, timestamps, favorites, and local metadata such as image size, dimensions, paths, and content hashes.

## Local Storage

Clipboard history is stored locally under the user's Application Support directory:

```text
~/Library/Application Support/MacPasteHistory/
```

The internal storage directory retains the legacy `MacPasteHistory` name so an app update preserves existing clipboard history.

Text and metadata are stored in SQLite. Image originals and thumbnails are stored as local files. Clipboard capture, structured search, deterministic content actions, JWT parsing, and manual OCR are processed locally. OCR runs only after a user explicitly selects it for one image; the app does not automatically scan historical images. JWT parsing is a format inspection aid and never verifies a signature or trust claim.

## Local Search Index

Search V2 adds a derived FTS5 index inside the same local `clipboard.db`. It indexes `clipboard_history.searchable_text`, which can contain captured text, saved OCR text, or derived text; it does not index image bytes. SQLite triggers update the index in the same transaction as History inserts, searchable-text changes, and deletes. Health diagnosis and explicit rebuild operate only on this derived state, preserve authoritative History, and expose only issue categories, row IDs, and counts—not search queries, generated `MATCH` expressions, Tag values, or indexed payloads. The index shares the database's existing unencrypted-at-application-level storage boundary and `DELETE` journal policy. Search V2 adds no network request, analytics, entitlement, or system permission.

**简体中文：** Search V2 的派生 FTS5 索引与历史数据一同保存在本机 `clipboard.db`。索引可能包含已捕获文本、已保存 OCR 文本或派生文本，但不包含图片字节；诊断和显式重建不会改写权威历史，也不会公开查询、生成的 `MATCH`、标签值或索引内容。该功能不新增网络请求、分析、权限或 entitlement，并沿用当前未在应用层加密的本地存储与 SQLite `DELETE` journal 边界。

**繁體中文：** Search V2 的衍生 FTS5 索引與歷史資料一同儲存在本機 `clipboard.db`。索引可能包含已擷取文字、已儲存 OCR 文字或衍生文字，但不包含圖片位元組；診斷與明確重建不會改寫權威歷史，也不會公開查詢、產生的 `MATCH`、標籤值或索引內容。此功能不新增網路請求、分析、權限或 entitlement，並沿用目前未在應用層加密的本機儲存與 SQLite `DELETE` journal 邊界。

## Optional AI Text Tools

AI Polishing and AI Translation are explicit, user-initiated network features. Before the first request, the app discloses that the currently selected text will be sent over HTTPS to DeepSeek and may be subject to DeepSeek's terms and charges. Declining sends nothing and does not affect local clipboard features. The app never invokes AI during clipboard monitoring and does not send images or bulk history.

The DeepSeek API key is stored as a plaintext file in the app's Application Support directory with owner-only (`0600`) permissions. It is not stored in Keychain, UserDefaults, SQLite, logs, or history. This avoids Keychain access after relaunch but is less secure than Keychain and remains readable to the signed-in user or software with equivalent access. Existing Keychain items are not read, migrated, or deleted. For successful responses, SQLite may store only provider, model, request identifier, and provider-reported Token counts; it does not store request or response bodies. Clear All Data removes Token records but does not silently remove the separately managed API-key file.

The current release does not encrypt the local SQLite database or app-managed image files. Local database encryption is planned as a future P2 capability and should not be treated as available until a dedicated encrypted-storage release is implemented and verified.

## Sensitive Content

The app enables sensitive-text filtering by default. Detection runs entirely on the Mac and recognizes high-confidence contextual credentials and secrets, checksum-valid payment-card candidates, and 18-character Mainland China identity candidates whose date and check digit are valid. Git SHA values, MD5 hashes, UUIDs, trace identifiers, and unlabelled long strings are not blocked solely because of their shape or length. When filtering is enabled, only a high-confidence result is skipped instead of being persisted; lower-confidence or unmatched content remains eligible for recording. This filter is best-effort and does not guarantee that every sensitive value is detected.

Users may disable the filter under **Settings → Privacy → Filter sensitive content**. The first disable request requires confirmation that matching sensitive text may then be saved to the local, unencrypted SQLite history database. Cancelling keeps filtering enabled. Re-enabling the same switch takes effect immediately and does not remove sensitive records that were already saved; those records can be deleted individually or through the clear-data controls.

## Application Rules And Pause Controls

Application Rules are stored only in a versioned Codable envelope under the local `config.applicationRules` UserDefaults preference. Each enabled rule selects **Record** or **Don't Record** for one normalized application Bundle ID; an application without an enabled matching rule defaults to **Record**. Rules are configuration metadata and do not contain copied text, image bytes, or file contents.

The capture pipeline evaluates **Global Pause → Application Rule → Sensitive Filter → Normal Capture**. Pause always rejects capture. **Don't Record** rejects text and images for the observed application before payload inspection where possible. **Record** only permits evaluation to continue and never bypasses sensitive-content filtering, content-type settings, validation, deduplication, or other normal gates.

For each observed pasteboard change, the app resolves the current foreground application once and reuses that immutable snapshot for the rule decision and persisted source metadata. The source provider retains `lastExternalApplication` only as a best-effort convenience for Settings and excludes 粘易 itself. macOS pasteboard data does not identify which process performed the copy, so a focus change before the polling loop observes the change can associate it with the later foreground app. Application Rules are therefore not an absolute privacy boundary.

On upgrade, valid legacy `config.blockedApps` entries are migrated once and idempotently into matching **Don't Record** rules, preserving enabled state and available display/timestamp metadata. V1.1 leaves the legacy preference unchanged for downgrade compatibility. If the new envelope is malformed, enabled valid legacy entries remain a deny fail-safe instead of silently broadening capture; malformed identities are ignored. Policy and migration diagnostics may include a decision category or normalized Bundle ID, but never a clipboard payload.

Application Rules add no network transmission, analytics, cloud storage, new entitlement, or new system permission. Retention, preferred content type, temporary history, encryption, and other future per-application actions are not implemented in V1.1.

## User Controls

Users can disable text recording, disable image recording, delete individual records, clear text history, or clear all local data. Clear-all removes database history records and app-managed image files. Standard macOS backups or external copies outside the app's control may retain older data.

## Tags And Smart Collections

V1.1 organization metadata stays inside `clipboard.db` under Application Support. It includes Tag display names and normalized identity keys, History-to-Tag associations, and Smart Collection names, original structured queries, query versions, ordering, and timestamps. Smart Collections store no membership rows, History IDs, clipboard payload copies, images, prompts, or AI output.

Tag and Collection names, saved queries, normalized keys, and clipboard payloads are excluded from public logs and diagnostics. This feature adds no analytics, external storage, network request, Keychain access, Accessibility request, automation permission, entitlement, or third-party service.

Tags are organization metadata, not retention protection. Ordinary History retention, count, and storage cleanup continues to delete eligible History and cascades only its associations; unused reusable Tags remain. Confirmed **Clear All Data** deletes Smart Collections, associations, Tags, and History in one SQLite transaction before the existing best-effort payload-file cleanup. A failed database transaction rolls back all of those rows.

## Pinned Slot Storage Boundary

The V1.1 Pinned Slots feature stores occupied slot metadata and text
snapshots in local SQLite migration V5. Image snapshots are copied into the
app-managed `PinnedSlots/assets` directory; transient assignment and deletion
state uses `PinnedSlots/staging` and `PinnedSlots/trash`. The current database and
slot-owned files are not encrypted at the application level.

An optional source History ID is provenance only. Deleting or cleaning ordinary
History does not own or erase the copied slot snapshot. File operations accept
only canonical managed-root paths: symlinked, non-regular, undecodable, size-
mismatched, or root-escaping sources are rejected, and quarantine is restored if
the corresponding database delete rolls back. This storage layer adds no network
transmission, analytics, entitlement, or system permission.

Pinned Slot copy writes only to the local pasteboard and requests no new
permission. Pinned Slot automatic paste uses the existing opt-in Accessibility
policy and clipboard-only fallback; it does not introduce another permission or
dispatch mechanism. Per-slot global shortcut preferences are local, independent,
and disabled by default. Confirmed Clear All Data includes all slot rows and
proven managed slot files, while ordinary History cleanup remains isolated.

## System Permissions

Automatic Paste is off by default. The app does not ask for Accessibility access on launch. When a user enables Automatic Paste, settings explains the permission and links to the correct macOS pane. Without permission—or while the setting is off—the app still restores content to the clipboard and asks the user to press `Command-V` manually. Target-app activation, paste dispatch and usage accounting are coordinated locally; failed or cancelled dispatch does not transmit clipboard content and does not retry in the background. Permission state is checked locally and is never transmitted.

## Logs

Operational logs should record statuses, lengths, counts, errors, and source identifiers only. Clipboard content itself should not be logged. Sensitive detection results use only a category, confidence, and fixed reason code; matched values are not included in those diagnostics.

## Software Updates And Network Requests

The app uses Sparkle for software updates. When automatic checks are enabled, or when the user selects **Settings → About & Updates → Check for Updates…**, Sparkle requests the fixed GitHub Pages appcast and may request GitHub-hosted release notes and an update package. These requests are for update metadata and artifacts only. The app does not include clipboard history, images, content hashes, settings, or clipboard payloads in update requests.

Users can change the automatic-check preference under **About & Updates** and can still request a manual check. A formally published update is verified before installation; failed or cancelled checks do not upload local history.

## Third Parties

The app does not use third-party analytics, advertising SDKs, cloud sync, or remote clipboard storage. GitHub hosts update metadata and artifacts, Sparkle performs the update workflow described above, and DeepSeek is contacted only for an explicit AI Polishing or AI Translation request.

## Contact And Review

Before public release, review this policy against the final signed build, sandbox configuration, App Store metadata, screenshots, and any future networking or sync changes.
