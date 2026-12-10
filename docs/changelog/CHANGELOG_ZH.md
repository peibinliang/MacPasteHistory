# 更新日志（Changelog）

[简体中文](CHANGELOG_ZH.md) | [English](CHANGELOG.md)

本文档基于粘易（`com.peibin.MacPasteHistory`）代码库各模块实现、SQLite 迁移链（V1–V7）与正式发布标签整理，完整记录从 `v1.0.0` 到 `v1.1.6` 的版本演进、功能新增、架构优化、缺陷修复与隐私安全边界。

---

## 版本速览

| 版本 | 构建号 | 发布日期 | 核心里程碑 | 数据库 Schema |
| --- | --- | --- | --- | --- |
| **v1.1.6** | `16` | 2026-12-10 | 修复截长图 8 帧缓冲池停流与自动滚动抢鼠标/状态滞留、无损 `32BGRA` 原生清晰度与 `64,000 px` 扩容 | V7 |
| **v1.1.5** | `15` | 2026-12-04 | 截长图 60 FPS `SCStream` 高速连续流拼接、最高 90% 跨度多峰值梯度匹配与类 PixPin 一键自动滚动 | V7 |
| **v1.1.4-fix** | `14` | 2026-12-04 | 全局热键独占冲突检测、低冲突默认截图热键与自动迁移、双屏/外接 4K 截长图像素级坐标定位修复 | V7 |
| **v1.1.4** | `13` | 2026-12-04 | 快捷键截图工作台、截长图滚动拼接、画布标注与马赛克脱敏、屏幕贴图置顶、多语种 OCR/扫码及自定义 AI Role Prompt | V7 |
| **v1.1.3** | `12` | 2026-12-03 | 选中文本全局快捷键 AI 原地翻译（支持自定义快捷键与独立五语种目标语言） | V7 |
| **v1.1.2** | `11` | 2026-12-02 | 选中文本全局快捷键 AI 原地润色、原剪贴板无痕恢复、非抢占进度 HUD 与防误贴保护 | V7 |
| **v1.1.1** | `10` | 2026-12-01 | 接入 Apple Developer ID 正式签名、Hardened Runtime 与 Sparkle 嵌套组件重签 | V7 |
| **v1.1.0** | `9` | 2026-12-01 | 1–9 固定槽位、标签（Tags）、智能集合、应用规则、SQLite FTS5 Search V2 | V5 → V7 |
| **v1.0.6** | `8` | 2026-11-27 | 后台串行异步采集、`ImageIO` 下采样预览缓存、运行期定期清理、面板单实例复用 | V4 |
| **v1.0.5** | `7` | 2026-08-12 | DeepSeek 五语种 AI 翻译、本地仅属主可读写 API Key 存储（免钥匙串弹窗） | V4 |
| **v1.0.4** | `6` | 2026-08-12 | 跨版本签名身份校验门禁与通用化发布/Appcast 工具链 | V4 |
| **v1.0.3** | `5` | 2026-08-12 | 敏感内容检测 V2、不可变单次捕获上下文、亚秒时间戳、异步存储一致性对账、统一粘贴协调器 | V4 |
| **v1.0.2** | `4` | 2026-08-11 | 默认关闭的显式自动粘贴、DeepSeek AI 文本润色与本地 Token 统计、Universal DMG 安装包 | V4 |
| **v1.0.1** | `2` | 2026-08-11 | 可控敏感内容过滤开关与风险确认、关于与更新页、Sparkle 2.9.2 自动更新接入 | V3 |
| **v1.0.0** | `1` | 2026-08-10 | 首个版本：菜单栏时间线、文本/图片捕获、结构化搜索、开发者内容动作、本地 Vision OCR、多语言与外观 | V1 → V3 |

---

## 1.1.6（Build 16）— 2026-12-10

### 修复与优化（Fixed & Changed）

- **修复截长图满 8 帧停拼、自动滚动抢鼠标/状态滞留与长图模糊问题并扩容至 64,000 px**：修复 `SCStream` 回调中 `VTCreateCGImageFromCVPixelBuffer` 零拷贝引用叠加切片驻留导致 `queueDepth = 8` 缓冲池在第 8 帧耗尽停流的缺陷；移除自动滚动逐帧写入 `CGEvent.location` 导致的抢鼠标问题，新增周期性手势相位循环（防止虚拟滚动列表卸载节点后停滚）并在鼠标移向控制窗或移出选区时自动暂停且即时同步状态文案；全链路强制无损 `32BGRA` 像素格式、对齐整数点坐标消除 `4:2:0` 色度抽样与双线性插值模糊，工作台与剪贴板历史新增超长图高清原宽滚动浏览与短边分辨率保护，单张长图上限提升至 `64,000 px`。

