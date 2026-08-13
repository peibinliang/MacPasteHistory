# 粘易 User Guide

粘易 is a macOS menu bar clipboard history app. It records supported text and image clipboard items locally so you can search, preview, restore, favorite, and delete previous copies.

## Start And Open

Launch `粘易.app`. The app runs from the menu bar with a folded-loop icon. Choose **Open History** from the menu bar item, or press the global shortcut `Command + Shift + V` when it is available.

## Record Clipboard History

Text recording and image recording can be enabled or disabled in **Settings**. Supported image inputs include PNG, TIFF, JPEG browser data where available, and local image file copies from Finder. Very large images are skipped according to the configured single-image size limit.

## Sensitive Content Filtering

**Settings → Privacy → Filter sensitive content** is enabled by default, including after upgrading from a version that did not store this preference. While enabled, high-confidence contextual passwords, tokens and secrets, checksum-valid payment-card candidates, and date/checksum-valid 18-character Mainland China identity candidates are skipped instead of being added to history. Common developer identifiers such as Git SHA values, MD5 hashes, UUIDs and trace IDs are not blocked solely because they are long or random-looking.

The first request to turn filtering off shows a warning that the local SQLite history database is not encrypted and that matching sensitive text may be stored on this Mac. Cancelling the warning leaves filtering enabled. If you accept the warning, filtering turns off immediately and matching text becomes eligible for the normal local capture flow, including multiline technical text.

To restore the safer default, return to **Settings → Privacy** and enable **Filter sensitive content** again. Re-enabling takes effect immediately for future captures and does not require another confirmation. It does not automatically remove records saved while filtering was off; delete those records individually or use the clear-data controls if needed.

## Application Rules

Open **Settings → Privacy → Application Rules** to control capture by application. Enter an application name and Bundle ID, choose **Record** or **Don't Record**, and add the rule. Existing rows can be edited, enabled or disabled, changed to the other action, or removed. Bundle IDs are matched after trimming and case normalization, so equivalent spellings cannot create duplicate rules. If no enabled rule matches—or the source cannot be identified—the effective action is **Record**.

Capture decisions use the fixed order **Global Pause → Application Rule → Sensitive Filter → Normal Capture**. Global pause always wins. **Don't Record** skips both text and image capture for the observed application before payload inspection where possible. **Record** means only “continue”: sensitive-text filtering, text/image recording toggles, validation, deduplication, and other normal gates still apply.

Use **Use Last External App** to propose the most recently observed valid foreground app other than 粘易. If none is available, no rule is created and manual Bundle-ID entry remains available. macOS pasteboard data does not identify the process that produced its contents, so this is best-effort foreground attribution rather than guaranteed copy origin. Rapid focus changes can associate a clipboard change with the later foreground app.

On the first V1.1 read after an upgrade, every valid legacy Blocked Apps entry is migrated to a matching **Don't Record** rule, including its enabled or disabled state. Migration is idempotent and later edits to the new rule win. V1.1 retains the legacy preference unchanged for downgrade compatibility and as a deny fail-safe if the new rule envelope is malformed; it is not a second editable rule list.

## Pinned Slots

The Pinned bar at the top of the History panel contains exactly nine slots,
numbered 1–9. A slot can hold an independent snapshot of History text, a copied
History image, or custom text entered from **Edit Custom Text**. Use a History
item's **Pin to Slot** menu to select a destination. An occupied destination
always presents **Replace Pinned Slot?**; cancelling leaves the old text or image
and its files unchanged.

Custom text is trimmed before saving, must not be blank, and is limited to
100,000 user-perceived characters. Choosing **Edit Custom Text** on an occupied
slot follows the same replacement-confirmation rule as assigning History.

Open a slot's menu to **Copy Slot**, **Paste Slot**, edit custom text, or clear the
slot. Copy writes the snapshot to the clipboard and does not require Accessibility
permission. Paste uses the same Automatic Paste policy as History: when Automatic
Paste is disabled, the previous app is unavailable, or Accessibility permission
is missing, the snapshot remains on the clipboard for manual `Command-V`. A
successful dispatched paste and a clipboard-only reuse are accounted exactly
once through the shared paste coordinator.

When the History list owns keyboard focus, press an unmodified number key `1`–`9`
to reuse that slot. These panel-local actions are disabled while the search field
or custom-text editor owns focus, and modified number keys remain available to
other commands. The internal global-shortcut service also supports an independent
configuration for each slot in Settings; every slot global shortcut is disabled
by default. Successful changes take effect immediately. A conflict is shown
inline for only that slot while other shortcuts continue to work.

Slot snapshots are independent from ordinary History ownership. Deleting their
source History item—or running retention, count, image-storage, or reconciliation
cleanup—does not clear the slot or its owned image copy. **Clear Slot** removes
only the chosen slot. Confirmed **Settings → Clear All Data** removes all slot
rows and proven app-owned `PinnedSlots` files along with the other managed data;
unsafe or external paths are never followed.

