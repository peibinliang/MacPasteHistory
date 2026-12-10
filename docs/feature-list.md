# 粘易功能与边界清单 / Feature & Boundary List

本清单描述当前 `main` 分支（`v1.1.4`，Build `13`）已上线的生产功能与安全边界。完整版本演进请参见 [更新日志（中文）](changelog/CHANGELOG_ZH.md) 与 [CHANGELOG (English)](changelog/CHANGELOG.md)。

This list summarizes production capabilities and safety boundaries shipped on `main` (`v1.1.4`, Build `13`). For version-by-version history, see [CHANGELOG (English)](changelog/CHANGELOG.md) and [更新日志（中文）](changelog/CHANGELOG_ZH.md)。

## Clipboard Capture & Performance / 剪贴板捕获与运行期性能

- Polls `NSPasteboard.general.changeCount` every 0.5s with one immutable `ClipboardCaptureContext` per observed change and subsecond timestamp ordering; image normalization, thumbnailing, SHA-256 hashing, sensitive-content checks, classification (capped at 65,536 chars), and SQLite persistence run on a serial `.utility` background queue. / 每 0.5 秒检测 `changeCount` 变化，单次捕获绑定不可变的来源与亚秒时间戳上下文；图片归一化、缩略图生成、SHA-256 计算、敏感内容检测、内容分类（上限 65,536 字符）与 SQLite 写入均在后台 `.utility` 串行队列执行。
- Uses `ImageIO` downsampling with a bounded `NSCache` (200 images / 32 MB preview cache, 64 app icons) and periodic runtime cleanup (every 50 captures or 30 minutes). / 采用 `ImageIO` 按需下采样与有界 `NSCache`（200 张 / 32 MB 预览缓存、64 个应用图标缓存），并在运行期每 50 次捕获或每 30 分钟自动执行保留期与配额清理。

## Search V2 & Structured Filtering / 全文搜索与结构化筛选

- Supports `app:`, `type:`, `fav:`, `before:`, `after:`, and `tag:` (including quoted `tag:"Design System"`), removable filter chips, and mixed relevance/recency/usage/favorite ranking. / 支持 `app:`、`type:`、`fav:`、`before:`、`after:` 与 `tag:`（含带空格引号语法）结构化过滤、可移除条件芯片与多维混合排序。
- Recalls `≥ 3`-character stable letter/digit literals across full History via SQLite FTS5 `trigram` index (`clipboard_history_fts`, Schema V7) in 2,000-row keyset pages with cancellation checks; short/CJK/Emoji/fuzzy queries use the newest-500 compatibility path. Includes payload-free index health diagnosis and transactional rebuild. / 通过 SQLite FTS5 `trigram` 索引按每页最多 2,000 条游标分页全库召回 `≥ 3` 字符稳定字母/数字字面量并逐页检查取消；短词、中文/混合脚本、Emoji 与模糊查询走最新 500 条兼容路径，并提供无正文泄露的索引诊断与事务重建。

## Pinned Slots / 固定槽位

- Exactly nine persistent slots, numbered 1–9 (Schema V5); an empty slot has no database row. / 固定提供 1–9 共九个持久槽位（Schema V5）；空槽位不保存数据库行。
- A slot stores an independent History text snapshot, a slot-owned History image copy, or trimmed non-blank custom text of 1–100,000 user-perceived characters. / 槽位可保存历史文本快照、槽位自有的历史图片副本，或 1–100,000 个用户可感知字符的非空自定义文本。
- Assigning to an occupied slot—including custom-text editing—requires confirmation and a matching revision; cancel or stale state preserves the old snapshot. / 向已占用槽位赋值（包括编辑自定义文本）必须确认并匹配 revision；取消或并发状态过期不会覆盖原快照。
- **Copy Slot** needs no Accessibility permission. **Paste Slot** uses the shared opt-in Automatic Paste policy and retains clipboard content for manual `Command-V` when unavailable. Optional per-slot global shortcuts are disabled by default. / “复制槽位”无需辅助功能权限；“粘贴槽位”沿用显式开启的自动粘贴策略，无法自动粘贴时保留剪贴板内容供手动 `Command-V`；每槽全局快捷键默认全部关闭。
- Ordinary History deletion and cleanup never own slot records or slot assets. Confirmed **Clear All Data** removes them. / 普通历史删除与清理不触碰槽位记录或自有资产；确认“清除全部数据”会一并删除。