---

## 1.1.5（Build 15）— 2026-12-04

### 优化与修复（Changed & Fixed）

- **截长图 60 FPS 高速连续流拼接与类 PixPin 自动滚动**：重构截长图底层采集为 `ScreenCaptureKit` `SCStream` `60 FPS` 连续视频流 + 后台异步拼接 Actor（替代原低频单帧轮询），升级 `ScrollingImageStitcher` 支持最高 `90%` 单帧跨度的多峰值粗细精配、纵向梯度特征加权、二级缓冲锚点桥接与完成前尾帧兜底补齐，彻底解决触控板/滚轮快速滑动漏截、表格/代码页误丢帧及拖动滚动条不触发拼接的问题；同时在截长图悬浮窗新增类 PixPin 的一键**“自动滚动 / 暂停滚动”**（支持触底自动识别停止与手动滚轮随时无缝接管）及自动跟随底部的实时预览体验。

---

## 1.1.4（Build 14，修复版）— 2026-12-04

### 修复（Fixed）

- **全局热键独占冲突检测与默认截图快捷键优化**：`SystemCarbonHotKeyBackend` 与 `CarbonShortcutRegistrationManager` 改用 `kEventHotKeyExclusive` 并新增 `CopySymbolicHotKeys` 系统热键冲突检测，彻底解决热键已被 macOS 系统或其他软件独占时仍静默显示“已启用”却无法触发的问题；将默认存在系统冲突风险的“区域截图工作台”与“截图直达 OCR”默认热键调整为 `Control + Shift + Command + A` 与 `Control + Shift + Command + O`（已启用 `1.1.4` 旧冲突默认值的配置在启动检测到冲突时自动平滑迁移），并在“设置 → 截图与提取”支持未启用状态下录制快捷键自动开启开关及启动期冲突提示。
- **截长图多显示器 / 外接 4K 屏坐标精确定位与工作台置顶激活**：在交互选区期间实时记录指针拖拽框与所在屏幕真实 `backingScaleFactor`（替代易受物理高 PPI 干扰的 PNG DPI 估算），为 `/usr/sbin/screencapture` 增加 `-o` 消除窗口截图阴影偏移，升级 `ScrollingRegionLocator` 为“拖拽框锚定 + 纵横双梯度 1:1 全分辨率边缘像素锁 + 多屏候选搜索”并修正 `ScreenRegionCaptureService` `pointPixelScale` / `scalesToFit` 配置，解决双屏负坐标及大面积纯色背景下截长图选区偏离的问题；同时优化无 Dock 菜单栏模式下 `ScreenshotWorkbenchPanel` 的置顶激活策略。

---

## 1.1.4（Build 13）— 2026-12-04

### 新增（Added）

- **快捷键区域截图工作台、截长图滚动拼接、画布标注/马赛克打码、屏幕贴图置顶与图文提取/AI 翻译**：在设置新增独立的“截图与提取”分类页，支持按需启用区域截图工作台（默认 `Control + Command + S`）、截图直达提取文字（默认 `Control + Command + O`）、截图直达 AI 翻译（默认 `Control + Shift + Command + T`，默认目标语言简体中文，复用自定义翻译 Role Prompt）与截图直达截长图（默认 `Control + Shift + Command + S`）；集成屏幕录制权限检测与系统设置引导、macOS 原生选区准星截图与临时文件即时销毁、基于 `ScreenCaptureKit` 的截长图滚动拼接（工作台 `⌘L` 或直达热键触发，智能锁定原选区并展示穿透虚线取景框与低内存下采样实时预览窗，自动剥离吸顶/吸底固定栏、忽略右侧滚动条滑块，完成后回流工作台）、Retina 归一化矢量标注与 `CIPixellate` 马赛克脱敏画布（支持矩形、箭头、行内文字批注、马赛克涂抹、`⌘Z`/`⇧⌘Z` 撤销重做及打码后隐私保护重算 OCR）、多实例桌面贴图置顶（`⌘P`，支持滚轮/双指 `25%–600%` 缩放、三档透明度透视对比、悬停工具条与右键菜单）、多语种自动检测离线 Vision OCR、二维码/条码自动识别（安全过滤仅允许打开 `http/https` 链接）、双栏可微调原文与即时切换语种重译的悬浮工作台、“复制并粘贴回原应用”以及剪贴板零污染隔离机制。
- **快捷润色与快捷翻译自定义角色提示词（Role Prompt）**：在“设置 → AI 文本工具”的“选中文本快捷润色”与“选中文本快捷翻译”中分别新增多行角色提示词编辑器（上限 4,000 字符，修改即时生效，留空自动回退默认提示词并支持一键恢复默认）；翻译角色提示词支持 `{{target_language}}` 占位符动态注入所选目标语言（未写占位符时自动补齐目标语言要求）。