## Browse, Search, And Filter

The history overlay groups records into **Just Now**, **Today**, and **Earlier** sections. Use the recent-source ribbon to focus on an application, the search field to filter text history, and the filter menu to choose all/text/image records, a time range, or favorites. Long text opens in the detail view; image records show thumbnails and an image detail preview.

Structured search is available in the same field. Examples include `app:terminal type:shell docker`, `fav:true`, `before:7d`, `tag:Work`, and `tag:"Design System"`. Distinct repeated Tag conditions use AND semantics, so `tag:Work tag:Urgent` requires both Tags; Unicode-equivalent names share one identity. Blank, oversized, malformed, control-character, or unterminated Tag conditions remain removable issues and never broaden into an unfiltered result. Tokens can be removed individually and ordinary terms remain highlighted in matching results.

Search V2 keeps the same public query syntax. Stable letter/digit literal terms of at least three characters use the local FTS5 trigram index and can recall matches older than the former newest-500 candidate window. The app constructs a private quoted `MATCH` expression from parsed terms; raw FTS operators entered by a user are never executed as FTS syntax. Short terms, Chinese and mixed-script boundaries, Emoji or symbols, normalization-sensitive terms, and fuzzy-only matches use a bounded newest-first compatibility path of at most 500 candidates. Those classes therefore preserve existing matching semantics but are not promised as complete full-history recall.

**简体中文：** Search V2 保持现有公开查询语法。至少三字符的稳定字母/数字字面量使用本机 FTS5 trigram 索引，可召回旧“最新 500 条”窗口之外的匹配；短词、中文或混合脚本边界、Emoji/符号、规范化敏感词和仅模糊匹配仍使用最多最新 500 条的有界兼容路径，因此不承诺完整历史召回。用户输入的原始 FTS 运算符不会作为 FTS 语法执行。

**繁體中文：** Search V2 保持既有公開查詢語法。至少三字元的穩定字母／數字字面量使用本機 FTS5 trigram 索引，可召回舊有「最新 500 筆」視窗之外的結果；短詞、中文或混合文字邊界、Emoji／符號、正規化敏感詞與僅模糊比對仍使用最多最新 500 筆的有界相容路徑，因此不承諾完整歷史召回。使用者輸入的原始 FTS 運算子不會當作 FTS 語法執行。

## Tags And Smart Collections

To organize a text or image History item, open its **More Actions** menu and choose **Manage Tags**, or open the item detail and choose **Manage Tags** there. The Tag sheet shows currently attached Tags and reusable Tags. You can create and attach a new Tag, assign an existing Tag, remove it from only the current item, rename it everywhere, or request confirmed deletion of the reusable Tag from every item.

The **Smart Collections** bar in the main panel lists saved searches. Choose **New Smart Collection**, enter a name and structured query, and save it. Choose a Collection to execute its query. Its adjacent menu can edit it, move it up or down, or request confirmed deletion; **All** leaves the active Collection and returns to ordinary History browsing. Deleting a Collection removes only its saved definition. Opening a Collection again, or refreshing search while it is active, executes the saved query again rather than reading a cached member list.

- A Tag name contains 1–32 user-perceived characters after trimming, cannot contain control characters, and is reused when its Unicode-normalized identity already exists.
- Each text or image History item accepts at most 20 distinct Tags. Attach, detach, rename, and confirmed Tag deletion preserve the History payload.
- Deleting a Tag removes its associations everywhere. Deleting History removes only its associations and leaves reusable Tags available.
- A Smart Collection stores a unique 1–64 character name and the original 1–512 character structured query. At most 100 definitions are stored in stable user order.
- Collections never store membership rows or payload copies. Opening or refreshing one dynamically executes its query through the ordinary search pipeline.
- A valid Collection that references a deleted Tag returns zero matches. A malformed stored query, unsupported query version, or candidate-provider failure returns no History and preserves the definition for edit/retry.

These controls are connected in the current branch, but the release record still keeps their GUI, accessibility, localization, persistence, cleanup, and error-path scenarios as **Not run** until a tester records direct evidence.

## Content Actions And OCR

Select a record and press `Command-K`, use its type icon, or choose actions from **More Actions**. Actions run locally and can be chained; for example, use **Decode Base64** followed by **Format JSON**. The result remains editable before you copy it, direct-paste it, or save it as a new derived record.

The action list is selected from the copied content type instead of showing every registered action. JSON, URL, Base64, JWT, timestamp, SQL, shell, plain text, raw images, and OCR text each receive a focused action set. For example, a raw image does not show JSON formatting, while OCR text is classified from the recognized text.

JWT inspection only decodes visible fields. The signature warning means the app does not verify the JWT signature or establish trust. Timestamp, URL, JSON, Base64, SQL, shell and text actions likewise only transform local clipboard text.