## Tags / 标签

- **Manage Tags** is available from the More Actions menu and detail view of text and image History (Schema V6). It creates or reuses, attaches, detaches, renames, and confirm-deletes reusable Tags. / 文本和图片历史的更多操作菜单及详情页均提供“管理标签”（Schema V6），支持创建或复用、关联、移除、重命名和确认删除。
- Tag names are trimmed, control-character-free Unicode strings of 1–32 user-perceived characters. Canonically/compatibly equivalent and locale-independently case-folded forms share one identity. / 标签名去除首尾空白后须为 1–32 个用户可感知字符且不含控制字符；Unicode 规范/兼容等价及语言无关大小写折叠后相同的名称共用一个身份。
- Each History item accepts at most 20 distinct Tags. Deleting a Tag removes its associations but never its History payloads. / 每条历史最多关联 20 个不同标签；删除标签只移除标签及关联，不删除历史内容。
- Distinct repeated `tag:` tokens use AND semantics; invalid Tag tokens stay removable and never broaden the result. Tags never protect History from retention, count, storage cleanup, or explicit deletion. / 多个不同 `tag:` 按 AND 组合，无效标签 token 可移除且不放宽结果；标签不会豁免历史记录的常规清理。

## Smart Collections / 智能集合

- The main-panel bar supports create, open, edit, move up/down, and confirmed delete (Schema V6). Names are unique normalized strings of 1–64 characters; original queries are 1–512 characters; at most 100 definitions exist. / 主面板栏支持新建、打开、编辑、上下移动和确认删除（Schema V6）；名称经规范化后唯一且长度为 1–64，原始查询长度为 1–512，最多保存 100 个定义。
- Collections store a query, version, and stable order—not History IDs, membership rows, or payload copies. Opening or refreshing dynamically executes the shared search pipeline. / 集合只保存查询、版本和稳定顺序，不保存历史 ID、成员行或 payload 副本；每次打开或刷新都会动态执行共享搜索管线。
- Malformed stored queries, unsupported query versions, and candidate-provider failures fail closed with no History while preserving the definition for edit or retry. / 已保存查询损坏、查询版本不受支持或候选读取失败时均 fail closed 返回空结果，同时保留定义供编辑或重试。

## Developer Actions, Local OCR & Optional AI / 开发者动作、本地 OCR 与可选 AI