---

## 1.1.3（Build 12）— 2026-12-03

### 新增（Added）

- **选中文本全局快捷键 AI 原地翻译**：
  - 在“设置 → AI 文本工具”新增默认关闭的“选中文本快捷翻译”模块，默认快捷键 `Control + Command + T`，默认目标语言为**英语（English）**，支持在简体中文、繁体中文、英语、日语、韩语间独立切换（不覆盖动作面板翻译目标语言），并提供与主面板、固定槽位 1–9 及快捷润色的四向双向快捷键冲突校验。
  - 通过 `InlineAIShortcutDescriptor` 参数化复用热键注册服务，并在 `InlineAIPolishCoordinator` 与 `InlinePolishHUDController` 中统一润色与翻译的单飞互斥、动态目标语言进度胶囊、敏感内容外发拦截、窗口焦点切换防误贴保护，以及触发前原剪贴板无痕恢复（中间过程不写入剪贴板历史）。

---

## 1.1.2（Build 11）— 2026-12-02

### 新增（Added）

- **选中文本全局快捷键 AI 原地润色**（`InlineAIPolishShortcutService`、`SelectedTextReader`、`InlineAIPolishCoordinator`）：
  - 在“设置 → AI 文本工具”新增默认关闭的“选中文本快捷润色”模块，默认快捷键 `Control + Command + M`，支持自定义录制、一键重置、与主面板及固定槽位快捷键双向冲突校验，以及辅助功能权限快捷引导。
  - 采用 **AX 直读优先 + 隔离事件源（`CGEventSource(.privateState)`）`Command + C` 兜底**读取选中文本，完整兼容原生 Cocoa 输入框以及微信、浏览器、Electron 等自定义编辑器，避免物理按住的 `Control` 键串扰，未检测到选区时自动跳过且绝不误发旧剪贴板。
  - 新增非抢占式顶部胶囊浮层（`InlinePolishHUDController` / `InlinePolishHUDView`），支持点击“取消”或再次按下快捷键中断请求；请求返回后校验前台窗口 PID 一致性，焦点切换时自动取消替换以防跨窗口误贴；开启“过滤敏感内容”时自动拦截高置信度密钥/密码/银行卡选区外发。
  - 新增 `PasteboardSnapshotter` 并扩展 `ClipboardRestorationState` 引用计数抑制作用域与 `changeCount` 水位控制，确保选区读取与原地替换后完整恢复触发前原本的剪贴板内容，且中间过程绝不写入剪贴板历史。

### 修复（Fixed）

- 修复 `SystemCarbonHotKeyBackend` 未按热键签名与已注册 ID 过滤事件的问题，使多组全局快捷键服务并存时互不吞噬按键事件。

---

## 1.1.1（Build 10）— 2026-12-01

### 变更（Changed）