For image records, open details and select **Recognize Text**. OCR is manual and local. Edit the recognized text, then select **Save** to make it searchable and usable with content actions.

## AI Polishing And Translation

Open actions for textual content and choose **AI Polishing** or **AI Translation**. On first use, review the remote-processing disclosure: continuing sends only the current action text to DeepSeek; cancelling sends no request. Configure the model (default `deepseek-v4-flash`), translation target, and API key under **Settings → AI Text Tools**.

The API key is stored as a plaintext file under the app's Application Support directory with owner-only file permissions. This avoids Keychain access after relaunch but does not provide Keychain-equivalent protection. Existing Keychain credentials are not read, migrated, or deleted automatically; after updating, save the key once in the new local store.

Returned text opens in the normal editable result preview and can be copied, saved as a derived record, chained into another action, or pasted. Translation supports Simplified Chinese, Traditional Chinese, English, Japanese, and Korean targets. The preview shows provider-reported input/output/total tokens when available, otherwise it explicitly says usage is unavailable. Settings shows cumulative totals for the current model and all models.

## Restore Items

Selecting a history row always restores it to the clipboard. **Automatic Paste** is off by default; while it is off, use `Command-V` manually. If enabled and Accessibility permission is available, 粘易 returns focus to the previous app and sends `Command-V`. Use the row's **More Actions** menu to preview long text or images without pasting. Arrow keys move the inline selection, and `Enter` uses the same policy.

No Accessibility prompt appears at launch. Enable **Settings → General → Automatic Paste** when desired. If access is missing, use **Open System Settings**, grant access under **Privacy & Security → Accessibility**, and try again. Disabling the setting immediately returns both history items and action results to clipboard-only behavior. If the previous app is unavailable or macOS cannot send the paste command, the copied content remains on the clipboard for manual `Command-V`.

macOS does not provide a public, permission-free API that inserts pasteboard content into the focused control of every third-party app. Apple Events would require separate Automation permissions and application support, so 粘易 does not present it as an equivalent bypass.

## Manage Data

Use row actions to favorite, restore, or delete individual records. Tags do not protect History from retention, count, or storage cleanup; deleting History cascades only its Tag associations and leaves reusable Tags available. **Clear Text** removes text history from the main window without clearing Pinned Slots. **Settings → Clear All Data** asks for confirmation, atomically removes Smart Collections, History–Tag associations, Tags, and History from SQLite, then performs the existing best-effort cleanup of stored History images, token usage, all Pinned Slots, and proven slot-owned files.

## Settings

Settings are organized into **General**, **Privacy**, **AI Text Tools**, **Storage and Data**, and **About & Updates**. They include text/image recording toggles, Application Rules, sensitive-content filtering, launch-at-login preference backed by macOS Login Items, Dock icon preference, history retention days, text/image count limits, single-image size limit, total storage cap, DeepSeek model, translation target and credential controls, token statistics, and software update controls. The single-image size limit applies to new image captures, while cleanup runs on startup and uses the count and storage limits to bound local data growth.

General settings also include **Appearance** with **Follow System**, **Light**, and **Dark** options. Appearance changes apply immediately and persist across launches; following the system remains the default.

## About And Updates

Open **Settings → About & Updates** to view the running application name, version, and build number. The **Automatically check for updates** switch controls Sparkle's periodic checks. Use **Check for Updates…** to request a foreground check at any time; Sparkle's standard update interface reports whether an update is available and handles verification, installation, cancellation, and relaunch for a formally published update.

Automatic and manual checks request the fixed GitHub Pages appcast and may download GitHub-hosted release notes or an update package from GitHub Releases. These requests contain update metadata only. They do not upload clipboard history, copied text, images, content hashes, or app preferences, and the app does not query the GitHub Releases API to discover versions.

## Privacy Notes

Clipboard content stays on this Mac and is not uploaded by update checks, except for text you explicitly submit through AI Polishing or AI Translation, which is sent to DeepSeek after disclosure. Application Rules are local UserDefaults configuration; rule decisions and diagnostics do not include clipboard payloads and introduce no network request. Keep sensitive-content filtering enabled if you do not want recognized sensitive patterns stored locally, use **Don't Record** rules for applications whose observed clipboard changes should be skipped, and do not submit sensitive data remotely if you do not want it processed. Source attribution and sensitive detection are both best-effort, so release behavior should still be verified against your actual workflow before distribution.

Tag names, normalized identity keys, History associations, Smart Collection names, original queries, versions, and ordering stay in the local Application Support SQLite database. Collections contain no History payload copies or membership cache. This organization feature adds no network request, analytics, Keychain use, Accessibility request, automation permission, entitlement, or external storage.

The current release does not encrypt the local history database or app-managed image files. Use macOS account security and disk encryption such as FileVault if you need device-level protection for local files.