- Built-in local actions (`Command + K`) cover JSON (format/minify/validate/escape/unescape), URL (encode query value/decode/extract host/parse query), Base64 (encode text or image/decode/URL-safe decode/validate), JWT (local header/payload & expiry inspection without signature verification), Timestamp (5-variant conversion), SQL formatting, Shell argument quoting, and 7 text utilities, with chainable editable output and non-destructive derived History saving. / 内置动作面板支持 JSON、URL、Base64、JWT（仅本地解析不验签）、时间戳五格式互转、SQL 格式化、Shell 转义及 7 项常用文本处理，支持链式编辑与另存派生记录。
- On-device Vision OCR runs only on explicit user trigger (with automatic multilingual recognition across Chinese, English, Japanese, Korean, and major European languages). Opt-in Screenshot Workbench (`Control + Shift + Command + A`), Direct Screenshot OCR (`Control + Shift + Command + O`), Direct Screenshot AI Translation (`Control + Shift + Command + T`, Simplified Chinese default target), and Direct Long Screenshot (`Control + Shift + Command + S`) capture via macOS native crosshair selection without touching `NSPasteboard` or History unless the user explicitly copies or enables auto-copy, and include `ScreenCaptureKit`-backed 60 FPS `SCStream` Scrolling Long Screenshot (`⌘L`, with multi-display drag-hint + edge-refined pixel region locking, high-velocity manual flick tracking up to 90% single-frame shift, one-click Auto Scroll with automatic bottom detection, final-frame tail flush, sticky header/footer stripping, and right-edge scrollbar immunity up to 64,000 px), Retina vector/text/`CIPixellate`-mosaic annotations (with automatic OCR invalidation & mosaic-pixel redaction before AI translation), multi-window floating Pin-to-Screen (`⌘P`), local QR/barcode detection (`http/https`-only link opening), plus Powerbox-authorized PNG export. DeepSeek AI Polishing (`deepseek-v4-flash` default), opt-in Inline Selected-Text Polishing (`Control + Command + M` default) and Inline Selected-Text Translation (`Control + Command + T` default, English default target, both supporting customizable Role Prompts up to 4,000 characters and restoring the prior clipboard without polluting History), and AI Translation (Simplified/Traditional Chinese, English, Japanese, Korean) require explicit invocation and first-use remote disclosure, with owner-only (`0600`) local API key storage and payload-free Token usage accounting (Schema V4). / 图片 OCR 基于本机 Vision 按需离线多语种识别；默认关闭的快捷键区域截图工作台（`Control + Shift + Command + A`）、截图直达 OCR（`Control + Shift + Command + O`）、截图直达 AI 翻译（`Control + Shift + Command + T`，默认简体中文）与截图直达截长图（`Control + Shift + Command + S`）仅在点击复制或开启自动复制时才写入剪贴板与历史，内置基于 `ScreenCaptureKit` `SCStream` 60 FPS 连续帧流的截长图滚动拼接（`⌘L`，支持多屏选区像素级精定位、高速滚轮/触控板快滑与滚动条拖拽捕获、一键自动滚动与触底自动停止、结束前尾帧冲刷补齐、自动剥离固定顶底栏并忽略右侧滚动条，上限 64,000 px）、Retina 矩形/箭头/文字/`CIPixellate` 马赛克标注（打码后自动失效旧文本并对打码像素重跑 OCR 防止敏感文本外发 AI）、多实例桌面贴图置顶（`⌘P`）、本地二维码/条码识别（仅放行 `http/https` 链接打开）与沙盒 Powerbox 图片另存；DeepSeek AI 润色、默认关闭的选中文本快捷原地润色与快捷原地翻译（均支持最多 4,000 字符自定义角色提示词并自动恢复原剪贴板且不记入历史）及五语种翻译均需显式触发并经首次远程告知，API Key 保存在本地 `0600` 权限文件，Token 账本不保存原文或响应正文。

## Privacy, Capture Policy & Distribution / 隐私策略与分发签名

- Enforces **Global Pause → Application Rule (`Record` / `Don't Record`) → Sensitive Filter V2 → Normal Capture**; a `Record` rule never bypasses sensitive filtering or disabled content types. / 严格按“全局暂停 → 应用规则 → 敏感内容过滤 V2 → 常规捕获”顺序执行，“记录”规则不绕过敏感过滤或类型开关。
- `v1.1.6` Release artifacts are Universal (`arm64 + x86_64`), App-Sandboxed, Hardened-Runtime enabled, signed with `Developer ID Application` (`RB6HGK3K8S`), and updated via Ed25519-verified Sparkle 2.9.2 `appcast.xml` (Apple notarization is currently skipped and transparently disclosed). / `v1.1.6` 正式包为通用架构，启用 App Sandbox、Hardened Runtime 与 Developer ID 正式签名，并通过 Ed25519 验签的 Sparkle 2.9.2 分发更新（暂未执行 Apple 公证已在发布说明中透明披露）。