- **Developer ID 正式代码签名**：Release 构建切换为 `Developer ID Application: Guangzhou Yunhu Technology Co., Ltd (RB6HGK3K8S)` 手动签名，开启 Hardened Runtime（`ENABLE_HARDENED_RUNTIME = YES`）与安全时间戳（`--timestamp`），同时完整保留 App Sandbox 沙盒权限；Debug 构建保持本机开发签名，不依赖分发证书。
- **Sparkle 嵌套辅助组件统一重签**：新增构建后脚本 `scripts/sign-embedded-sparkle.sh`，按内部到外部顺序使用同一 Developer ID 身份重签 `Sparkle.framework` 内的 `Installer.xpc`、`Downloader.xpc`（保留 entitlements）、`Autoupdate`、`Updater.app` 及框架本体，消除 SwiftPM 默认嵌入时的 ad-hoc 嵌套签名。
- **跨版本辅助功能权限保持**：从 `v1.1.0` 及更早 ad-hoc 版本升级到 `v1.1.1` 后，开启“自动粘贴”的用户只需在“系统设置 → 隐私与安全性 → 辅助功能”中最后重新勾选一次，后续同 Team ID（`RB6HGK3K8S`）的更新即可持续保留授权（本版本暂未执行 Apple 公证，首次从浏览器打开 DMG 时仍需右键“打开”或在“隐私与安全性”中确认“仍要打开”）。

---

## 1.1.0（Build 9）— 2026-12-01

### 新增（Added）

- **固定槽位（Pinned Slots，Schema V5）**：
  - 主面板新增 `1`–`9` 共九个固定槽位（`PinnedSlotRepository`、`PinnedSlotsViewModel`），支持保存历史文本快照、槽位自有的独立历史图片副本（`PinnedSlotImageStorage`），或直接编辑 `1`–`100,000` 个字符的非空自定义文本。
  - 向已占用槽位赋值或覆盖自定义文本前需经用户确认并校验 revision，取消或状态过期不会覆盖原快照。
  - 历史列表获得焦点时可直接按数字键 `1`–`9` 快捷复用对应槽位；搜索框与编辑器输入数字时互不干扰（`MainPanelKeyboardPolicy`）。
  - 支持在“设置 → 通用 → 固定槽位快捷键”中为 1–9 槽位独立启用与录制全局快捷键（`PinnedSlotShortcutService`），默认全部关闭，冲突提示仅作用于对应槽位。
- **可复用标签（Tags，Schema V6）**：
  - 文本与图片历史行的更多菜单及详情页新增“管理标签”（`HistoryTagManagementView`），支持创建/复用、绑定、解绑、重命名与确认删除标签；单个标签名限 `1`–`32` 个用户可感知字符，单条历史最多关联 `20` 个不同标签。
  - 统一通过 `UnicodeIdentityNormalizer` 执行空白裁剪、Unicode 规范化与语言无关大小写折叠；删除标签仅移除标签与关联关系，绝不删除历史记录正文或图片。
  - 结构化搜索新增 `tag:Work` 与带空格引号语法 `tag:"Design System"`，多个不同 `tag:` 条件按 `AND` 求交集；无效或未闭合的 `tag:` 词元保留为可移除提示芯片，不会退化为全量放行。
- **智能集合（Smart Collections，Schema V6）**：
  - 主面板新增智能集合栏，支持新建、打开、编辑、上下调整顺序与确认删除；名称唯一（`1`–`64` 字符），保存原始结构化查询（`1`–`512` 字符），最多保存 `100` 个集合（`SmartCollectionRepository`）。
  - 集合不冗余存储成员 ID 或剪贴板正文副本；每次打开或刷新均动态执行与普通搜索一致的 `SearchQueryParser` → `SearchFilterMerger` → `SearchCandidateProvider` → `SearchRanker` 管线，损坏查询或未知查询版本遵循 fail-closed 返回空结果并保留定义供修改。
- **应用规则（Application Rules）**：
  - “设置 → 隐私”将原应用黑名单升级为细粒度应用规则（`ApplicationRule`、`CapturePolicy`），支持按 Bundle ID 与应用名称添加、编辑、启用/停用、删除规则，并提供**记录**与**不记录**两种动作及“使用上一个外部应用”快捷填入；未命中启用规则的应用默认记录。
  - 固定按 **全局暂停 → 应用规则 → 敏感内容过滤 → 常规类型开关** 顺序评估，“记录”规则不会绕过敏感内容过滤或文本/图片记录开关；旧版黑名单自动幂等迁移为“不记录”规则并保留降级兜底键。
