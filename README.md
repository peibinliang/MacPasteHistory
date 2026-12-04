# 粘易

[简体中文](README.md) | [English](README_EN.md)

粘易是一款本地优先的 macOS 剪贴板历史与高频内容管理工具（当前版本 **v1.1.4**）。它常驻菜单栏，以轻量毛玻璃浮层呈现文本与图片时间线历史，内置 SQLite FTS5 全文检索、1–9 固定槽位、标签与智能集合、开发者内容动作、快捷键截图工作台（含截长图滚动拼接、标注打码、屏幕贴图置顶、多语种离线 OCR 与扫码），以及显式触发的 DeepSeek AI 润色与多语种翻译（含选中文本全局快捷键原地润色/翻译及自定义 Role Prompt）。

> 以下界面来自 Release 构建，内容均为合成示例数据，不包含真实剪贴板记录。

## 下载与安装

- **最新正式版**：前往 [GitHub Releases](https://github.com/peibinliang/MacPasteHistory/releases/latest) 下载 `MacPasteHistory-1.1.4-13.dmg`（Universal 通用架构，同时支持 Apple Silicon 与 Intel Mac），打开后将“粘易”拖入 `Applications`。
- **代码签名与首次打开说明**：`v1.1.4` 已由 `Developer ID Application: Guangzhou Yunhu Technology Co., Ltd (RB6HGK3K8S)` 签名并启用 Hardened Runtime 与 App Sandbox（暂未执行 Apple 公证）。首次从浏览器下载打开若遇 macOS 拦截，请在访达中右键应用选择“打开”，或在“系统设置 → 隐私与安全性”中点击“仍要打开”。
- **已安装旧版升级**：可通过“设置 → 关于与更新 → 检查更新…”由 Sparkle 自动更新，或直接下载最新 DMG 覆盖安装（从 `v1.1.0` 及更早 ad-hoc 版本升级后，开启“自动粘贴”的用户需最后一次重新勾选辅助功能权限，后续 Developer ID 更新将自动保持授权）。

## 界面预览

### 时间线式复制历史

![粘易时间线式复制历史界面](docs/release/screenshots/01-history-overview.png)

### 图片详情

![粘易图片历史详情界面](docs/release/screenshots/02-image-history.png)

### 设置与隐私控制

<table>
  <tr>
    <td width="50%"><img src="docs/release/screenshots/03-settings-controls.png" alt="粘易通用设置界面"></td>
    <td width="50%"><img src="docs/release/screenshots/04-local-privacy.png" alt="粘易隐私设置界面"></td>
  </tr>
</table>

## 已实现功能

### 文本与图片历史（后台异步采集）

- 自动记录纯文本以及 PNG、TIFF、JPEG 等常见图片内容，支持捕获从 Finder 复制的本地图片文件并自动生成缩略图
- 基于内容哈希合并重复记录，保留最近复制时间与来源应用；单次轮询固定来源与捕获上下文，并以亚秒级时间戳精确排列连续快速复制
- 全链路后台串行采集：图片归一化、缩略图生成、SHA-256 计算、敏感内容检测、内容分类与 SQLite 写入均在后台 `.utility` 队列完成，不阻塞主线程交互
- 内置 `ImageIO` 按显示像素下采样与双受限 `NSCache`（最多 200 张 / 32 MB 预览图缓存、64 个应用图标缓存），消除大图反复解码带来的内存峰值
- 所有剪贴板历史、图片与配置默认仅保存在当前 Mac；只有用户主动执行 AI 润色或翻译的文本才会发送给 DeepSeek

### 时间线、FTS5 全文搜索与结构化筛选

- 按“刚刚 / 今天 / 更早”组织时间线历史（`LazyVStack` 按需渲染），顶部提供最近来源应用快捷筛选栏
- 支持关键词搜索、文本/图片类型筛选、时间范围筛选与“仅看收藏”切换
- 支持结构化搜索语法：`app:`、`type:`、`fav:`、`before:`、`after:` 与 `tag:`，提供实时搜索建议、关键词高亮及可点击移除的条件标签芯片
- **Search V2（SQLite FTS5 trigram 索引）**：针对 3 个字符及以上的稳定字母/数字字面量，通过本机 FTS5 索引突破旧版 500 条候选窗口限制，按 `(最近复制时间, ID)` 复合游标以每页最多 2,000 条流式分页读取并逐页响应取消；短词、中文/混合脚本、Emoji、Unicode 规范化敏感词与模糊匹配自动走最新 500 条内的兼容召回路径；支持无剪贴板正文泄露的 FTS5 索引健康诊断与事务级重建
- 标签名含空格时可写作 `tag:"Design System"`；多个不同 `tag:` 条件按 `AND` 组合，Unicode 等价名称归并同一标签身份，无效或未闭合标签条件保留为可移除提示芯片，不会退化为全量放行
- 综合文本相关度、模糊匹配、复制时间、使用频次、收藏状态与来源应用进行混合排序，支持长文本详情、大图预览、分页加载、收藏保护与单条删除

### 标签（Tags）与智能集合（Smart Collections）

- 可从任意文本或图片历史行的更多操作菜单或详情页打开“管理标签”，完成创建/复用、绑定、移除、重命名与确认删除；标签名限 1–32 个用户可感知字符，单条历史最多关联 20 个不同标签
- 标签身份统一执行空白裁剪、Unicode 规范化与语言无关大小写折叠；删除标签仅移除标签及其关联关系，绝不删除历史内容本身
- 主面板“智能集合”栏支持新建、打开、编辑、上下调整顺序和确认删除集合；集合仅保存唯一名称（1–64 字符）、原始结构化查询（1–512 字符）与稳定排序（最多 100 个），不保存成员列表或历史内容副本
- 每次打开或刷新集合均动态复用普通搜索管线实时计算；引用已删除标签时返回零结果，查询损坏、未知查询版本或候选读取失败时严格 fail-closed 并保留集合定义供编辑修正

### 1–9 固定槽位（Pinned Slots）

- 主面板常驻 `1`–`9` 共九个固定槽位，可保存历史文本快照、槽位自有的独立历史图片副本，或直接编辑 1–100,000 字符的非空自定义文本
- 支持从历史记录菜单指派目标槽位；覆盖已占用槽位前必须确认并校验 revision，取消或并发状态变化不会覆盖原有快照
- 历史列表获得键盘焦点时可直接按数字键 `1`–`9` 快捷复用对应槽位；搜索框与文本编辑器内的数字输入不受影响
- “复制槽位”仅写入系统剪贴板，无需辅助功能权限；“粘贴槽位”沿用自动粘贴开关，未开启或未获授权时自动保留剪贴板内容并提示手动 `Command-V`
- 普通历史删除、保留天数、条数与容量清理均不会删除固定槽位及其自有图片；仅“清除全部数据”会一并清理全部槽位与槽位资产
- 可在“设置 → 通用 → 固定槽位快捷键”中为每个槽位独立启用和自定义全局快捷键（默认全部关闭），快捷键冲突独立提示且互不影响

### 开发者内容动作与本机离线 OCR

- 自动识别纯文本、图片、JSON、URL、Base64、JWT、时间戳、SQL、Shell 与 OCR 文本（单次分类检查上限 65,536 字符，避免超长单行正则回溯卡顿），并智能推荐匹配动作
- 可通过 `Command + K`、行内类型图标或更多操作菜单呼出动作命令面板：
  - **JSON**：4 空格缩进格式化、压缩（Minify）、语法校验、字符串转义 / 反转义
  - **URL**：Query 参数值百分号编码、严格解码、提取 Host 域名、解析并排序 Query 参数列表
  - **Base64**：文本或图片文件编码、标准解码、URL-Safe 解码、有效性校验（自动拦截非可打印二进制乱码）
  - **JWT / 时间戳 / SQL / Shell**：JWT Header & Payload 字段解码与过期状态检查（仅本地解析展示，不校验签名可信度）、秒/毫秒时间戳与本地时间/UTC/ISO 8601 双向转换及 5 种格式一键复制、SQL 格式化（保留注释）、Shell 安全参数转义
  - **常用文本处理**：去除首尾空白、移除空行、按行去重、合并为单行、转大写、转小写、包装为 Markdown 代码块
- 支持动作连续链式执行与语法高亮编辑，结果可直接复制、粘贴或另存为保留来源关联的派生历史记录（原记录保持不变）
- **本机图片文字识别（OCR）**：由用户按需主动触发，基于 macOS Vision 框架完全离线识别（启用自动多语种检测，支持简繁中、英、日、韩、法、德、西、葡、俄等语种）；结果支持校对编辑，保存后即可参与全文搜索与各类文本动作
- **快捷键区域截图、截长图拼接与图文提取工作台**：在“设置 → 截图与提取”按需开启主截图工作台（默认 `Control + Shift + Command + A`）、截图直达提取文字（默认 `Control + Shift + Command + O`）、截图直达 AI 翻译（默认 `Control + Shift + Command + T`）与截图直达截长图（默认 `Control + Shift + Command + S`）；复用 macOS 原生选区准星截图，支持 **截长图（滚动拼接，`⌘L` / `⌃⇧⌘S`）**（结合选区拖拽轨迹与跨屏像素级精定位在原位置开启穿透取景框与跟随滚到底部的实时长图预览窗，基于 `ScreenCaptureKit` `SCStream` 60 FPS 连续视频流与后台异步拼接管道捕获快速滚轮/触控板惯性快滑、滚动条拖拽及按键翻页，同时提供类 PixPin 的一键**自动滚动 / 暂停**与触底自动停止能力，自动剥离网页/聊天窗口固定顶底栏、忽略右侧滚动条滑块，支持单帧高达 90% 跨度的高速衔接与结束前尾帧兜底补齐，完成后自动载入工作台）、**Retina 非破坏性画布标注与马赛克脱敏**（矩形框、箭头、文字批注、`CIPixellate` 马赛克打码、6 色调色盘、3 档粗细及 `⌘Z` / `⇧⌘Z` 撤销重做；绘制马赛克后自动清空未打码旧识别结果并对打码图像重跑 OCR，防止隐私文本外发 AI）、**屏幕贴图置顶（Pin to Screen，`⌘P`）**（支持多张贴图同屏置顶、拖拽移动、滚轮/双指 `25%–300%` 缩放、三档透明度透视对比、悬停工具条与右键菜单）、自动二维码/条码识别与链接打开、可微调原文与即时切换语种的 AI 翻译对照卡片（默认简体中文，复用自定义翻译 Role Prompt）及“复制并粘贴回原应用”；按 `Esc` 取消、贴图置顶或仅查看译文不会触碰系统剪贴板与历史记录

### 快速恢复与可控自动粘贴

- 支持自定义全局快捷键呼出历史浮层（默认 `Command + Shift + V`），浮层可直接悬浮于全屏应用上方而不强制切换桌面空间
- **自动粘贴默认关闭**：单击记录、双击记录或按 `Enter` 会先安全写回剪贴板，关闭状态下提示手动 `Command + V`（无需任何系统隐私权限）
- 用户主动开启“自动粘贴”并授予辅助功能权限后，选择记录会自动切回前序外部应用并发送 `Command + V`；首次启动绝不主动索取辅助功能权限

### DeepSeek AI 文本润色与多语种翻译

- 在文本动作面板中提供显式触发的 **AI 润色**（默认模型 `deepseek-v4-flash`，可在设置中自定义与重置）与 **AI 翻译**（支持简体中文、繁体中文、英语、日语、韩语五种目标语言）
- **选中文本快捷原地润色与翻译**：在“设置 → AI 文本工具”中开启后，可在微信、浏览器或编辑器等任意输入框选中文本，按下全局快捷键触发原地 **AI 润色**（默认 `Control + Command + M`）或 **AI 翻译**（默认 `Control + Command + T`，默认译为英语，支持独立配置简中/繁中/英语/日语/韩语及自定义快捷键），并支持为两项能力**分别自定义角色提示词（Role Prompt）**（翻译提示词支持 `{{target_language}}` 占位符动态引用目标语言，留空或一键重置自动恢复默认提示词）；由应用读取选区（AX 优先、纯净 `Command + C` 兜底）、展示非抢占式悬浮进度胶囊、自动调用 DeepSeek 处理并在原窗口原地替换；完成后**自动恢复触发前原本的剪贴板内容，且中间过程不会记入剪贴板历史**（若等待期间窗口焦点切换则自动取消粘贴，杜绝跨窗口误贴）
- 首次发起请求前明确告知所选文本将发送至 DeepSeek 远程处理；拒绝授权不影响任何本地剪贴板与内容动作功能
- API Key 以仅当前用户可读写（`0600`）的本地配置文件原子保存在 Application Support 目录，重启或版本升级后不会触发钥匙串授权弹窗
- 在“设置 → AI”中按当前模型与全部模型汇总服务商报告的输入、输出与总 Token 用量；用量表仅统计数值，不保存原文或返回正文

### 隐私与安全控制

- 支持独立启用/停用文本或图片记录，也可一键暂停全部剪贴板捕获
- **应用规则（Application Rules）**：“设置 → 隐私”支持按应用名称与 Bundle ID 新增、编辑、启用/停用或移除规则（支持“使用上一个外部应用”一键填入），提供**记录**与**不记录**两种动作，未配置规则的应用默认记录；旧版应用黑名单升级时自动迁移为“不记录”规则
- 捕获管线严格按 **全局暂停 → 应用规则 → 敏感内容过滤 → 常规类型开关** 顺序执行，“记录”规则不会绕过敏感内容过滤或类型记录开关（因 macOS 剪贴板不公开写入进程，来源应用归因采用前台应用 best-effort 快照）
- **敏感内容过滤 V2 默认开启**：基于凭据赋值/Authorization 头、Luhn 银行卡校验、身份证校验位与上下文密钥规则精准跳过高置信度敏感文本，降低 UUID、哈希和常规长文本误判；首次关闭前会弹出本地未加密 SQLite 存储风险确认，随时可重新开启立即生效
- 全工程严格脱敏：日志与诊断报告绝不输出剪贴板正文、标签名或查询词

### 存储治理、个性化与自动更新

- 支持配置历史保留天数（默认 30 天，1–365 天）、文本条数上限（默认 1,000 条，100–5,000 条）、图片条数上限（默认 100 条，10–500 条）、单张图片上限（默认 20 MB）和图片总存储上限（默认 250 MB，最高 1 GB）
- 启动时及长时运行期间（每累计 50 次捕获或每间隔 30 分钟）自动在后台执行过期与超限清理，同步移除无引用的本地原图与缩略图（收藏记录受数量清理保护）
- 启动后异步执行数据库与图片目录一致性对账，仅自动重建可证明安全的缺失缩略图并清理超过 24 小时的应用临时文件
- 支持一次性清除全部本地历史、标签与关联、智能集合、图片、AI Token 统计、固定槽位及槽位自有图片（保留期与容量清理不会因记录带有标签而豁免该记录）
- 支持开机自启、显示/隐藏 Dock 图标、外观即时切换（跟随系统 / 浅色 / 深色）以及简体中文、繁体中文、英文三语界面
- 内置 Sparkle 2.9.2 自动更新（Ed25519 密码学验签），支持自动检查与手动“检查更新…”；更新请求仅访问固定的 GitHub Pages `appcast.xml` 与 GitHub Releases 资产，不上传任何本地数据

## 产品规划

粘易正从“剪贴板历史工具”持续演进为“本地优先的 macOS 内容工作台”，围绕捕获、检索、整理、转换、复用、自动化与隐私能力分阶段建设：

| 版本 | 定位 | 重点能力 | 当前状态 |
| --- | --- | --- | --- |
| V1.0.x | 核心稳定 | 捕获一致性、敏感检测 V2、存储一致性、后台异步采集、预览缓存、AI 润色与翻译 | 已发布（`v1.0.0` – `v1.0.6`） |
| V1.1.x | 高频内容管理 | 1–9 固定槽位、Tags、智能集合、应用规则、FTS5 全文检索、选中文本快捷润色与翻译（自定义 Role Prompt）、截图工作台与截长图/标注/贴图、Developer ID 正式签名 | 已发布（`v1.1.0` – `v1.1.4`） |
| V1.2 | Developer Clipboard | Snippet、模板变量、YAML/XML/IP/CIDR/Cron/cURL 动作、Paste Queue | 规划中 |
| V1.3 | Workflow Automation | Workflow、动作链保存、执行引擎、快捷键触发、导入导出 | 规划中 |
| V1.4 | AI & Privacy Platform | 多 AI Provider、OpenAI Compatible、Ollama、AI Actions、Privacy Vault、Temporary History、Backup/Restore | 规划中 |

完整功能说明与演进路线请参见：[V1.0 → V1.4 产品规划](docs/roadmap/V1.0-V1.4-PRODUCT_ROADMAP.md)。

## 系统要求

- macOS 14.0（Sonoma）或更高版本（Apple Silicon / Intel）
- 本地开发构建需安装 Xcode 与 [XcodeGen](https://github.com/yonaskolb/XcodeGen)
- 可选功能“自动粘贴”需在“系统设置 → 隐私与安全性 → 辅助功能”中授权粘易

## 本地构建

```bash
xcodegen generate
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  xcodebuild \
  -project MacPasteHistory.xcodeproj \
  -scheme MacPasteHistory \
  -destination 'platform=macOS,arch=arm64' \
  build
```

## 运行测试

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  xcodebuild \
  -project MacPasteHistory.xcodeproj \
  -scheme MacPasteHistory \
  -destination 'platform=macOS,arch=arm64' \
  test
```

## 隐私说明

剪贴板历史、图片、固定槽位、标签、智能集合、应用规则和设置默认仅存储在本机沙盒及 Application Support 目录。标签、智能集合与 FTS5 搜索索引均位于本机 SQLite 数据库内，不产生额外网络请求或系统权限。软件更新仅请求 GitHub 托管的固定 `appcast.xml`、发布说明与更新包，不携带任何剪贴板数据。AI 润色与 AI 翻译属于显式触发的远程能力，会在首次使用前提示，且仅向 DeepSeek 发送当前选中的文本。当前版本的本地 SQLite 历史数据库、图片文件与本地 API Key 配置文件未做应用层加密；如需设备级静态加密保护，请开启 macOS 账户保护与 FileVault。详见[隐私政策](docs/privacy-policy.md)与[用户指南](docs/user-guide.md)。

## 项目文档

- [更新日志（中文）](docs/changelog/CHANGELOG_ZH.md) | [Changelog (English)](docs/changelog/CHANGELOG.md)
- [V1.1.4 发布说明](docs/release/V1.1.4-release-notes.md) | [V1.1.3 发布说明](docs/release/V1.1.3-release-notes.md) | [V1.1.2 发布说明](docs/release/V1.1.2-release-notes.md) | [V1.1.1 发布说明](docs/release/V1.1.1-release-notes.md) | [V1.1 功能发布说明](docs/release/V1.1-release-notes.md)
- [当前功能与边界清单](docs/feature-list.md)
- [用户指南](docs/user-guide.md)
- [隐私政策](docs/privacy-policy.md)
- [开发文档索引](docs/README.md)
- [整体架构](docs/architecture/overall-architecture.md)
- [数据库设计（Schema V1–V7）](docs/database/schema.md)
- [产品规划 V1.0 → V1.4](docs/roadmap/V1.0-V1.4-PRODUCT_ROADMAP.md)
- [Release 准备指南](docs/release/RELEASE_PREP_GUIDE.md)