- **本地全文检索 Search V2（SQLite FTS5，Schema V7）**：
  - 新增外部内容虚拟表 `clipboard_history_fts`（`trigram` 分词器 + 增删改同步触发器），针对 `≥ 3` 字符的稳定字母/数字字面量突破旧版最新 500 条候选窗口限制，按 `(last_copied_at, id)` 复合游标以每页最多 `2,000` 条流式分页召回并逐页响应任务取消。
  - 短词、中文/混合脚本、Emoji、Unicode 规范化敏感词及纯模糊匹配自动走最新 `500` 条兼容召回路径（`SearchRecallPlanner`）；用户输入经 `FTSLiteralQueryEncoder` 字面量编码，绝不直接拼接执行原始 `MATCH` 语法。
  - 新增无剪贴板正文泄露的 FTS5 索引健康诊断与事务级重建能力（`FTSIndexHealthService`），失败或取消自动回滚，不影响主表权威历史。

### 变更（Changed）

- **数据隔离与清理边界**：固定槽位独立于普通历史删除、保留天数、条数与容量清理（`PinnedSlotImageReconciliationService`）；标签同样不会豁免历史记录的常规过期/超限清理；用户确认“清除全部数据”时，在单事务中原子清除智能集合、标签关联、标签与剪贴板历史，并同步清理固定槽位、图片文件与 AI Token 统计（`ClipboardDataClearService`）。

### 修复（Fixed）

- 统一 `DatabaseConnection.operationLock` 与 `TagRevisionRegistry` 加锁顺序，并为 `PinnedSlotRepository`、`HistoryTagRepository`、`SmartCollectionRepository` 补齐连接级同步保护，消除后台采集与前台标签操作并发时的死锁与 SQLite 语句竞争。
- 修复单实例历史浮层隐藏后重新打开时，在途搜索被取消或超首页排序分页结果被裁剪导致无法继续翻页的问题；修复跨 19 字符秒级旧时间戳与微秒级新时间戳的复合游标分页精度。

### 安全与隐私（Security）

- 新增的标签、智能集合、应用规则与 FTS5 索引均严格保存在本机沙盒目录，不产生任何网络请求，不新增系统权限或 Entitlements，日志与诊断信息绝不输出剪贴板正文、标签值或搜索词。

---

## 1.0.6（Build 8）— 2026-11-27

### 新增（Added）

- **下采样预览图缓存（`PreviewImageCache`）**：基于 `ImageIO` 按显示像素尺寸直接下采样解码，结合条数（200 张）与字节上限（32 MB）双受限的 `NSCache` 缓存列表缩略图、详情大图与来源应用图标（64 个），消除大图重复全分辨率解码造成的内存暴涨。
- **只读异步列表快照加载与运行期定期清理**：新增 `DatabaseHistoryListSnapshotLoader` 异步加载首屏历史快照；`ClipboardMonitor` 新增运行期定期清理控制器，每累计捕获 `50` 次或每间隔 `30` 分钟自动在后台执行一次 `DataCleanupService`，避免菜单栏长时驻留后超限数据堆积。

### 变更（Changed）

- **全链路后台串行剪贴板采集**：定时轮询检测到 `NSPasteboard.changeCount` 变化后，将图片格式归一化、缩略图生成、SHA-256 计算、敏感内容检测、内容分类与 SQLite 写入全部移入 `.utility` 串行后台队列；`ClipboardReader` 与 `ImageStorageService` 统一改为线程安全的 `ImageIO` 实现。
- **单实例浮层生命周期与懒加载列表**：`AppDelegate` 复用单一 `ClipboardHistoryViewModel` 与 `HistoryPanelWindow`，隐藏浮层时抑制后台通知引发的无效重查并自动裁剪回首页大小；`HistoryTimelineView` 切换为 `LazyVStack`。

### 修复（Fixed）

- 修复携带 `SearchToken` 条件芯片时编辑或缩短搜索文本触发的 `String.Index` 越界崩溃。
- 修复 `ContentClassifier` 在处理 `200 KB+` 超长单行文本时因正则回溯导致的数秒主线程卡死与 `1 GB+` 内存尖峰（引入 65,536 字符分类检查上限与常数级预览截断）。
- 修复 App Sandbox 下切换界面语言后重启失败的问题（`AppRelauncher`）、模态确认弹窗弹出时主浮层误关闭的问题，以及空状态页“打开设置”按钮未连接的问题。

---

## 1.0.5（Build 7）— 2026-08-12

### 新增（Added）

- **DeepSeek 多语种 AI 翻译（`AITextTranslationAction` / `AITextTranslationService`）**：支持显式触发将所选文本翻译为**简体中文、繁体中文、英语、日语、韩语**，持久化目标语言偏好，复用首次远程处理披露、可取消请求、可编辑预览结果以及服务商返回 Token 统计。

### 变更（Changed）

- **免钥匙串弹窗的本地 AI 凭据存储（`AICredentialStore`）**：将默认 DeepSeek API Key 存储路径调整为 Application Support 下仅当前用户可读写（`0600`）的原子写入本地配置文件，避免每次应用更新或重签后触发 macOS 钥匙串授权弹窗。

---

## 1.0.4（Build 6）— 2026-08-12

### 新增（Added）

- 新增跨版本签名身份校验脚本（`verify-release-update-identity.sh`），在公开发布前校验 Bundle ID、Team ID、Designated Requirement、Hardened Runtime 与公证状态。

### 修复（Fixed）

- 参数化正式更新打包与 Sparkle `appcast.xml` 生成校验脚本，移除早期 `1.0.2` 硬编码门禁，并明确区分 ad-hoc 构建与 Developer ID 构建对辅助功能权限跨更新继承的差异。

---

## 1.0.3（Build 5）— 2026-08-12

### 新增（Added）

- **敏感内容检测器 V2（`SensitiveContentDetector`）**：拆分为凭据赋值/Authorization 头、Luhn 校验银行卡号、校验位身份证号、上下文密钥与本地用户规则扩展接口，输出结构化类别、置信度与安全原因码，仅在高置信度命中时拦截落盘，大幅降低普通 UUID、Git SHA 与长技术文本误判。
- **异步存储一致性对账（`StorageReconciliationService`）**：启动后在后台核对 SQLite 图片记录与本地原图/缩略图文件，具备规范路径、符号链接逃逸、文件属主、引用关系与 24 小时临时文件龄期多重安全门禁，仅在原图完好时自动补建缺失缩略图。
- **统一类型化粘贴协调器（`PasteCoordinator`）**：统一历史列表与内容动作面板的“仅复制 / 自动粘贴 / 权限缺失回退 / 取消 / 精确单次使用计数”行为。

### 变更与修复（Changed & Fixed）

- 单次剪贴板轮询在入口生成不可变的 `ClipboardCaptureContext`（固定来源应用与捕获时间戳）贯穿隐私检查、落盘与事件汇总；新增亚秒级时间戳存储并向下兼容秒级旧记录，解决同一秒内连续复制排序错位问题。
- 重构搜索与列表协作者，杜绝过期异步搜索任务覆盖最新结果；修复 AI 润色完成后或清除全部数据后设置页 Token 汇总未即时刷新的问题。

---

## 1.0.2（Build 4）— 2026-08-11

### 新增（Added）

- **默认关闭的可选自动粘贴（`AutomaticPastePolicy`）**：默认采用零权限剪贴板恢复并提示手动 `Command-V`；用户主动开启“自动粘贴”后才引导授予辅助功能权限，并在未授权时优雅回退至剪贴板恢复。
- **DeepSeek AI 文本润色与本地 Token 账本（Schema V4）**：新增显式触发的 `AITextPolishingAction`（默认模型 `deepseek-v4-flash`，可自定义）、首次远程发送隐私告知、可取消流转与 `ai_token_usage` 本地用量统计表（仅记录输入/输出/总 Token，不存原文与响应内容）。
- **Universal DMG 安装器**：新增带 `/Applications` 快捷方式与 `.sha256` 校验文件的通用架构（`arm64 + x86_64`）DMG 打包脚本。

### 修复（Fixed）

- 统一历史行内快捷动作与完整动作面板的适用性判断策略（`ContentActionSuitabilityPolicy`），确保 URL 记录仅推荐 URL 专属动作，纯文本保留 AI 润色与翻译入口。

---

## 1.0.1（Build 2）— 2026-08-11

### 新增（Added）

- **可控敏感内容过滤开关**：默认开启敏感内容过滤；在“设置 → 隐私”中首次关闭前弹出风险确认（提示密码/令牌等可能写入本机未加密 SQLite 历史库），随时可重新开启立即生效。
- **关于与更新 & Sparkle 2.9.2 自动更新**：新增“设置 → 关于与更新”页面展示当前版本与构建号，接入 Sparkle 2.9.2（Ed25519 签名校验 + XPC 服务沙盒适配），支持自动检查与手动“检查更新…”。

### 修复（Fixed）

- 修复关闭敏感内容过滤后复制多行 `curl` 命令、含中文/URL/引号/Emoji 的长技术文档被误拦截的问题；开启过滤时也不再单纯以文本长度判定为敏感内容。

---

## 1.0.0（Build 1）— 2026-08-10

### 新增（Added）

- **菜单栏常驻与全屏悬浮时间线面板**：支持自定义全局快捷键（默认 `Command + Shift + V`）在当前桌面或全屏应用上方唤出非抢占式毛玻璃浮层（`HistoryPanelWindow`），按“刚刚 / 今天 / 更早”分组展示历史，并提供最近来源应用快捷筛选栏、键盘上下导航、`Enter` 恢复/粘贴、单击/双击交互与收藏保护。
- **文本与图片本地剪贴板历史（Schema V1–V2）**：自动捕获纯文本及 PNG、TIFF、JPEG 与 Finder 复制的本地图片文件，基于内容哈希去重并刷新最近复制时间与来源应用；原图与缩略图保存在本机 Application Support 目录，SQLite 仅保存元数据与相对路径。
- **结构化搜索与混合排序（Schema V3）**：支持关键词检索及 `app:`、`type:`、`fav:`、`before:`、`after:` 结构化语法、自动补全建议、可移除条件芯片与关键词高亮，综合文本匹配度、模糊匹配、时间新旧、使用频次、收藏状态与来源应用计算排序得分（`SearchRanker`）。
- **智能内容识别与开发者内容动作面板（`Command + K`）**：
  - 自动识别纯文本、图片、JSON、URL、Base64、JWT、时间戳、SQL、Shell 与 OCR 文本（`ContentClassifier`）；
  - 内置 JSON（4 空格格式化、压缩、校验、转义、反转义）、URL（Query 参数编码、解码、提取 Host、解析 Query 参数）、Base64（文本/图片编码、标准解码、URL-Safe 解码、校验）、JWT（Header/Payload 本地解码与过期状态提示，不验签）、时间戳（秒/毫秒/ISO 8601/本地时间/UTC 双向转换与多格式一键复制）、SQL 格式化（保留注释）、Shell 参数安全转义，以及 7 项常用文本处理（去首尾空白、去空行、按行去重、单行化、大写、小写、Markdown 代码块包装）；
  - 支持连续链式执行动作、语法高亮编辑预览，并可将结果复制、直接粘贴或另存为保留来源关联的派生历史记录（不覆盖原记录）。
- **本机离线图片 OCR（macOS Vision）**：对图片记录按需手动触发文字识别（`OCRService`），校对保存后即可直接参与历史搜索与后续文本内容动作。
- **存储配额治理、个性化与多语言**：支持保留天数、文本/图片条数上限、单图体积上限、总图片存储上限、开机自启（`SMAppService`）、显示/隐藏 Dock 图标、外观模式（跟随系统 / 浅色 / 深色即时切换）及简体中文、繁体中文、英文三语界面。

---

## 数据库 Schema 演进对照（`MigrationManager`）

| Schema 版本 | 迁移名称 | 引入版本 | 主要表 / 索引结构 |
| --- | --- | --- | --- |
| **V1** | `create_clipboard_history` | v1.0.0 | 创建 `clipboard_history` 主表（文本/图片元数据、哈希、来源应用、收藏、时间戳及基础索引） |
| **V2** | `add_image_format_to_clipboard_history` | v1.0.0 | 为 `clipboard_history` 增加 `image_format` 字段记录归一化图片格式 |
| **V3** | `enhanced_search_content_actions` | v1.0.0 | 扩展检测类型、OCR 状态与文本、可搜索文本、使用次数、派生记录父 ID 与动作链元数据 |
| **V4** | `create_ai_token_usage` | v1.0.2 | 创建 `ai_token_usage` 表，按模型累计输入/输出/总 Token（不含原文与响应内容） |
| **V5** | `create_pinned_slots` | v1.1.0 | 创建 `pinned_slots` 表，持久化 1–9 号固定槽位独立快照与 revision |
| **V6** | `create_tags_and_smart_collections` | v1.1.0 | 创建 `tags`、`clipboard_history_tags`（级联关联表）与 `smart_collections` 表 |
| **V7** | `create_fts5_search_index` | v1.1.0 | 创建 `clipboard_history_fts`（FTS5 `trigram` 外部内容虚拟表）及增删改同步触发器，`PRAGMA user_version = 7` |
