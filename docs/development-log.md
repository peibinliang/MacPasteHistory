# Development Log

## 2026-12-10

### V1.1.6（Build 16）正式构建、签名打包与发布

- 基于提交 `fd2cfc8` 构建 Universal Release `1.1.6 (16)`（`Developer ID Application: Guangzhou Yunhu Technology Co., Ltd (RB6HGK3K8S)` 签名，完整保留 Hardened Runtime、App Sandbox 与 Sparkle 嵌套辅助组件签名），产出并校验 `MacPasteHistory-1.1.6-16.dmg`（SHA-256 `73f2516cdcd1fb2d4bf180bd197160fccbc22764810ffb8345ffa060b233825e`，应用树摘要 `cb575fa33b071f008f1900130969f9a71af1d06b5e2570ca8a3b4ebb6013d29a`）与 `MacPasteHistory-1.1.6-16.zip`（SHA-256 `736f5723facbdd28bebd61d7dacb22229653901960ea0cb57d973887f69fe772`）。
- 创建并推送标签 `v1.1.6`，发布 GitHub Release 五项资产，并通过钥匙串 Ed25519 私钥签署与密码学验签更新公开 `docs/appcast.xml`。

### 修复截长图拼接满 8 帧后 `SCStream` 缓冲池耗尽卡死问题并提升最大长图高度至 64,000 px

- **问题现象**：`1.1.5` 截长图拼接到第 `8` 帧（`已拼接 8 帧`）后不再继续拼接后续滚动内容。
- **根因分析**：
  - `SCStreamConfiguration.queueDepth` 上限为 `8`（底层维护固定 8 个 `IOSurface` / `CVPixelBuffer` 缓冲池）；`RegionStreamOutputBridge` 原调用 `VTCreateCGImageFromCVPixelBuffer` 创建零拷贝 `CGImage`，其 `CGDataProvider` 会强持有底层 `CVPixelBuffer`，而 `ScrollingImageStitcher` 通过 `cgImage.cropping(to:)` 保存 `middleStrips` 切片时继续强持有父级 `CGImage`。当累计拼接至第 `8` 帧（首帧 PNG + 7 段 `middleStrips` + 1 帧 `pendingStep`）时，`SCStream` 的 8 个缓冲池槽位被全部永久占满，`replayd` 因无空闲缓冲停止推送任何新帧；
  - 此外，Retina / 4K 高分屏下原 `defaultMaxOutputPixelHeight = 24_000` 仅约 8–9 屏，且超长图若超过 Metal 2D 纹理上限（`16,384 px`）在 SwiftUI 预览中存在空白风险。
- **修复方案与涉及文件**：
  - 缓冲池即时解耦释放（`ScreenRegionCaptureService.swift`）：移除 `VTCreateCGImageFromCVPixelBuffer`，新增 `makeDetachedCGImage(from:)` 在 `didOutputSampleBuffer` 回调内只读锁定 `CVPixelBuffer` 将扫描线拷贝为独立堆内存 `CGImage` 后立即解锁归还缓冲池，确保 `SCStream` 缓冲池恒定零滞留；
  - 独立切片压缩、64,000 px 高度上限与 Metal 安全预览（`ScrollingImageStitcher.swift`、`ScrollingCaptureSessionController.swift`、`ScreenshotWorkbenchViewModel.swift`）：提交切片时转为紧凑独立位图立即释放整帧原图内存，将单张长图最大高度由 `24,000 px` 提升至 `64,000 px`，为悬浮预览与工作台展示增加 Metal 纹理安全尺寸保护（导出/复制仍保留 100% 原始全分辨率），并在滚动期间加入 `220ms` 流停滞自动快照兜底看门狗；
  - 修复自动滚动抢占鼠标指针、移出选区状态滞留与非激活悬浮窗点击问题（`ScrollingAutoScroller.swift`、`ScrollingCaptureSessionController.swift`）：移除逐帧对 `CGEvent.location` 的强制赋值，仅在启动瞬间避开 HUD 安全落位一次；按 `Began → Changed → Ended` 周期循环发送连续滚动相位，避免飞书/Notion/聊天等虚拟列表卸载旧 DOM 节点后滚动锁死；鼠标移入 HUD 或移出选区后自动平滑暂停并即时将状态从“自动滚动中”同步回“已拼接 X 帧”，同时为 `NonActivatingControlPanel` 启用 `acceptsFirstMouse` 首次点击直达响应；
  - 提升长截图原生清晰度与长图预览可读性（`ScreenRegionCaptureService.swift`、`ScrollingRegionLocator.swift`、`ScrollingImageStitcher.swift`、`PreviewImageCache.swift`、`ScreenshotWorkbenchView.swift`、`ScreenshotAnnotationCanvasView.swift`）：全路径统一显式指定无损 `kCVPixelFormatType_32BGRA`（替代 `ScreenCaptureKit` 默认有损 `4:2:0` YUV 视频采样）并关闭 `scalesToFit` 双线性重采样，将 `sourceRect` 对齐整数逻辑点消除 `0.5pt` 亚像素模糊，全尺寸合成采用整数坐标与 `.none` 零插值拷贝；同时为工作台长图开启原宽纵向滚动高清浏览，并为历史面板 `PreviewImageCache` 补齐极端长宽比短边清晰度保留；
  - 回归验证（`ScrollingScreenshotTests.swift`）：新增 `kCVPixelBufferPoolAllocationThresholdKey = 8` 真实受限缓冲池连续拼接 `24` 帧回归测试（含 BGRA 色彩通道一致性校验）及自动滚动 HUD 避让挂起断言，12/12 项截长图单测全部通过。

## 2026-12-04

### V1.1.5（Build 15）正式构建、签名打包与发布

- 基于提交 `da58183` 构建 Universal Release `1.1.5 (15)`（`Developer ID Application: Guangzhou Yunhu Technology Co., Ltd (RB6HGK3K8S)` 签名，完整保留 Hardened Runtime、App Sandbox 与 Sparkle 嵌套辅助组件签名），产出并校验 `MacPasteHistory-1.1.5-15.dmg`（SHA-256 `792520b2767da45a5b1b60546e8add37bb7f08c73156bb5505668139050976dd`，应用树摘要 `d11188f4c33f0d67023606f1178a90fe5dcc88962b53073a2bc136c743caaa6f`）与 `MacPasteHistory-1.1.5-15.zip`（SHA-256 `e1e08de57617f505de6861c99e802d1ce3318f598ab954ac57792734c169e28b`）。
- 创建并推送标签 `v1.1.5`，发布 GitHub Release 五项资产，并通过钥匙串 Ed25519 私钥签署与密码学验签更新公开 `docs/appcast.xml`。

### 升级截长图高速滑动 60 FPS 连续流拼接引擎与类 PixPin 自动滚动体验

- **问题现象**：快速滚动鼠标滚轮或触控板惯性快滑时，截长图容易出现断层告警（“滑动过快”）或点击完成时底部内容截不全。
- **根因分析**：
  - 原采集链路仅在收到 `.scrollWheel` 事件后按 `90ms` 节流调用单帧 `SCScreenshotManager.captureImage`（每次重复查询全系统 `SCShareableContent` 并在主线程重绘整张预览长图），实际帧率仅 `4–7 FPS（150–250ms/帧）`，快速滑动时两帧位移轻易超过视口高度导致丢失重叠区，且拖拽滚动条或按键翻页无法触发抓帧；
  - 原 `ScrollingImageStitcher` 粗搜以步长 `2` 仅保留单一峰值（偶遇奇数像素位移与锐利文字边线会漏掉最优解），且反向滚动判定先于正向得分比较（在表格/代码/卡片等半周期结构下可能把正常下滑帧误判为 `.unchanged` 丢弃）；
  - 点击“完成”时直接取消了延迟采样任务，未冲刷暂存微移帧或补抓静止尾帧，导致快速滑到底部立即完成时缺失末尾画面。
- **优化方案与涉及文件**：
  - 60 FPS 连续流采集（`ScreenRegionCaptureService.swift`）：新增 `startRegionStream` 基于 `SCStream`（`60 FPS`、`queueDepth = 8`、`VTCreateCGImageFromCVPixelBuffer` 零拷贝转换）仅在会话启动时查询一次窗口过滤并在独立高优队列持续推送变化帧，天然覆盖触控板高速惯性滑动、滚轮快滑、拖动滚动条与键盘翻页。
  - 高速抗混叠拼接算法（`ScrollingImageStitcher.swift`）：采用 `192 → 48` 灰度桶 + `[1, 2, 1]/4` 纵向平滑粗搜 + 多局部极值峰值 `1px` 精搜（引入纵向边缘梯度权重消除竖线/空白区歧义），单帧最大可衔接跨度提升至视口滚动区的 `90%`；修复正反向得分对比优先级；引入 `pendingStep` 二级滚动锚点聚合微移并在突发快滑时自动晋升桥接，彻底消除碎片切片与末尾丢像素。
  - 类 PixPin 自动滚动与尾帧兜底（`ScrollingAutoScroller.swift`、`ScrollingCaptureSessionController.swift`、`ScrollingCaptureHUDView.swift`、`Localizable.strings`）：新增后台 `ScrollingStitchSessionWorker` Actor 异步拼接与 `110ms` 预览节流；侧边控制面板新增**“自动滚动 / 暂停滚动”**一键切换（基于 `CGEvent` 像素级平滑滚动、跨屏坐标换算、触底自动检测停止，用户手滑滚轮时自动无缝接管）与实时跟随底部的长图预览；点击“完成”时主动补抓最终静止快照并执行 `flushPending()` 确保首尾完整。
- **回归验证**：在 `ScrollingScreenshotTests` 新增 `87%` 单帧奇数像素极限快滑、半周期表格防丢帧、微移聚合桥接快滑与尾帧冲刷、多屏自动滚动坐标换算及 60 FPS 流式会话尾帧补齐共 5 项测试，全部通过。

### V1.1.4-fix（Build 14）修复版构建、签名打包与发布

- 基于提交 `a7c86cf` 构建 Universal Release `1.1.4 (14)`（`Developer ID Application: Guangzhou Yunhu Technology Co., Ltd (RB6HGK3K8S)` 签名，完整保留 Hardened Runtime、App Sandbox 与 Sparkle 嵌套辅助组件签名），产出并校验 `MacPasteHistory-1.1.4-14.dmg`（SHA-256 `36d504632e7efd141190308f8b59fb5465ab2529ff47ecb15fc3cf43294e8ea0`，应用树摘要 `c1b382493359f775bcf0d930e71ffecc16335ccc9a56502e2bbbbca5bea1998c`）与 `MacPasteHistory-1.1.4-14.zip`（SHA-256 `0d3a40c22eb1f845311b103417a85b56ec1b639855676d905884093df5a83f0d`）。
- 创建并推送标签 `v1.1.4-fix`，发布 GitHub Release 五项资产，并通过钥匙串 Ed25519 私钥签署与密码学验签更新公开 `docs/appcast.xml`。

### 修复截图快捷键冲突静默失效与截长图多屏/高分屏坐标偏移问题

- **问题现象**：
  - `1.1.4` 开启截图快捷键后，默认“区域截图工作台（`⌃⌘S`）”与“截图提取文字（`⌃⌘O`）”无响应、设置页无冲突提示；在未开启开关时直接录制快捷键不会自动生效；菜单栏无 Dock 模式下截图完成后工作台偶发未置顶获焦。
  - 截长图功能在双屏（尤其含负坐标副屏、1x 外接 4K 高 PPI 显示器）或大面积纯色/稀疏文本页面上，虚线取景框及拼接区域与实际框选位置严重偏离（跳到屏幕中央或错误坐标）。
- **根因分析**：
  - `SystemCarbonHotKeyBackend` 与 `CarbonShortcutRegistrationManager` 调用 `RegisterEventHotKey` 时 `options` 传入了 `0`（非独占）且未检查 macOS `CopySymbolicHotKeys` 系统热键表：`⌃⌘S` 与 macOS 系统默认启用的 Symbolic HotKey 冲突，`⌃⌘O` 易被常驻工具独占占用，非独占注册静默返回 `noErr` 导致漏报冲突且按键被前置截获。
  - 截长图方面：`InteractiveScreenshotService` 仅依赖 PNG 内嵌物理 DPI（`>= 140`）推断逻辑尺寸，导致 1x 外接高 PPI 4K 屏尺寸被错误缩小一半；`ScrollingCaptureSessionController` 仅截取当前鼠标所在单屏；`ScrollingRegionLocator` 采用 `1/8` 最近邻采样与 `8×8` 稀疏点匹配，细文字行易混叠丢失并触发回退至屏幕正中央；`ScreenRegionCaptureService` 未启用 `scalesToFit = true` 与 `filter.pointPixelScale`。
- **修复方案与涉及文件**：
  - 热键与设置（`ShortcutConfiguration.swift`、`PinnedSlotShortcutService.swift`、`ShortcutService.swift`、`InlineAIPolishShortcutService.swift`、`SettingsViewModel.swift`、`SettingsView.swift`）：新增 `SystemSymbolicHotKeyConflictDetector` 并统一改用 `kEventHotKeyExclusive` 注册热键、补齐主热键 `signature` 校验；将主截图工作台与直达 OCR 默认快捷键更新为无冲突的 `⌃⇧⌘A` 与 `⌃⇧⌘O`（对已持久化 `1.1.4` 旧冲突默认值的用户在启动冲突时自动无损迁移）；设置页同步展示启动期热键冲突诊断，并在关闭态下录制新快捷键时自动启用注册。
  - 截长图坐标与工作台激活（`InteractiveScreenshotService.swift`、`ScreenRegionCaptureService.swift`、`ScrollingRegionLocator.swift`、`ScrollingCaptureSessionController.swift`、`ScreenshotWorkbenchWindowController.swift`、`AppDelegate.swift`）：`screencapture` 增加 `-o` 去除窗口模式阴影边框，选区阶段以 125Hz 采样真实指针拖拽区域与目标屏幕真实 `backingScaleFactor` 生成 `ScreenshotSelectionHint`；`ScrollingRegionLocator` 优先基于拖拽提示做全分辨率 `±28px` 纵横双梯度边缘精配，无提示时采用 `1/4` 高质量面积滤波 + 多候选峰值 + `1:1` 全分辨率窗口精配，并支持 `ScrollingCaptureSessionController` 按提示屏幕优先跨多屏检索；`ScreenshotWorkbenchPanel` 接入 `.nonactivatingPanel`、`level = .popUpMenu` 与 `orderFrontRegardless()`，确保菜单栏模式下稳定置顶获焦。
- **回归验证与兼容性**：新增并更新 `ScreenshotSettingsTests`、`InteractiveScreenshotServiceTests` 与 `ScrollingScreenshotTests`（覆盖旧默认热键冲突自动迁移、未启用态录制自动开启、1x 高 PPI 4K 屏比例还原及负坐标副屏稀疏文本 0px 误差定位），无需数据库迁移。

### V1.1.4（Build 13）正式构建、签名打包与发布

- 基于提交 `26ce577` 构建 Universal Release `1.1.4 (13)`（`Developer ID Application: Guangzhou Yunhu Technology Co., Ltd (RB6HGK3K8S)` 签名，完整保留 Hardened Runtime、App Sandbox 与 Sparkle 嵌套辅助组件签名），产出并校验 `MacPasteHistory-1.1.4-13.dmg`（SHA-256 `a11a6b60a8df1d23372045ec0445c8a556c071795f9cd036874c9d5535e05b72`，应用树摘要 `57731e3aad277072ed5ad078b22f23881a3d3ea6a74721d31978ecd12b66eaf0`）与 `MacPasteHistory-1.1.4-13.zip`（SHA-256 `2edcac67253c27c17befd0e4d0286fbbfcf0440ca7a93efd0e990c7fde054657`）。
- 创建并推送标签 `v1.1.4`，发布 GitHub Release 五项资产，并通过钥匙串 Ed25519 私钥签署与密码学验签更新公开 `docs/appcast.xml`。

### 新增截长图（滚动拼接）能力与直达热键

- 新增 `ScrollingImageStitcher`（支持自动识别并剥离固定顶底栏 Sticky Header/Footer、忽略右侧滚动条滑块、回滚防重复、滑动过快断层检测与往回滑恢复，单张上限 24,000 px）、`ScrollingRegionLocator`（粗细两级灰度特征模板匹配，毫秒级在屏幕上原地锁定已截选区并完成 AppKit / ScreenCaptureKit 坐标转换）、`ScreenRegionCaptureService`（基于 `SCScreenshotManager` 排除自身穿透取景框与控制面板抓帧）以及 `ScrollingCaptureSessionController` / `ScrollingCaptureHUDView`（鼠标完全穿透的虚线取景框 + 侧边实时拼接缩略图与状态控制条）。
- 打通工作台内一键转入截长图（`⌘L`，取消时无损恢复原单帧工作台，完成时回流工作台继续支持标注/打码/贴图/OCR/翻译）与“设置 → 截图与提取”中的默认关闭直达截长图快捷键（`⌃⇧⌘S`），新增 `ScrollingScreenshotTests` 并通过全部 27 项截图系列单测与静态安全门禁。

### 新增屏幕贴图置顶（Pin to Screen）与 Retina 画布标注/马赛克脱敏编辑器（第二期）

- 新增 `ScreenshotAnnotation`（归一化坐标系模型与撤销/重做栈）、`ScreenshotImageRenderer`（基于 CoreGraphics 与 CoreImage `CIPixellate` 按原图 Retina 像素分辨率合成矢量框、箭头、圆角衬底文字与局部马赛克脱敏遮罩）、`ScreenshotAnnotationCanvasView` / `ScreenshotAnnotationToolbarView`（实时拖拽预览、行内文字输入器、6 色与 3 档线宽选择、`⌘Z` / `⇧⌘Z` 撤销重做）以及 `PinnedScreenshotManager` / `PinnedScreenshotView`（多实例无边框置顶悬浮贴图窗，支持拖拽、滚轮/双指 `25%–300%` 缩放、三档透明度透视对比、悬停胶囊与右键菜单）。
- 在 `ScreenshotWorkbenchViewModel` 中打通标注合成导出（复制/保存/贴图）与马赛克隐私保护联动（普通标注时 OCR 读取原图保证识别率；新增/撤销马赛克时自动清空未打码旧识别结果并对打码图像执行 OCR，确保被遮挡敏感文本绝不外发至 AI），新增 `ScreenshotPhase2Tests` 并通过全部单测与静态安全门禁。

### 新增快捷键区域截图工作台、多语种离线 OCR、二维码识别与截图 AI 翻译（第一期）

- 新增 `ScreenRecordingPermissionService`、`InteractiveScreenshotService`（封装 `/usr/sbin/screencapture -i -x` 并在解码后立即销毁 `0600` 临时文件）、`BarcodeDetectionService`（基于 `VNDetectBarcodesRequest` 且仅放行 `http/https` 链接打开）、`ScreenshotClipboardBridge`、`ScreenshotWorkbenchViewModel`、`ScreenshotWorkbenchView`、`ScreenshotWorkbenchWindowController` 与 `ScreenshotWorkbenchCoordinator`；升级 `OCRService` 支持内存 `Data` 直读与多语种自动检测（覆盖中日韩英法德西葡俄）。
- 扩展 `ShortcutConfiguration`、`InlineAIShortcutDescriptor`、`UserDefaultsConfig`、`SettingsViewModel` 与 `SettingsView` 新增独立“截图与提取”页，接入主截图工作台（`⌃⌘S`）、截图直达 OCR（`⌃⌘O`）、截图直达 AI 翻译（`⌃⇧⌘T`，默认目标语言简体中文，复用自定义翻译 Role Prompt）及全局热键统一互斥校验，在 `MacPasteHistory.entitlements` 启用 Powerbox `user-selected.read-write` 支持截图另存为并在 `Info.plist` 补齐 `NSScreenCaptureUsageDescription`，通过全部静态门禁与 61 项相关单元测试。

## 2026-12-03

### 为快捷润色与快捷翻译新增自定义 Role Prompt 配置

- 新增 `AIRolePromptResolver` 并在 `UserDefaultsConfig`、`SettingsViewModel` 与 `SettingsView` 中为“选中文本快捷润色”和“选中文本快捷翻译”分别提供独立的角色提示词（Role Prompt）多行编辑器与一键重置默认能力（上限 4,000 字符，留空自动回退默认提示词；翻译提示词支持 `{{target_language}}` 模板插值及缺省目标语言自动补齐）。
- 扩展 `DeepSeekClient`、`AITextPolishingService`、`AITextTranslationService` 与 `InlineAIPolishCoordinator` 透传自定义 `systemPrompt`，并补充单元测试与双语文档说明。

### V1.1.3（Build 12）正式构建、签名打包与发布

- 基于提交 `1bd27f2` 构建 Universal Release `1.1.3 (12)`（`Developer ID Application: Guangzhou Yunhu Technology Co., Ltd (RB6HGK3K8S)` 签名，完整保留 Hardened Runtime、App Sandbox 与 Sparkle 嵌套辅助组件签名），产出并校验 `MacPasteHistory-1.1.3-12.dmg`（SHA-256 `0dbf2a20aa228f4b583e1c502da1fc165b5ef7322e14241584a71d2dcf9032cd`，应用树摘要 `93d2b6fca56802d9b1325bddb8c3f945b0d71c8c48986c944a2eae90c3ef9ca9`）与 `MacPasteHistory-1.1.3-12.zip`（SHA-256 `0e92768809f5ed14423ce7cdbe80bc97beef5151a2f1ce0ce5584983c031775e`）。
- 创建并推送标签 `v1.1.3`，发布 GitHub Release 五项资产，并通过钥匙串 Ed25519 私钥签署与密码学验签更新公开 `docs/appcast.xml`。

### 新增选中文本全局快捷键 AI 原地翻译能力

- 复用 `InlineAIShortcutDescriptor` 参数化扩展 `InlineAIPolishShortcutService`（新增 `.inlineAITranslate`，默认 `Control + Command + T`），为 `AITextTranslationServing` 增加独立目标语言入参（快捷翻译默认 `English`），并在 `InlineAIPolishCoordinator` 与 `InlinePolishHUDController` 中统一润色与翻译的单飞互斥、动态进度文案、焦点防误贴及原剪贴板无痕恢复逻辑。
- 在“设置 → AI 文本工具”接入“选中文本快捷翻译”开关、快捷翻译目标语言选择器与快捷键录制器，支持主面板、固定槽位、快捷润色、快捷翻译四方双向冲突校验，并补齐单元测试与双语文档。

## 2026-12-02

### V1.1.2（Build 11）正式构建、签名打包与发布

- 基于提交 `1824c51` 构建 Universal Release `1.1.2 (11)`（`Developer ID Application: Guangzhou Yunhu Technology Co., Ltd (RB6HGK3K8S)` 签名，因本机全局 DNS 拦截跳过外部时间戳请求 `--timestamp=none`，完整保留 Hardened Runtime、App Sandbox 与 Sparkle 嵌套辅助组件签名），产出并校验 `MacPasteHistory-1.1.2-11.dmg`（SHA-256 `93df37e39df999ea4e8490ba8796be8b3d09c4892ab3aef51c89a3e423494b42`，应用树摘要 `20be481d7907e78ff8961299aa83ec002b08585fd9ac81c4351fca51f8a850d7`）与 `MacPasteHistory-1.1.2-11.zip`（SHA-256 `be51c069469859ebb2a8bb6eac8bcda933778db12d6a2625b4e83b2f2cf5b573`）。
- 创建并推送标签 `v1.1.2`，发布 GitHub Release 五项资产，并通过钥匙串 Ed25519 私钥签署与密码学验签更新公开 `docs/appcast.xml`。

### 新增选中文本全局快捷键 AI 原地润色能力

- 新增 `InlineAIPolishShortcutService`、`SelectedTextReader`、`PasteboardSnapshotter`、`InlineAIPolishCoordinator` 与非抢占式悬浮胶囊 `InlinePolishHUDController` / `InlinePolishHUDView`，扩展 `ClipboardRestorationState` 支持引用计数抑制作用域与 `changeCount` 水位去重，修复 `SystemCarbonHotKeyBackend` 跨热键签名过滤。
- 在“设置 → AI 文本工具”接入默认关闭的选中文本快捷润色开关与快捷键录制器（默认 `Control + Command + M`），支持与主面板及固定槽位快捷键双向冲突校验、辅助功能授权引导、敏感内容外发拦截、窗口焦点切换防误贴保护，并在替换完成后完整恢复触发前剪贴板内容且不写入剪贴板历史。

### 生成完整中文更新日志并同步中英文 README 与功能清单

- 对照代码库各模块与 SQLite 迁移链（V1–V7）新增中文完整更新日志 `docs/changelog/CHANGELOG_ZH.md`（覆盖 `v1.0.0` 至 `v1.1.1`），并与 `docs/changelog/CHANGELOG.md` 建立双语互链。
- 同步更新 `README.md`、`README_EN.md`、`docs/feature-list.md` 与 `docs/README.md`：补充 `v1.1.1` 下载安装说明、后台异步采集与 `PreviewImageCache`、FTS5 全文检索与索引诊断、1–9 固定槽位、标签与智能集合、完整开发者动作细目、应用规则与敏感检测 V2，清理候选阶段残留提示并对齐双语产品路线图。

## 2026-12-01

### V1.1.1（Build 10）Developer ID 签名版正式构建与发布

- 产品负责人确认保留 `.gitignore` 现有证书/私钥忽略规则，并在本次发布跳过 Apple 公证直接发布 Developer ID 签名版 `v1.1.1 (10)`。
- 修正 `CHANGELOG.md`、`docs/release/V1.1.1-release-notes.md` 与 `docs/release/RELEASE_PREP_GUIDE.md`，如实披露本次发布采用 `Developer ID Application: Guangzhou Yunhu Technology Co., Ltd (RB6HGK3K8S)` 正式签名（含 Hardened Runtime、安全时间戳及 Sparkle 嵌套辅助程序统一签名），暂未执行 Apple 公证。
- 基于提交 `b1e47d8` 重新构建 Universal Release `1.1.1 (10)`，产出并校验 `MacPasteHistory-1.1.1-10.dmg`（SHA-256 `2e1922764c4db4e05770e935de8e2ebed6ff355cf739170a6ac1970d87829454`，应用树摘要 `9386e6148569261c9cd15232ed2f34e2aec0688805809c0c30346fd11554f29f`）与 `MacPasteHistory-1.1.1-10.zip`（SHA-256 `13f006103315560ccd188e07f4b10bfce464f165336edaae751be46fb0370b35`），创建并推送标签 `v1.1.1`，发布 GitHub Release 五项资产并使用钥匙串 Ed25519 私钥签署更新公开 `docs/appcast.xml`。

### 接入 Developer ID Application 签名（Team `RB6HGK3K8S`）

- 将产品负责人提供的 `Developer ID Application: Guangzhou Yunhu Technology Co., Ltd (RB6HGK3K8S)` 证书与私钥导入登录钥匙串，并从证书 AIA 地址 `http://certs.apple.com/devidg2.der` 补装中间证书 `Developer ID Certification Authority (G2)`，签名身份变为有效。
- `project.yml` Release 配置改为手动 Developer ID 签名（Team `RB6HGK3K8S`、Hardened Runtime、安全时间戳，关闭用户脚本沙盒以允许构建后重签）；Debug 配置不变。
- 新增构建后脚本 `scripts/sign-embedded-sparkle.sh`，在 Developer ID 构建中重签 Sparkle 内部 XPC / Autoupdate / Updater.app，消除公证拒绝的 ad-hoc 嵌套签名；非 Developer ID 构建直接跳过。
- 验证：Release 构建成功；应用与全部 Sparkle 嵌套组件均为 `TeamIdentifier=RB6HGK3K8S` 且带 `runtime` 标志；`codesign --verify --deep --strict` 通过；`scripts/verify-signing-identities.sh` 与 `scripts/verify-release-app-signature.sh` 为 PASS。`spctl` 仍为 `Unnotarized Developer ID`，Apple 公证待提供 notarytool 凭据后执行。

### V1.1.0（Build 9）授权合入 `main`、正式产物构建与发布准备

- 产品负责人明确分步授权执行 OpenSpec `prepare-v1-1-release-candidate` 的 `8.1`–`8.4` 外部发布流程（合入 `main` 重打并校验无 `-rc` 后缀 `MacPasteHistory-1.1.0-9.{dmg,zip}`、创建并推送不可变标签 `v1.1.0`、上传资产创建 GitHub Release、使用钥匙串 Ed25519 私钥更新公开 `docs/appcast.xml` 并执行线上抽检）。
- 在 `docs/changelog/CHANGELOG.md` 落盘 `## 1.1.0 - 2026-12-01` 正式变更记录；在不弱化 `--formal` 严格 Developer ID + 公证门禁的前提下，按先 RED 后 GREEN 为 `scripts/build-release-dmg.sh` 与 `scripts/verify-release-dmg.sh` 补充与 `generate-sparkle-appcast.sh --allow-adhoc` 对齐的显式 `--allow-adhoc` 豁免校验模式（覆盖 `PD-028` 下的正式文件名 `MacPasteHistory-1.1.0-9.dmg`、布局、`.sha256`、Universal 架构、App Sandbox 与应用树摘要一致性验证）。
- 完成 `release/v1.1` 合入 `main`（合并提交 `9254af39514aec138ebfdeadb50f50d31ed839f5`），从干净 `main` 重新构建 Universal Release `1.1.0 (9)` 并产出/校验 `MacPasteHistory-1.1.0-9.dmg`（SHA-256 `80d3804c0792591fa37628f69b2ba0d5cde1ff26e7c9243d3945b9ee6ada02e2`）与 `MacPasteHistory-1.1.0-9.zip`（SHA-256 `3f773b9d8419807b6ba4a853f043264165af2b8db3a03e39ebb7b6b494480b1a`，源 App / DMG / ZIP 应用树摘要均为 `b753ffc4a0dcf6deb1e9c16357f5a0e58f5f31e3ced99ac0e7a5e31b07fc32b8`）；创建并推送不可变标签 `v1.1.0`，发布 GitHub Release `v1.1.0` 五项资产，并通过 `generate-sparkle-appcast.sh --allow-adhoc` 使用钥匙串 Ed25519 私钥签署、密码学验签更新公开 `docs/appcast.xml`。

## 2026-11-30

### V1.1 阶段二待决策项裁定落盘与隔离 Ed25519 候选收口

- 根据产品负责人明确裁定更新 `docs/planning/PENDING_DECISIONS.md` 与对应 OpenSpec 任务状态：
  - `PD-014 = 已豁免（search-v2-memory-semantics）`（接受游标分页读取 + 完整候选集 `SearchRanker` 排序 + 100k Release 基准峰值 RSS 约 155MB 作为 V1.1 内存门禁）；
  - `PD-015 = 已豁免（v1.1-feature-manual-qa）`（未实际人工执行的 GUI / VoiceOver / 外部粘贴 / 客户端升级行继续如实保持 `⬜ Not run`，绝不伪造通过）；
  - `PD-016 = 已决策`（确认 Application Rules 即时移除语义）；
  - `PD-017 = 已豁免（historical-tdd-chronology）`（前向闭环 Tags/FTS 历史分布式 TDD 检查点，不改写历史 Git 提交）；
  - `PD-018 = 已豁免（supported-macos-14-15）`（本版本以 macOS 26.5.2 全量 XCTest 与 Universal Release 构建为准，不宣称已完成 14/15 实机运行）；
  - `PD-019 / PD-020 = 已解决`（确认接受本机同 UID 限定威胁模型与描述符锚定清理，配合最新干净候选重采真实升级、清理所有权与全量 XCTest 证据）；
  - 新增 `PD-028 = 已决策`，记录 V1.1（`1.1.0 (9)`）专属 ad-hoc 分发豁免（明确披露 Gatekeeper 首次打开拦截与跨更新辅助功能权限重授影响，同时保持 `--strict-final` 正式 Developer ID/公证校验器原样不弱化），并使用本机钥匙串 Sparkle Ed25519 私钥生成、验签文件系统隔离的候选 `appcast.xml`（公开 `docs/appcast.xml` 保持未改动）。
- 修复 `scripts/release-readiness-report.sh` 在 macOS `/bin/bash` 3.2 `set -euo pipefail` 下的三处潜伏脚本缺陷（先 RED `fe2867a` 后 GREEN）：
  1. 非 `--strict-final` 模式下传入 `--candidate-appcast` 或 `--appcast` 时，空数组 `"${sparkle_signature_gate_args[@]}"` 触发 `unbound variable`（改为 `${sparkle_signature_gate_args[@]+"${sparkle_signature_gate_args[@]}"}` 安全展开）；
  2. `verify_decision_scope` 中 `"已豁免（$expected_scope）"` 未加花括号导致 Bash 3.2 将紧随其后的 UTF-8 全角右括号字节并入变量名触发 `unbound variable`（改为 `"已豁免（${expected_scope}）"`）；
  3. `cleanup()` 的 `EXIT` trap 未保留入口退出码 `local exit_status=$?`，在 `set -u` 异常中断时会将进程退出码掩盖为 `0`（改为保留并透传原始退出码，同时在 `test-release-readiness-openspec-progress.sh` 中补齐回归用例）。

## 2026-11-27

### V1.1 分支合并 V1.0.6 热修复并对齐 `1.1.0 (9)` 基线

- 将已发布的 `v1.0.6`（commit `599d31f433d5ae5407c8d8b2f7ed19b891c9c617`，占用 `CFBundleVersion = 8`）合入 `release/v1.1`（合并提交 `45ab335`），解决 20 个重叠文件的代码、工程与文档冲突，完整保留 `v1.0.6` 的后台串行采集、运行期定期清理、面板隐藏生命周期、预览图下采样缓存、正则回溯修复及沙盒重拉起能力，并与 V1.1 的 Pinned Slots（V5）、Tags & Smart Collections（V6）、Application Rules 和 FTS5 Search V2（V7）融合。
- 新增合并边界回归测试（`tag:` 引号词元在字符串缩短时的安全移除、`ApplicationRule` 拦截与运行期定期清理保护 Pinned Slots、面板隐藏期间新增带标签记录后重开自动刷新激活的 Smart Collection），并修复 `TemporaryDatabase.remove()` 在缺失 `-wal/-shm` 文件上触发的不必要删除尝试；全量 757 项 XCTest（2 项按预期条件跳过）、Xcode 引用校验与隐私日志扫描全部通过。
- 因 `v1.0.6` 已发布 Build `8`，按先 RED（`a0382b1`）后 GREEN（`a41452e`）将 V1.1 候选及正式目标构建号统一升级为 `1.1.0 (9)`，并将 `release-readiness-report.sh` 的公开 `appcast.xml` 漂移检查与差分覆盖率基线对齐至 `v1.0.6` `main` 提交 `599d31f433d5ae5407c8d8b2f7ed19b891c9c617`（`v1.0.6` 无数据库与偏好 schema 变更，V4 迁移基线 fixture 保持不变）。
- 经独立只读代码复审与候选证据复验，按先 RED（`201adf2`）后 GREEN 闭环修复全部 `P1`/`P2` 边界问题：统一 `DatabaseConnection.operationLock` → `TagRevisionRegistry.shared.lock` 锁顺序消除后台采集与标签变更的 AB-BA 死锁风险；为共享主库连接的 `PinnedSlotRepository`、`HistoryTagRepository`、`SmartCollectionRepository` 补齐 `database.synchronized` 临界区保护；修复面板隐藏时取消在途搜索及裁剪超首页排序结果后重开丢失后续分页的状态回退；修复 `SearchCandidateCursor` 跨 19 字符旧版时间戳分页与 `saveDerivedText` 微秒时间戳一致性；修复 `verify-v1-1-upgrade-evidence.sh` 的 `--exclude-dir='*.xcresult'` 目录排除及 `coverage-evidence.py verify --expected-base-commit` 基线强校验，并清理 `.superpowers/sdd/` 临时复审产物。

### V1.0.6 热修复记录

#### 新增

- 将应用版本与构建号升级为 `1.0.6 (8)`，新增 `docs/release/V1.0.6-release-notes.md` 发布说明。
- 新增 `PreviewImageCache`，基于 `ImageIO` 按显示像素尺寸下采样并结合 `NSCache`（条数与字节上限）缓存缩略图、详情大图及来源应用图标。
- 新增 `DatabaseHistoryListSnapshotLoader` 只读 SQLite 异步列表快照加载器与 `DynamicPasteTarget` 动态粘贴目标适配器。
- 新增 `ClipboardMonitor` 运行期定期清理控制器（每累计 `50` 次捕获或间隔 `30` 分钟后台执行一次 `DataCleanupService`）与 `docs/development/crash-and-lag-hotfix.md` 修复记录。

### 修改

- 重构 `AppDelegate` 与 `ClipboardHistoryViewModel` 面板生命周期：复用单实例 ViewModel 与 `HistoryPanelWindow`，隐藏面板时抑制后台通知触发的 SQLite 重载，并在关闭面板时自动裁剪回首页大小。
- 将 `HistoryTimelineView` 切换为 `LazyVStack`，修复多时间分组下的提前分页触发，缓存本地化 `.lproj` Bundle、共享日期/字节格式化器及推荐动作映射，并对超大文本预览截断做常数级扫描限制。
- 将 `ClipboardMonitor` 定时采集的重度图片编解码、缩略图生成、Hash、敏感内容检测、内容分类与 SQLite 写入迁移至串行 `.utility` 后台队列；`ClipboardReader` 与 `ImageStorageService` 统一改为线程安全的 `ImageIO` 实现；`DatabaseConnection` 增加 `NSRecursiveLock` 连接级同步。

### 修复

- 修复搜索框快速编辑或清空时 `SearchToken` 旧 `Range<String.Index>` 切片新字符串导致的闪退，以及 `HistorySourceOption.title` 中的强制解包风险。
- 修复 `ContentClassifier`（未锚定 `shellFlagRegex` 与贪婪 `shellEnvCommandRegex`）和 `SensitiveContentDetector` 在 `200 KB+` 超长单行文本上的灾难性正则回溯，消除长达数十秒的主线程卡死与 CPU 飙高。
- 修复 App Sandbox 下语言切换“立即重启”因 `/bin/sh` 受限导致退出后无法重新拉起的问题（改为 `NSWorkspace.shared.openApplication` 新实例启动并保留回退）。
- 修复模态确认框显示期间历史浮窗因 `resignKey()` 被提前隐藏，以及主面板空态“打开设置”按钮无效的问题。

### 验证

- `scripts/validate-xcode-file-references.sh` 通过（检查 `204` 个 Swift 文件引用，缺失 `0` 个）。
- `scripts/scan-privacy-log-safety.sh`、版本构建、沙箱权限、应用标识与隐私描述静态检查全部 `PASS`。
- 全量单元测试 `MacPasteHistoryTests` 执行 `412` 个测试，`0` 失败（含搜索词元越界、面板隐藏生命周期、末组分页、`220 KB` 正则回溯、异步采集与定期清理、`AppRelauncher` 回归测试）。

### 风险

- 无数据库表结构变更或迁移需求，保持 SQLite 默认 `DELETE` 日志模式与既有沙箱权限边界不变；长期运行积累的超限记录将在新版本启动及运行期定期清理中按现有配置上限自动收敛。

## 2026-10-05

### V1.1 focused XCTest readiness gate

- Task 5.3 previously lacked an independently verified focused-XCTest gate; the upgrade-only five-test evidence does not prove the broader V1.1 feature cohort. RED `cf327c6` and `07f17c5` captured the missing readiness input and producer. GREEN `b6bd15c` and `ff0ec3f` added an explicit `--focused-xctest-evidence` gate, clean-source collector, retained xcresult, source/run attachment re-export, and candidate-bound verifier. Command hardening followed RED `8dedfb6` and GREEN `97d2ea7`: only the exact 21 selected test classes and source build settings are accepted before and after execution.
- At clean `97d2ea7`, the focused run executed 212 cases, 212 passed, zero failed/skipped; separate verification accepted `/private/tmp/macpaste-v11-focused-97d2ea7-20261005/focused-xctest-evidence.json`. Independent review found no P0/P1, but identified that one passing method per class could mask deleted tests. RED `6d5642e` and GREEN `b0c7def` now pin the sorted 212 method identifiers and snapshot digest; removing any pinned method or changing the snapshot fails verification. The old schema-1 focused record is intentionally invalid after this contract update, so the final candidate must collect new evidence on its exact commit.
- Manual QA candidate binding gained `Focused XCTest evidence` as its twelfth physical, exact-path reference (RED `0f8900c`, GREEN `069a1d5`); its validator self-test, the focused verifier's 10 unit tests, readiness integration test, readiness self-test, and strict OpenSpec validation pass. Task 5.3 is complete as gate implementation, not as V1.1 release approval. Earlier `14a1f84` full XCTest, coverage, Debug/Universal, upgrade, scale, and RC artifacts are immutable evidence for that old commit only and must be regenerated after this documentation/task commit. macOS 14/15, isolated signed appcast, manual QA, signing/notarization, and product decisions remain separate blockers.

### V1.1 coverage-enabled source-bound XCTest collection, partial

- The release coverage gate cannot use the ordinary full-suite result: `xccov` reports no coverage data. A separate local coverage-enabled XCTest run at clean `48aab03` executed 744 tests with zero failures and two conditional skips; it is exploratory only because it was not produced by the source-bound full-XCTest collector.
- RED `ee13179` showed the collector rejected an explicit `--enable-coverage` mode before validating its output path. The collector now accepts that opt-in flag and adds `-enableCodeCoverage YES` to its otherwise unchanged source/run-bound `xcodebuild test` command. The focused argument regression, shell syntax check, and 16 existing full-XCTest verifier tests pass. A new clean-head coverage-mode collection and differential-coverage producer/verifier are still required before readiness may mark coverage PASS.
- The existing readiness coverage verifier expects per-line arrays from `xccov view --report --json`, but Xcode 26 emits aggregate integer counts there; per-line execution data lives in `xccov view --archive --file ... --json`. Its current Swift diff filter also includes `MacPasteHistoryTests` and `scripts` files, not only app sources. These are false-FAIL contract gaps, not evidence that the required 80% changed-production-line threshold was met. The gate remains blocked pending test-first correction.
- RED checkpoints `57b63df`, `d555de6`, `f0c5ea7`, `7c875e3`, and `fdbcd56` captured the missing dedicated producer, region-vs-source-line mismatch, declaration-only model boundary, test-target contamination, and readiness integration. GREEN `a990dd9` adds a producer/verifier that rechecks source-bound full XCTest, a coverage-enabled command, exact Xcode report and per-file line archives, the Git new-side production Swift diff, and all numerator/denominator rows. Its 12 focused tests pass. A real exploratory run on the earlier `57b63df` source counted 4616 covered of 5738 changed executable app Swift lines (80.446%), including five declaration-only models with zero Xcode executable lines; this is not evidence for any later HEAD. Readiness now invokes the dedicated verifier instead of the old aggregate-report parser.
- At clean `09b70b8`, the coverage-enabled source-bound full suite executed 744 tests (742 passed, two known conditional skips, zero failures). The dedicated producer then independently re-exported the full-XCTest source proof, `xccov` report, 62 production Swift file line archives, and Git new-side changed lines; 4616 of 5738 modified executable lines were covered (80.446%), and `coverage-evidence.py verify` passed against `/private/tmp/macpaste-v11-coverage-09b70b8-20261005/coverage-evidence.json`. Independent read-only review found no P0/P1 and one non-blocking future zero-denominator policy question. This evidence is exact-commit only; a later documentation or source commit requires a fresh run before final readiness.

### V1.1 standalone build evidence false-PASS regression

- The prior Debug arm64 and Universal Release readiness gates accepted a hand-written schema-1 JSON record paired with any local `1.1.0 (8)` App whose tree digest and executable architectures matched. RED `17476dd` reproduced a PASS without a retained build result or source/run markers; the test fixture was made self-contained in `1e34dd2`.
- Test-first build evidence producer/verifier (`ffb3a1b` → `131a85e`) now requires a clean candidate HEAD when collecting, an exclusive collector-start receipt, the exact retained `xcodebuild` command, successful `xcresulttool get build-results`, a copied App whose Info.plist embeds the candidate commit, run ID, and receipt digest, and independently recomputed result/App tree digests and executable architectures. The readiness gate now delegates to this schema-2 verifier and rejects the old generic record. Eleven producer/verifier contract cases and the readiness false-PASS regression pass locally.
- This is a local provenance check, not a tamper-proof attestation against an active same-user actor. Existing `efbed99` Debug/Release build outputs have blank source/run markers and cannot satisfy the new gate. The new candidate still needs its own clean-head Debug and Universal Release collection, plus the remaining platform, coverage, scale, manual QA, signing, and product-decision gates; OpenSpec task 5.3 stays open.

### V1.1 upgrade collector staging ownership, partial PD-020

- The focused evidence plan now contains a fifth cleanup-race XCTest. It exercises the shared descriptor-relative cleanup helper against an inode/device-mismatched replacement, preserves that replacement, removes only the moved original, and retains one `cleanup-race.plist` attachment. The collector derives schema-2 `cleanup-ownership-attestation.json` from that attachment and the focused xcresult; the independent verifier re-exports the attachment and compares canonical attestation bytes, candidate commit, run ID, and xcresult tree digest. The manifest includes the attestation, while readiness requires its exact test identity and fields. Synthetic producer/verifier and attachment-contract tests pass.
- On clean `70d17247ec77c4b7f5c46da2aeb84228281d15c6`, production `xcodebuild` ran the five selected tests with zero failures/skips and retained the exact cleanup-race attachment. The collector published `/private/tmp/macpaste-v11-cleanup-26054011-D948-4AEA-B251-7DB6175F3AD7-evidence`; the independent production verifier re-exported all five attachments and passed. The cleanup record contains physical App-container temp stage identity (`stageDevice=16777231`, `createdInode=48522874`), both ownership booleans true, and the focused xcresult digest `5a9103eb119fc20bb1f620d904a3349a860ba360c44a44ed54b34cb7b6304f5f`. This validates that exact candidate only; subsequent documentation commits require a fresh final-candidate run.
- Independent review found a readiness false-PASS risk: PD-020 was documented as non-waivable but absent from the decision-gate loop. A test-first change now requires the named PD-020 check and blocker; readiness accepts only `已解决` plus independently verified, candidate-bound cleanup ownership evidence. PD-020 remains `待决策`, so this gate blocks final readiness despite the successful evidence run. The reviewer also confirmed that the same-UID final `rmdir` / `rename` path race remains P1; the attachment test does not prove that adversarial window safe.
- RED `8216baa` reproduced a further post-publication false PASS: a test-mode hook moved the just-published owned evidence away and replaced its output path, while the collector still reported success. The collector now rechecks the published directory identity and canonical artifact manifest immediately before PASS; the producer and independent-verifier contract suites pass, and the replacement fixture is preserved. This closes the deterministic post-publish seam only. Neither this recheck nor `RENAME_EXCL` is an atomic inode-bound guarantee against an active same-UID racer after the final check; PD-020 remains open and the final consumer must reverify bytes at use time.
- Independent review then found that the final manifest check used a marker stored beside the published artifacts, so an actor could change an artifact and recompute that marker together. RED `15f458e` reproduced this false PASS. The collector now retains the pre-publication canonical marker outside the output tree, verifies published artifact bytes against that independent snapshot, and requires the colocated marker to remain identical. Producer/verifier contract suites pass, including the rehashed-artifact negative case. This strengthens the checked instant, not the impossible-to-freeze same-UID path afterward.
- A descriptor-relative cleanup helper now rejects unrelated paths, symlinks, malformed or changed device/inode identities, and recursively deletes only entries reached through the opened owned directory. Five helper tests cover normal nested cleanup and four rejection cases; the producer contract confirms the collector uses the helper. This reduces the risk that a replacement at the original stage path redirects recursive deletion. The final empty-root `rmdir` is still path-based, so an active same-user swap in that last kernel-call window remains outside the proven guarantee.
- RED checkpoint `38f490f` added a second deterministic swap after the collector's own stage-identity check but before its publication helper. The old collector ignored this seam and accepted/published the wrong path. The helper now also requires the expected creation-time device/inode and rejects a replacement before `renameatx_np`; the producer contract and upgrade verifier contract pass. This closes the reproducible check-to-helper window, not the helper's final check-to-rename race against a same-user adversary.
- RED checkpoint `59e3215` added a producer fixture that renames the owned staging directory, places a replacement directory at the same path, and forces collection to abort. The pre-fix cleanup deleted the replacement path, demonstrating the ownership bug without touching user data.
- The collector now captures staging device/inode immediately after creation, requires the same identity before publication, and only removes the staging path on failure when it still has that identity. The producer contract passes including the replacement-path regression. This is a path-identity guard, not yet an fd-anchored deletion guarantee against an adversarial swap between the final check and removal.
- PD-020 remains open: the focused XCTest, attachment extractor, evidence manifest, independent verifier, and readiness gate still need one real cleanup-race attachment and attestation derivation before cleanup ownership can be claimed for a final RC.
- Independent review found a P1 residual race: `stat` followed by path-based `rm -rf` or `renameatx_np` is not atomic with respect to another path replacement. The current RED/GREEN test forces abort before the publication check, so it does not prove replacement publication is rejected. A second publish-path fixture and ownership-preserving operation are required before closing PD-020.

### V1.1 upgrade baseline checksum provenance fix

- Independent review found that the four retained upgrade attachments declared baseline SHA-256 `c481c8aa…` while the bytes actually generated by the now-deterministic synthetic V1.0.5 fixture hashed to `4b431d63…`. The former digest was stale after stabilizing the embedded blocked-app JSON key order. The old producer and verifier compared actual digests only to each other, so they falsely accepted this mismatch. This concerns a source-attributed synthetic migration fixture, not a published V1.0.5 application-created database or user data.
- RED checkpoints `b9e4c6f` and `686ae56` proved the XCTest fixture assertion, verifier negative case, and producer negative case fail for the intended mismatch. The fixture contract now records the digest of its actual stable bytes; XCTest, producer, and verifier require every actual and declared before/after digest to equal it. Both shell contract suites and the focused V1.1 upgrade XCTest class pass. Previously retained `38e3d7c` upgrade evidence is invalid for task 4.3 and must be recollected on a clean post-fix commit; cleanup ownership and real installed-update failure paths remain separate open gates.
- On clean `2c6a4966f572370829f8120a886c220ec298a239`, the producer collected four focused upgrade XCTest cases (0 failures) and retained candidate-bound machine attachments under `/private/tmp/v1-1-upgrade-2c6a496-2BFD53B8-1D6D-48FC-B915-A22EEE531C98-evidence`. Independent verification re-exported each attachment and confirmed declared/actual/source-contract digests match the deterministic fixture. The exact-commit full XCTest evidence passed 743 tests, 0 failures, 2 existing environment-gated skips. A separate read-only reviewer found no P0/P1 issue; task 4.3 is complete for this local database/settings/credential evidence contract. This is not GUI/Sparkle installed-update proof, not cleanup-ownership attestation, and not evidence for a later final RC commit.

### V1.1 upgrade regression and readiness gate reconciliation

- An independent read-only audit confirmed that source-attributed V1.0.5 synthetic baseline helpers and the V5/V6/V7, Application Rules, fallback/retry, restart, and rollback test cases already exist; their test-first commits are retained. On clean `5f59200`, the focused upgrade suite passed 4/4, cross-change integration passed 1/1, and V5/V6/V7 migration suites passed 28/28, all with zero skips and failures. Copied xcresults are retained under `build/evidence/v1.1/5f59200/`. Tasks 4.1, 4.2, and 4.5 are marked complete for these behavior tests only; 4.3–4.4 remain open because the attested collector/cleanup ownership and real installed-update failure paths are not proven.
- The V1.1 readiness self-test passed and independent audit verified 11 explicit evidence inputs, the release change plus four feature changes, missing/invalid-input negative gates, and strict-final fail-closed handling. Tasks 5.1, 5.2, and 5.5 are marked complete as gate implementation, not as final-readiness success. Task 5.3 remains open because the generic focused-XCTest requirement is not yet independently bound to an explicit evidence gate; current internal RC is ad-hoc and tied to an earlier commit, and final manual/signing/platform/decision evidence remains absent.

### V1.1 RC entitlement provenance and public-feed isolation

- TDD RED: the candidate packaging contract failed because its manifest did not link the source app's signed entitlements and the verifier accepted a forged entitlement field. The fixture repository now also contains a committed public appcast whose bytes and Git state must remain unchanged after packaging.
- GREEN: candidate packaging records the SHA-256 of the `codesign`-extracted entitlements and requires it to match the archived app; manifest verification re-extracts and compares the digest with both source and ZIP apps. The packaging contract suite passes, including the forged-digest rejection. Task 2.1 and 2.3 contracts are now evidence-backed. This does not create or approve a real RC artifact and does not change application permissions or the public feed.
- Independent review found that candidate manifest verification could accept a different, otherwise valid ZIP checksum file. A new RED fixture reproduced that false PASS; the verifier now requires the adjacent `<ZIP basename>.sha256` file, exact checksum-file bytes, and equality with manifest `Archive SHA-256`, matching the existing DMG rule. The no-entitlements source app also has a direct packager rejection fixture. The expanded 25-case packaging suite passes; this does not replace real final-candidate artifact verification.
- The direct public-feed fixture now makes its appcast file and parent directory read-only during the successful packager run, then checks unchanged bytes and clean Git state. Independent review found no further blocking correctness or security issue; a one-off DMG detach race failed during concurrent test activity, while a sequential rerun passed. The candidate-only `codesign` dependency remains scoped to candidate manifest verification.
- On clean commit `c7b63cc88969a28a7ec7a16e662707fbd55a6185`, a real local Universal Release Xcode build succeeded and produced an `x86_64 arm64`, ad-hoc signed `1.1.0 (8)` app. An immutable internal RC from that build is retained under `build/releases/v1.1/rc.c7b63cc/` with the source app under `build/releases/v1.1/source-c7b63cc/`; its ZIP, DMG, checksum files, release notes, and manifest were reverified after publication to the output directory. Manifest ZIP SHA-256 is `c8031072b6a47f17e8fe19efe883a28bd8539b6586ff37d358dfa2df6e117081`, DMG SHA-256 is `3bba07971941f20b08957b0984b0b06c63d3c80f99d0fff0d8a09d64cb0fd3d5`, and app tree SHA-256 is `7a61a2acca1344504d72c07f18c7ba2c8b0ebfce4a3a403ee662c4b147c2964b`. The public appcast matched the fixed V1.0.5 baseline in both candidate commit and working tree. Task 2.5 is now complete for this internal candidate only; a later final candidate or clean-`main` release must be rebuilt and reverified on its own exact commit. No Developer ID, notarization, GUI QA, or public distribution is claimed.

### V1.1 release target task-state audit

- Read-only independent audit reconciled release-candidate OpenSpec tasks 1.1–1.5 with the existing version-target fixtures, scoped verifier, `1.1.0 (8)` metadata, current guide/QA/release-note examples, and retained V1.0.x history. The positive/negative target, release-configuration, version/build, Sparkle, release-identity, and supported-target checks passed at `b9b5796`; those five previously unchecked tasks are now marked complete. This is task-state reconciliation only, not a new RC build, signing, notarization, or distribution approval.
- A second read-only audit and passing packaging, DMG, Sparkle-artifact, and public-appcast baseline tests support marking tasks 2.2, 2.4, and 3.1–3.5 complete. Tasks 2.1 and 2.3 remain open: the no-public-appcast-write contract is not a direct packager fixture, and the manifest does not yet explicitly link the app's entitlements. Task 2.5 also stays open until a real candidate ZIP and manifest from the exact commit are retained and verified. These are tooling checks, not a claim that a real `b9b5796` RC artifact has been retained or approved.

### V1.1 supported-macOS producer contract, in progress

- 为 PD-022 增加测试先行的附件校验合同：测试进程保留的主机原文、摘要、候选提交、唯一运行 ID、runner、架构和设备标识必须与 xcresult 导出的附件 manifest 及原始 `sw_vers` 文件一致；macOS 14/15 两次运行合并时必须覆盖两个版本且 run ID 不重复。七个合成正负例通过。
- `SupportedMacOSEvidenceTests` 现已保留 JSON 附件，工作流注入候选提交、唯一运行 ID、runner 与原始 `sw_vers` 文件路径；同机聚焦探针在 macOS 26.5.2 上通过且证实 `xcresulttool` 可导出附件。此探针不是 macOS 14/15 的完整套件证据。
- 独立 review 指出仅用环境变量绑定候选提交、只验证 XCTest 不验证 Debug/Release build 均可能误报。测试宿主 Info.plist 现在嵌入工作流 checkout 的提交号和运行 ID，XCTest 在产生附件前要求两者与请求一致，并把 `sourceCommit` 留在附件供二次复验；本机正确提交的聚焦探针通过 1/1，故意注入不同提交时按预期失败 1/1（`xcodebuild` 退出 65）。工作流实际执行保留的命令文件，并在三项运行后才生成 per-run JSON。
- `supported-macos-evidence.py` 现提供 `produce-run`、`merge` 与 `verify`：每个 runner 的 producer 校验干净提交、完整 XCTest、主机原文和 xcresult 测试节点及附件，以及同一设备上的 Debug/Release build 命令、结果、含提交/运行 ID 标记的 App ZIP 和树摘要；合并器只接受同提交、不同运行 ID 的 14/15 两次运行；readiness 重新导出附件、解包复验 App 并复验三套结果。35 项合成正负例、工作流结构测试通过；真实本机 Debug ZIP 经 `ditto` 归档并通过产品身份解析。当前本机完整 XCTest 741 项中 739 通过、2 项按环境门禁跳过（FTS scale、supported-macOS 主机附件），零失败。这些仍不是 14/15 兼容性证据；工作流尚未推送或执行，PD-022 与兼容性门禁不能关闭。

### V1.1 macOS 14/15 evidence producer alignment, partial

- RED/GREEN 工作流合同发现手动 macOS 14/15 矩阵使用通用 `platform=macOS`，而 readiness 要求 `platform=macOS,arch=arm64`；因此旧工作流即使成功，也无法直接满足当前证据契约。
- 工作流现在对 XCTest、Debug 和 Release 使用一致的 arm64 destination，并把原始 `sw_vers` 输出及其 SHA-256 作为独立文件上传。静态合同测试通过；工作流尚未获授权推送或执行。
- readiness 新增原始 `sw_vers` 物理文件和 SHA-256 要求，直接从 xcresult summary 核对测试设备的 OS 版本、build、平台及 arm64 架构。六个单元场景覆盖有效匹配、其他系统重标、摘要篡改、build 不符、架构不符及软链接原文；这是版本错配防线，不是可信同次运行 attestation。
- 独立审查发现真实证据成功路径缺少 Python loader import，且一项测试的 xcresult 仍可能被伪装为完整兼容矩阵。新增 RED/GREEN 回归后，readiness 现在能装载校验模块，并要求至少 700 项 XCTest、零失败/预期失败、至多一个既有 opt-in scale 跳过，同时拒绝 `-only-testing:` 和 `-skip-testing:` 命令。此最小数量仅对应 V1.1 当前约 740 项套件，仍不证明命令文本由可信 producer 生成。
- 主机原文与 xcresult 同次运行标识的技术绑定已接入 producer/verifier；正式 macOS 14/15 运行尚未执行，也没有可供 final readiness 使用的两机 JSON。PD-022、PD-018 和相关发布门禁继续开放；应用运行时、数据库及权限没有变化。

### V1.1 manual QA final-outcome guard, in progress

- A RED/GREEN validator regression found that `N/A`, `❌ Fail`, and `⚠️ Blocked` could remain in V1.1 manual feature or upgrade failure rows while strict-final readiness only required six upgrade success rows. Strict-final now requests exact `✅ Pass` for the required Pinned Slots, Application Rules, Tags/Collections, Search V2, and all twelve upgrade rows. This is a fail-closed technical guard, not direct manual QA evidence or a product waiver; PD-024 stays open for scope decisions.

### Search V2 scale evidence provenance, in progress

- PD-021 audit found that the old scale runner treated the readiness command's comma-separated `10k,50k,100k` value as one unsupported tier, allowing the expensive performance test to skip. The readiness JSON contract also accepted caller-authored summaries without reading the XCTest attachment.
- Added a strict three-tier, 20-sample input check and negative fixtures for missing, repeated, reordered, and invalid tiers. Retained per-tier xcresults, machine attachments, raw output, and fixture manifests are now bound to candidate commit and run ID and re-exported during verification. A RED/GREEN regression fixed xcresult hashing before its first attachment export. At clean `2013588`, the real 10k/50k/100k Release run passed 6/6 tests per tier with no skips; p95 was 15.863/82.918/188.402 ms against 100/250/500 ms limits and peak RSS was 118,439,936/136,986,624/164,626,432 bytes. Independent review reverified the retained evidence with no finding. PD-021 and release task 5.4 are resolved; the final RC must run the matrix again on its exact commit, and PD-014 plus all other release gates remain open.

## 2026-10-04

### V1.1 manual QA candidate binding

- The manual QA validator previously checked candidate artifact and evidence paths for existence, while readiness verified its command-line candidate independently. A record from another candidate could therefore be mixed into the same readiness run.
- Readiness now passes its exact manifest, DMG, ZIP, isolated appcast, upgrade directory, platform, coverage, full-test, build, and scale evidence paths to the record validator. The validator requires all eleven together and compares each record reference to that context; its existing manifest checks still verify commit, version/build, package checksums, and signing summary.
- Added candidate A/B regression fixtures covering mismatched physical references for all eleven fields, matching references, and incomplete context. The QA validator and V1.1 readiness self-tests pass. Independent review found one missing-test coverage gap, which commit `1f079bd` closed; the final review found no Critical or Important issue. The change affects release evidence validation only; application data and runtime behavior are unchanged.

### V1.1 public appcast baseline gate

- The readiness drift check previously compared the working public feed with the candidate commit's copy. A candidate commit that had already changed `docs/appcast.xml` could therefore pass its own comparison.
- Fixed the comparison to the published V1.0.5 `main` commit `6675a9b5d345d8c119de03099f318784383ea4b0`. The verifier checks that the candidate descends from that commit and that both the candidate blob and working-tree file match its public appcast.
- Added a disposable Git fixture that accepts an unchanged candidate and rejects candidate-commit drift, working-tree drift, a missing baseline, and a non-ancestor baseline. This changes release evidence only; it does not modify the public feed, application runtime, database, or permissions.
- The targeted Git regression and V1.1 readiness self-test passed after commit `3f9309d`; independent review found no Critical or Important issue. PD-026 is recorded as resolved while all other pending release gates remain separate.

## 2026-09-21

### Clipboard history panel freeze and memory-growth mitigation

- Investigation found no classic retain cycle, but identified synchronous SQLite history loading on the main actor and row-level appearance callbacks that could trigger repeated pagination while the panel was being presented.
- Commit `4a19f03` limits pagination appearance callbacks to the final history row. Commit `152b3a7` moves production first-page history reads and clipboard-change refreshes to a detached read-only SQLite connection and applies only the latest generation's result on the main actor. Commit `f94fb3c` propagates superseding cancellation into that detached read task, with cancellation checkpoints around the SQLite fetch stages.
- Added regression coverage for the pagination trigger, asynchronous history loading, and cancellation of a superseded read. Static Swift parsing and Xcode file-reference validation pass. The current-head targeted Xcode run passed 25/25 tests (`ClipboardHistoryViewModelTests` 24, `HistoryTimelinePaginationTests` 1), and the current-head full suite passed 740 tests with 1 skipped and 0 failures.
- Remaining performance follow-up: profile long-text/OCR-heavy datasets with Instruments and verify bounded resident memory during repeated open/close and sustained scrolling.

## 2026-08-12

### AI token usage summary refresh fix

- Bug: after successful AI polishing, an already-open Settings view could continue showing zero token totals; a provider-returned model alias could also leave Current Model at zero.
- Root cause: usage persistence had no change notification for the existing `SettingsViewModel`, and records used the provider response model rather than the configured request model used by Settings filtering.
- Fix: successful new usage inserts and successful Clear All Data token deletion publish a local change notification, Settings refreshes aggregates on the main run loop, and records are attributed to the captured configured request model. Duplicate provider request IDs remain exact-once and do not emit a false change; failed token deletion does not report a change.
- Regression: targeted service and Settings tests reproduced the zero-total paths before the fix and passed after it, including successful/failed Clear All Data notification behavior. No existing token rows are rewritten.
- Compatibility: no schema migration, remote telemetry, credential change, clipboard-data change, or new permission is introduced.

### V1.0.3 appcast verification compatibility fix

- Bug: the committed Sparkle appcast verifier was locked to V1.0.2 metadata, so a valid V1.0.3 feed and update archive failed the release-readiness gate.
- Root cause: archive name, download URL, semantic version, and build number were fixed constants instead of explicit release inputs.
- Fix: added validated `--expected-version`, `--expected-build`, and `--expected-url` options while retaining V1.0.2 defaults for existing release procedures. The expected archive name is derived from the HTTPS URL and matched against the local ZIP.
- Regression: the original V1.0.2 fixture suite remains green, and a new V1.0.3 fixture plus the real `MacPasteHistory-1.0.3-5.zip` and `docs/appcast.xml` all pass.
- Compatibility: no application runtime behavior, database data, system permission, or clipboard content is changed.

## 2026-08-11

### V1.0.2 DMG and GitHub formal release

- Packaged the verified universal `1.0.2 (4)` Release application as `MacPasteHistory-1.0.2-4.dmg`, with the app and an `/Applications` shortcut for drag installation.
- Verified the DMG checksum, mounted it read-only, confirmed the embedded app version/build and `x86_64 arm64` architectures, and matched the mounted executable SHA-256 against the source Release bundle.
- Prepared both existing `v1.0.1` and `V1.0.2` GitHub Releases to move from Pre-release to formal release status, with V1.0.2 becoming the latest release, and synchronized their titles, release notes, and downloadable release-note assets.
- Distribution boundary: the application remains ad-hoc signed and is not Apple-notarized. Formal GitHub Release status does not imply Developer ID signing or notarization.

### URL action menu consistency fix

- Bug: URL history rows exposed generic text transformations in the inline menu, while opening All Actions showed only URL-specific operations.
- Root cause: the inline menu treated an action's broad executable `supportedTypes` as its recommendation rule, but the command palette used `ContentActionSuitabilityPolicy`.
- Fix: both entry points now use the same suitability policy. AI polishing remains available for plain text and is excluded from structured URL recommendations.
- Regression: targeted tests cover URL menu parity and the plain-text-only AI polishing boundary. No database repair, migration, permission change, or historical-data compatibility work is required.

### Added

- Pinned the Sparkle dependency to exact version `2.9.2` and committed the resolved package revision.
- Added a main-actor `UpdateDriving` boundary, Sparkle KVO/Combine driver, shared `UpdateService`, and About controls for manual and automatic update checks.
- Made `AppDelegate` own one updater service and inject the same instance into both Settings entry points.

### Fixed

- Subscribed `UpdateService` to driver-originated `automaticallyChecksForUpdates` changes so Sparkle's authorization UI cannot leave the About toggle stale on a later launch.
- Kept preference synchronization one-way: the explicit user setter writes to Sparkle, while KVO publishers only refresh service state and never write back.
- Added a main-actor update status stream driven by Sparkle's real found-update, no-update, and abort delegate callbacks. The About page now shows checking, latest-version, available-version, and localized failure summaries and prevents concurrent manual checks.
- Declared Sparkle gentle scheduled-reminder support for the dockless `LSUIElement` app. Update sessions temporarily expose and badge the Dock icon, clear attention state, and restore accessory mode without overriding a user's visible-Dock preference.
- Added the missing `AppVersionProviding` protocol and kept `AppVersionInfo` as its Bundle-backed implementation so Settings version rendering remains injectable.

### Architecture and UI ownership

- The app owns updater availability, preference presentation, a concise update-status summary, and the Dock visibility reminder needed by a background app.
- Sparkle's standard updater controller owns the complete progress, release-notes, download, authorization, installation, cancellation, error-dialog, and relaunch experience.

### Security and release readiness

- Configured the fixed HTTPS GitHub Pages feed, the Sparkle EdDSA public key, Installer/Downloader XPC services, and exact sandbox Mach lookup exceptions while keeping main-app network client/server access disabled.
- Added fail-closed static verifiers for V1.0.1 version/build metadata, Sparkle configuration, sandbox entitlements, embedded framework/XPC services, formal update archives, checksums, and appcast structure.
- Kept the EdDSA private key outside the repository and logs. No Developer ID artifact, notarization, formal signed appcast/archive pair, GitHub publication, or public upgrade is claimed without direct evidence.

### Verification

- `UpdateServiceTests` passed with 10 tests and 0 failures, including driver-originated preference synchronization, manual-check state, real Sparkle callback outcomes, and gentle reminder behavior. `AppVersionInfoTests` passed with 3 tests and 0 failures, including the injectable provider contract.
- `BrandAndInteractionTests` and `LocalizationCoverageTests` passed with 10 tests and 0 failures.
- `scripts/validate-xcode-file-references.sh` passed with 175 Swift references checked and 0 missing.
- The full macOS test suite passed with 277 tests and 0 failures while resolving Sparkle `2.9.2`. The generic macOS Release build and embedded Sparkle framework/Installer/Downloader XPC inspection also passed.

### Compatibility

- No database migration, clipboard data change or new system permission is introduced in this phase.

### Sensitive-content control and documentation

- Added persisted `filterSensitiveContent` behavior with a missing-value default of `true`; upgraded installations therefore retain the privacy-safe behavior.
- Added a first-disable confirmation that discloses the local unencrypted SQLite storage risk. Cancelling keeps filtering enabled; re-enabling takes effect immediately.
- Kept the capture pipeline unchanged except for bypassing the detector when the user has explicitly disabled it. Multiline text, quotes, URLs, Chinese text, and Emoji remain intact, and clipboard payloads are never logged.
- Added two deterministic, clearly synthetic manual QA fixtures for the enabled/disabled filtering regression. The verifier checks fixed SHA-256 values and reports only filenames, counts, and status.
- Updated both READMEs, the privacy policy, V1.0.1 changelog, release guide, and manual QA template with filtering, local-storage risk, automatic/manual update behavior, GitHub-hosted update requests, and the no-upload boundary.

### V1.0.1 release evidence boundary

- Version `1.0.1` build `2`, the shared updater, Sparkle package/configuration, Release bundle embedding, and local verification tooling are implemented.
- GUI filtering QA, Developer ID signing, notarization, genuine Sparkle EdDSA release artifacts, a local HTTPS V1.0.0 → V1.0.1 rehearsal, public GitHub assets/appcast, and cross-device upgrade QA remain incomplete until direct evidence exists.
- No remote publication, Git push, GitHub Release mutation, or GitHub Pages mutation was performed.

### Task 8 verification

- Manual fixture verifier TDD RED failed only because the two new sensitive fixtures were absent; the GREEN run passed with 7 text fixtures, 2 image fixtures, and 0 violations.
- Release configuration and Sparkle artifact-tooling self-tests passed, including 9 configuration negative cases, 1 positive bundle case, and the expected unsigned/formally unsigned failures.
- Xcode file references, Sparkle configuration, version/build, entitlements, supported macOS target, release identity, privacy usage descriptions, privacy-log safety, and privacy-preserving credential-pattern scans passed.
- The complete macOS XCTest suite passed with 271 tests and 0 failures. The generic macOS Release build succeeded, and the built bundle passed Sparkle framework, Installer XPC, and Downloader XPC inspection.
- Automated install preflight passed for an isolated V1.0.1 (2) app copy and SQLite initialization. The broader Release smoke run printed successful intermediate checks but terminated before its final status, so it is not counted as a completed gate.
- `--strict-final` exited 1 as required while the manual QA record, formal Developer ID/notarized artifacts, real appcast/ZIP, signing identity, V1.0.0 → V1.0.1 upgrade evidence, QA session, and OpenSpec CLI evidence remain unavailable.

## 2026-08-07

### Added

- Added a persisted `config.appAppearance` preference with Follow System, Light, and Dark choices that apply immediately across the app.
- Added a centralized content-action suitability policy so the action palette only displays operations appropriate for the active content classification.
- Upgraded clipboard capture to persist complete classification, including SQL and shell, and reclassified content when opening actions to support existing records and OCR text.
- Aligned Base64 classification with Unicode text decoding so Base64-encoded Chinese content keeps its decode actions instead of falling back to plain text.

### Verification

- Added appearance default, invalid-value fallback, persistence, immediate-apply, complete capture classification, nine-type action filtering, and OCR classification regressions.
- The targeted appearance, settings, clipboard monitor, and action-panel suite passed with 36 tests and 0 failures.
- The final coverage-enabled suite passed with 240 tests and 0 failures; the new appearance model/service and action suitability policy reached 100%, 90.48%, and 95.65% line coverage respectively, while the updated action panel, clipboard monitor, and configuration paths each remained above 80%.
- The final non-coverage suite, including direct AppKit Aqua/Dark Aqua/system mapping, passed with 241 tests and 0 failures.

### Compatibility

- No database migration, data repair, new system permission, network access, or restart is required.

### Fixed

- Completed the structured content-action set for JSON, JWT, SQL, timestamps, URL values, Base64, and text case conversion, including strict invalid-input handling and action-specific copy variants.
- Routed OCR-backed image records through their recognized text while keeping raw images limited to binary-compatible actions.
- Added an explicit failed-action presentation so invalid transformations cannot be mistaken for an empty successful result.
- Localized action names, detected content types, action summaries, shortcut labels, preview controls, and detailed failure/notices across English, Simplified Chinese, and Traditional Chinese.
- Made the System language option honor the current Apple language preference instead of falling back to the development language.
- Allowed Base64 encoding to accept arbitrary Unicode text through the same validation path used by the action panel.
- Made Base64 validity checks accept binary payloads without incorrectly requiring decoded UTF-8 text.
- Added image-to-Base64 conversion using the original image file bytes, with background file loading and an explicit missing-image failure.
- Completed the audited developer actions: four-space JSON formatting, strict URL decoding, printable-text Base64 decoding, structured JWT claims and expiry status, local-date timestamp parsing, and comment-safe SQL whitespace folding.
- Routed OCR-backed image records through text actions while keeping raw image Base64 encoding on the binary path.
- Added read-only action failure presentation, per-result copy buttons, recommended-first applicable action filtering, expanded syntax highlighting, and complete English/Simplified Chinese/Traditional Chinese action labels.

### Root Cause

- The action panel treated every image session as binary input, including OCR records that already contained recognized text, and exposed text-only actions for raw images.
- Several user-facing values were rendered from stable enum/action identifiers directly, while newly introduced literal and dynamic localization keys were absent from one or more language bundles.
- Failed actions retained preview controls and an empty output, which made the error indistinguishable from a valid empty transformation.
- The Base64 encoder reused decode validation, so ordinary text such as Chinese was rejected before encoding.
- Base64 validation attempted to render decoded bytes as UTF-8 even though valid Base64 can represent arbitrary binary data.
- Image action sessions supplied an empty text value and had no binary-input execution path.
- Several action categories had only shallow happy-path tests, so incomplete JWT/timestamp behavior, SQL comment handling, invalid URL decoding, missing localization keys, and unusable image recommendations were not detected.
- The preview stored copy variants and failure state but did not render them.

### Verification

- Added regression coverage for all registered action IDs, Unicode Base64, JSON/JWT/SQL/timestamp/URL edge cases, syntax token kinds, OCR/raw-image routing, failed-action state, dynamic localization keys, System-language selection, and localized persisted action summaries.
- Targeted content-action and localization regression tests passed with 25 tests and 0 failures before the full-suite verification.
- The complete coverage-enabled `MacPasteHistory` test suite passed with 232 tests and 0 failures; directly modified action, localization, shortcut, and action-panel logic was covered at 86%–100%, apart from the small detected-type value mapper exercised through localization assertions.
- Localization syntax validation, three-language key parity, literal-key coverage, Xcode file-reference validation, privacy-log scanning, and `git diff --check` all passed.
- Added executor-level Unicode encoding coverage, binary validation coverage, and action-panel image encoding/missing-file coverage.
- Updated presentation assertions to follow the active localization and system byte-count formatting instead of assuming English output.
- Stabilized the concurrent search-generation regression test by advancing each controlled debounce and provider request in deterministic order.
- Targeted `Base64ContentActionsTests`, `ContentActionPanelViewModelTests`, `HistoryRowPresentationTests`, and `SearchCoordinatorTests` passed with 11 tests and 0 failures.
- The complete `MacPasteHistory` test suite passed with 219 tests and 0 failures.
- The expanded action regression suite passed with 27 tests and 0 failures across all 24 registered action IDs, error paths, OCR routing, localization, and syntax highlighting.
- The final coverage-enabled suite passed with 232 tests and 0 failures; audited action logic, action palette, result preview, action ViewModel, and real local OCR paths each reached at least 83% line coverage, with OCR at 96.59%.

### Compatibility

- No database migration, data repair, new permission, or network access is required.

## 2026-08-05

### Changed

- Refreshed the GitHub README and all four release screenshots from the current 粘易 Release build using isolated synthetic clipboard data; the documentation now shows the timeline overlay, image detail, categorized Settings, and Privacy controls.
- Added a centralized Accessibility permission service. An untrusted first launch now shows one reminder, and every blocked automatic-paste attempt keeps the history panel open and shows localized guidance with an “Open System Settings” action.
- Rebuilt the history overlay from the selected Context Timeline design, with a recent-source ribbon, chronological sections, inline keyboard selection, compact filtering, and clearer paste affordances.
- Reorganized Settings into General, Privacy, and Storage and Data categories, and rebuilt history detail as a fixed-header/fixed-action sheet with independently scrolling content.
- Renamed the user-facing product to 粘易 while retaining `com.peibin.MacPasteHistory`, the `MacPasteHistory` Swift module, and the existing Application Support directory.
- Replaced the multi-element clipboard mark with an original graphite folded-paper loop icon and a matching one-color menu bar reduction, improving recognition at Dock and 18-point menu sizes.
- Changed history-row single click to restore the selected clipboard item, dismiss the overlay, reactivate the previous foreground app, and send `Command + V`; details now use a dedicated info button.

### Fixed

- Suppressed the history list's default keyboard focus effect while keeping arrow-key and Enter navigation available.
- Kept track of the last non-粘易 foreground application and force-activated it before dispatching the paste command.
- Reused the application-level shortcut service in both Settings entry points, eliminating duplicate Carbon hotkey registration conflicts.
- Replaced the standard clipboard history window with a rounded, translucent top overlay.
- Prevented global shortcut invocation from activating a normal app window and switching away from the current fullscreen Space.
- Added outside-click and Escape dismissal while preserving keyboard navigation and double-click paste behavior.
- Fixed the history panel becoming unresponsive after opening a record detail Sheet.

### Root Cause

- The keyboard-focusable history `ScrollView` drew its system focus ring across the full list bounds, leaving a blue line at both edges.
- Paste targeting only sampled the current foreground app when the panel opened; after 粘易 became foreground, the previous target could be lost, and activation used no options.
- Each Settings view created its own `ShortcutService`; the app delegate already owned the registered global shortcut, so the second Carbon registration returned a hotkey-exists conflict.
- `AppDelegate` created history with a standard titled `NSWindow` and called `NSApp.activate(ignoringOtherApps:)`; macOS therefore activated the app on its own Space when invoked over a fullscreen application.
- The overlay initially hid itself synchronously from `resignKey()`. Opening a SwiftUI detail Sheet also makes the parent resign key status, so the parent was hidden while its modal Sheet remained active.

### Verification

- Added five unit tests covering one-time launch reminders, repeat reminders on blocked paste, granted-permission behavior, the Accessibility System Settings URL, and the system authorization adapter.
- The final full test suite passed with 120 tests and 0 failures after the permission reminder integration; the new service reached 87.88% line coverage.
- Added regression coverage for focus-ring suppression, previous-app selection and activation, and application-level shortcut-service reuse; the targeted suite passed with 7 tests and 0 failures.
- The final full test suite passed with 115 tests and 0 failures.
- Added timeline organization tests for recent/today/earlier grouping, empty-group omission, and deduplicated source ordering; the targeted suite passed with 8 tests and 0 failures.
- Completed a same-canvas visual comparison against design option 3; `design-qa.md` records a passing result with no actionable P0/P1/P2 findings.
- Added brand and row-interaction regression tests; the final full test suite passed with 107 tests and 0 failures.
- App icon verification passed for all 10 macOS icon slots and both 18/36-pixel menu bar template assets.
- Release identity and Xcode file-reference validation passed after regenerating the project.
- Added `HistoryPanelWindowTests` for nonactivating style, fullscreen auxiliary behavior, cross-Space behavior, popup level, key input support, transparency, and top-center positioning.
- Added focus-policy regression tests covering attached Sheets, regained key status, and genuine outside focus changes.
- Targeted window tests passed with 7 tests and 0 failures; the window module remains above 96% line coverage.
- The overlay regression test suite passed with 105 tests and 0 failures before the branding and direct-paste additions.
- Manual fullscreen verification remains required against representative native and third-party applications.

### Compatibility

- No database migration, data repair, new permission, or clipboard-history format change is required.

## 2026-07-02

### Added

- Initialized git repository.
- Installed and used XcodeGen to generate `MacPasteHistory.xcodeproj`.
- Added initial macOS SwiftUI app structure under `MacPasteHistory/`.
- Added menu bar status item, main window, settings window, Application Support directory setup, SQLite opening, logging, and default settings.
- Added initial unit tests for default settings.
- Added text clipboard monitoring based on pasteboard `changeCount`.
- Added plain text reading, text hash normalization, restore skip guard, and clipboard writing.
- Added SQLite migration tracking and the `clipboard_history` table.
- Added `ClipboardHistoryRepository` for text save, dedupe, search, delete, and clear operations.
- Added main panel text history list with search, previews, relative time, restore, delete, and clear actions.
- Added unit tests for text hash, pasteboard reading/writing, monitor behavior, and repository behavior.
- Added bounded history previews, friendly time formatting, detail viewing, favorite/unfavorite actions, favorites-only filtering, content type filtering, and paginated history loading.
- Added unit tests for history display formatting, favorite persistence, repository filters, repository pagination, and ViewModel filter/loading behavior.
- Added PNG/TIFF image clipboard reading, TIFF-to-PNG normalization, image file and thumbnail storage, image metadata persistence, image hash deduplication, image restore, delete cleanup, and image history previews/detail display.
- Added Finder image file copy detection through pasteboard file URLs, with non-image file URLs ignored.
- Added tests for image reading, storage limits, thumbnail creation, repository metadata, monitor image capture, recording gating, restore, and cleanup.
- Added tests for Finder image file URL reading and non-image file URL skipping.
- Added persisted total storage cap configuration and wired cleanup to use the total storage cap instead of the single-image size limit.
- Stabilized image dimension tests by generating deterministic pixel-sized bitmap fixtures.
- Added tests for total storage cap defaults and persistence.
- Added release user guide and privacy policy drafts.
- Added XcodeGen-managed entitlements wiring and Release build optimization/signing settings for local release validation.
- Added a local Release smoke-test script for sandbox entitlement, launch, text capture, image capture, and quit validation.
- Extended the Release smoke-test script to cover large text, large image metadata, and expired image startup cleanup.
- Extended the Release smoke-test script to launch a temporary installed app copy, verify restart persistence, and validate Release startup cleanup for count limits, favorite preservation, and storage caps.
- Extended the Release smoke-test script to verify oversized images are skipped without database records, original files, or thumbnail files.
- Updated the Release smoke-test script to launch the Release app with an isolated temporary App Support directory so synthetic QA data does not touch the user's real history database.
- Added an `ApplicationSupportService` override path for isolated release and test runs.
- Added `scripts/preview-release-app.sh` for repeatable local Release preview, with optional isolated data mode for manual QA.
- Added `scripts/seed-preview-data.sh` and `scripts/preview-release-app.sh --seed-preview-data` so local Release previews can launch with synthetic text and image history in an isolated App Support directory.
- Added `docs/release/manual-qa-record.md` to capture manual release evidence that cannot be proven by automation.
- Added `scripts/release-qa-baseline.sh` to generate Markdown baseline evidence for manual Release QA records.
- Added `scripts/package-release-qa-build.sh` to create a zipped Release QA package, checksum, and manifest for cross-machine compatibility testing.
- Added `scripts/verify-release-qa-package.sh` to validate QA package checksums, app bundle metadata, architectures, signing, and Sandbox entitlement before manual testing.
- Added `scripts/generate-manual-qa-fixtures.swift` to create synthetic text, code, chat, large-text, and image fixtures for manual common-app Release QA.
- Added `scripts/start-manual-release-qa-session.sh` to prepare a timestamped manual Release QA session workspace with package artifacts, verification output, baseline evidence, fixtures, and a QA record copy.
- Added `scripts/validate-manual-qa-record.sh` to catch incomplete manual Release QA records before final release approval.
- Added `scripts/validate-xcode-file-references.sh` to regenerate the Xcode project and verify Swift file references resolve to real files.
- Wired Xcode file-reference validation into Release preview, QA packaging, and Release smoke-test build entry points, with a lock around XcodeGen so concurrent release scripts do not corrupt or race project generation.
- Added `scripts/release-readiness-report.sh` to aggregate Xcode file references, Xcode authorization, signing identities, release docs, screenshot assets, manual QA record validation, and git status into a final Markdown readiness report.
- Added `scripts/prefill-manual-qa-record.sh` and wired it into manual Release QA session setup so objective build, package, signing, current-machine, and fixture fields are filled without marking manual QA scenarios as passed.
- Added `scripts/scan-privacy-log-safety.sh`, switched the central Logger wrapper to OSLog private privacy by default, and wired the scan into the release readiness report.
- Added `scripts/verify-privacy-usage-descriptions.sh` and wired Info.plist privacy usage description validation into the release readiness report.
- Added `scripts/release-install-preflight.sh` to copy a Release app into a temporary install directory, launch it with isolated sandbox-container data, verify SQLite schema initialization, and confirm quit behavior.
- Wired the Release install preflight into `scripts/release-readiness-report.sh` so the final readiness gate launches a copied Release app, verifies isolated local storage initialization, and confirms quit behavior by default.
- Wired `scripts/release-smoke-test.sh` into `scripts/release-readiness-report.sh` so the final readiness gate also runs sandbox, synthetic clipboard capture, restart persistence, large-content, oversized-image, and cleanup checks by default.
- Required explicit double-click paste evidence in the manual Release QA record and validator.
- Required manual Release QA records to retain the expected environment, common-app, and privacy/safety evidence rows.
- Scoped manual Release QA required-row validation to the matching Markdown sections so misplaced rows do not satisfy the checklist.
- Added reproducible App Icon generation and verification scripts, generated the macOS AppIcon PNG set, and wired icon verification into the release readiness report.
- Added `scripts/verify-release-screenshot-assets.sh` and wired screenshot PNG dimension validation into the release readiness report.
- Added `scripts/verify-manual-qa-fixtures.sh` and wired synthetic manual QA fixture generation validation into the release readiness report.
- Updated manual Release QA session README generation to list the required static release checks, install preflight, manual-record validation, and final readiness report in execution order.
- Added `--json-output` to `scripts/release-readiness-report.sh` so release gates can emit a machine-readable status, checks, blockers, warnings, and remaining evidence summary alongside Markdown.
- Added `--strict-final` to `scripts/release-readiness-report.sh` so final distribution checks fail when any warning remains.
- Added `scripts/verify-supported-macos-targets.sh` and wired it into release readiness checks to keep project, Info.plist, release docs, and macOS QA matrix support targets aligned.
- Added `scripts/verify-release-version-build.sh` and wired it into release readiness checks to keep Info.plist, release docs, and manual QA version/build declarations aligned.
- Added `scripts/verify-release-entitlements.sh` and wired it into release readiness checks to keep App Sandbox enabled while broad network, USB, and user-selected file access entitlements remain disabled.
- Added `scripts/verify-release-identity.sh` and wired it into release readiness checks to keep Bundle ID, product name, Info.plist path, and menu bar app identity aligned.
- Added `scripts/verify-xcode-authorization.sh` and wired release readiness Xcode authorization to its real PASS/FAIL status instead of reporting authorization as PASS when blockers exist.
- Added `scripts/verify-signing-identities.sh` and wired release readiness signing checks to report formal distribution failures and internal QA ad-hoc warnings consistently.
- Added `scripts/verify-release-app-signature.sh` and wired release readiness to verify the built Release app's signature, Team ID, Bundle ID, and Sandbox entitlement.
- Added `scripts/verify-manual-release-qa-session.sh` and wired manual QA session creation to generate `session-verification.md` for package, checksum, manifest, baseline, fixture, record, and README completeness.
- Added `--qa-session` to `scripts/release-readiness-report.sh` so final readiness checks can validate the generated manual QA session directory and warn when the session evidence is omitted.
- Added `scripts/verify-release-qa-baseline.sh` and wired manual QA session verification to validate the build, toolchain, signing, Sandbox, common-app, and remaining-evidence baseline fields.
- Added `scripts/verify-release-qa-manifest.sh` and wired manual QA session verification to validate package manifest fields, artifact paths, SHA-256 integrity, and embedded baseline evidence.
- Added the package manifest to manual QA record prefill and validation so final records reference the exact QA package manifest under test.
- Wired manual QA record validation to verify the referenced Package manifest file instead of only checking that the field is present.
- Wired manual QA record validation to reject Package manifests whose embedded baseline was generated from a dirty git worktree.
- Wired manual QA record validation to verify App path exists and matches the Packaged app listed in the Package manifest.
- Wired manual QA record validation to compare the recorded Package SHA-256 against the checksum file referenced by the Package manifest.
- Wired manual QA record validation to compare the Package verification summary against the manifest signature, Team ID, Sandbox, and checksum success result.
- Wired manual QA record validation to verify the referenced Fixture directory exists and contains the generated manual QA samples.
- Wired manual QA record validation to compare the recorded Git commit against the Package manifest commit.
- Wired manual QA record validation to compare the recorded Version / build against the Package manifest version.
- Wired manual QA record validation to compare the recorded Signing identity against the Package manifest signature, Team, and Sandbox state.
- Wired manual QA record validation to reject `Filled` placeholders in addition to `TBD` and `Not run`.
- Wired manual QA record validation to require the final Decision rows for readiness, blockers, follow-ups, and approver.
- Added OpenSpec release-change progress to `scripts/release-readiness-report.sh` so readiness reports and JSON output list the exact remaining release tasks.
- Added double-click paste from the history list: a successful restore closes the history window, reactivates the previous foreground app, and sends `Command + V`.
- Added `PasteCommandService` and tests for restore success/failure reporting plus paste command dispatch.
- Added a local release environment report script and snapshot for Xcode status, signing identities, machine architecture, macOS version, and common-app availability.
- Added `DataCleanupServiceTests` coverage for expired image file cleanup.
- Added `DataCleanupServiceTests` coverage for text count limits, image count limits, favorite-preserving image count limits, and image storage cap cleanup.
- Added `ClipboardDataClearService` and unit coverage for clearing all database records plus image and thumbnail files.
- Added `LoginItemService` using `SMAppService.mainApp` for the settings launch-at-login toggle, with service and ViewModel regression tests.
- Added reproducible release screenshot generation with synthetic, non-private App Store screenshot assets under `docs/release/screenshots/`.
- Fixed expired image cleanup so original and thumbnail files are removed before expired database rows are deleted.
- Fixed cleanup count-limit eviction so favorites count toward the configured total limit while remaining protected from deletion.
- Fixed main-list restore actions so mouse restore and Enter restore both write the selected item to the clipboard before showing feedback.
- Fixed image capture so the single-image size limit setting is read dynamically when saving images.

### Verification

- `xcodebuild build` passed for `MacPasteHistory`.
- `xcodebuild test` passed with 49 tests and 0 failures.
- `xcodebuild -configuration Release build` passed and produced a locally signed Release app.
- `codesign -d --entitlements :-` confirmed the Release app includes App Sandbox entitlements.
- `scripts/release-smoke-test.sh` passed on the current Apple Silicon Mac with a temporary installed app copy, isolated App Support directory, synthetic clipboard text, large text, PNG, large PNG, oversized-image skip, restart persistence, expired image cleanup, count-limit cleanup, favorite preservation, and storage-cap cleanup data.
- `scripts/preview-release-app.sh --help` and `scripts/preview-release-app.sh --build-only` passed, confirming the preview helper can build Release and print the current app path.
- `scripts/seed-preview-data.sh build/preview-seed-verify.*` generated an isolated preview database with 4 text items, 2 image items, and matching image/thumbnail files.
- `openspec validate prepare-release-testing-and-store-assets --strict` passed after adding the manual QA evidence template and final checklist corrections.
- Targeted `ApplicationSupportServiceTests` passed with 1 test and 0 failures after adding isolated App Support override coverage.
- Targeted `ImageStorageServiceTests` passed with 3 tests and 0 failures after adding dynamic single-image limit coverage.
- `scripts/release-environment-report.sh` confirmed Xcode is selected and licensed, the current machine is Apple Silicon, Chrome/Safari/VS Code/WeChat/DingTalk are installed, and no valid code signing identities are currently available.
- `xcodebuild -checkFirstLaunchStatus` exited with 0 after selecting `/Applications/Xcode.app/Contents/Developer`, confirming Xcode first-launch authorization is complete.
- Targeted `LoginItemServiceTests` passed with 3 tests and 0 failures after wiring launch-at-login registration.
- Targeted `SettingsViewModelTests` passed with 2 tests and 0 failures after covering settings registration and error rollback.
- `scripts/generate-release-screenshots.swift` generated 4 PNG assets; `file`, `sips`, and visual QA confirmed readable 5760x3600 screenshots without real clipboard data.
- `scripts/start-manual-release-qa-session.sh --help` and `scripts/start-manual-release-qa-session.sh --no-build --output-dir build/manual-release-qa-session-verify` passed, confirming the manual QA session helper can prepare package artifacts, verification output, baseline evidence, fixtures, and a QA record copy from the current Release build.
- `scripts/start-manual-release-qa-session.sh --no-build --output-dir build/manual-release-qa-session-prefill-verify` generated a prefilled QA record copy, and `scripts/validate-manual-qa-record.sh` correctly kept it failing because manual scenarios and distribution signing remain incomplete.
- `scripts/validate-manual-qa-record.sh docs/release/manual-qa-record.md` correctly failed on the unfilled template, and the same script passed against a filled synthetic record in `build/manual-qa-record-validate-pass.md`.
- `scripts/validate-xcode-file-references.sh` passed after regenerating `MacPasteHistory.xcodeproj`, checking that all Swift references, including `MacPasteHistory/Services/PrivacyService.swift`, resolve to existing files.
- `scripts/release-readiness-report.sh --output build/release-readiness-report.md` correctly failed on the current unfilled manual QA record and missing signing identities while passing Xcode, docs, and screenshot checks.
- `scripts/release-readiness-report.sh --allow-adhoc --manual-record build/manual-qa-record-validate-pass.md --output build/release-readiness-pass.md` passed against a filled synthetic record, with missing signing identities downgraded to an internal-QA warning.
- `scripts/scan-privacy-log-safety.sh` passed on current app sources, and a temporary violating Swift sample correctly failed for direct console logging and raw clipboard-content logging.
- `scripts/verify-privacy-usage-descriptions.sh` passed, confirming Info.plist includes non-placeholder pasteboard and accessibility usage descriptions.
- `scripts/release-install-preflight.sh --no-build` passed, confirming a copied Release app can launch from a temporary install directory, create isolated local storage in the app sandbox container, and quit cleanly.
- `scripts/release-readiness-report.sh` now includes the Release install preflight by default; final release remains blocked until signing identities and filled manual QA evidence are available.
- `scripts/release-smoke-test.sh` now emits `Status: PASS`, and the readiness report includes it by default before running install preflight with the existing Release build.
- `scripts/validate-manual-qa-record.sh --allow-adhoc build/manual-qa-record-validate-pass.md` correctly failed until the synthetic record included the required double-click paste workflow row.
- `scripts/validate-manual-qa-record.sh --allow-adhoc build/manual-qa-record-missing-matrices.md` correctly failed when required environment, common-app, or privacy rows were removed.
- `scripts/validate-manual-qa-record.sh --allow-adhoc build/manual-qa-record-wrong-section-row.md` correctly failed when a required common-app row appeared outside the Common App Copy Matrix section.
- `scripts/generate-app-icon.swift` generated all 10 macOS AppIcon PNG slots, and `scripts/verify-app-icon-assets.sh` confirmed unique filenames and expected pixel dimensions.
- `scripts/verify-release-screenshot-assets.sh` confirmed all 4 release screenshots are readable 5760x3600 PNG files.
- `scripts/verify-manual-qa-fixtures.sh` generated and validated the browser, VS Code, chat, large-text, standard-image, large-image, and README fixtures.
- `scripts/release-readiness-report.sh --json-output build/release-readiness-green.json --output build/release-readiness-green.md --skip-release-smoke --skip-install-preflight --allow-adhoc --manual-record build/manual-qa-record-double-click-pass.md` produced a valid `pass` JSON summary with 13 checks and expected internal-QA warnings.
- `scripts/release-readiness-report.sh --json-output build/release-readiness-template-fail.json --output build/release-readiness-template-fail.md --skip-release-smoke --skip-install-preflight --manual-record docs/release/manual-qa-record.md` exited 1 and produced a valid `fail` JSON summary listing missing signing identity and incomplete manual QA record blockers.
- `scripts/release-readiness-report.sh --strict-final --json-output build/release-readiness-strict-fail.json --output build/release-readiness-strict-fail.md --skip-release-smoke --skip-install-preflight --allow-adhoc --manual-record build/manual-qa-record-double-click-pass.md` exited 1 and produced a valid `fail` JSON summary because strict final mode treats warnings as blockers.
- `scripts/verify-supported-macos-targets.sh` passed, confirming project.yml, Info.plist, release guide, and manual QA record all align on the macOS 14.0+ support target and required macOS coverage rows.
- `scripts/release-readiness-report.sh --json-output build/release-readiness-macos-targets.json --output build/release-readiness-macos-targets.md --skip-release-smoke --skip-install-preflight --allow-adhoc --manual-record build/manual-qa-record-double-click-pass.md` produced a valid `pass` JSON summary with the Supported macOS targets check included.
- `scripts/verify-release-version-build.sh` passed, confirming Info.plist, release guide, and manual QA record all align on version `0.1.0 (1)`.
- `scripts/release-readiness-report.sh --json-output build/release-readiness-version-build.json --output build/release-readiness-version-build.md --skip-release-smoke --skip-install-preflight --allow-adhoc --manual-record build/manual-qa-record-double-click-pass.md` produced a valid `pass` JSON summary with the Release version and build check included.
- `scripts/verify-release-entitlements.sh` passed, confirming `project.yml` binds `MacPasteHistory/MacPasteHistory.entitlements`, App Sandbox is enabled, and broad network, USB, and user-selected file access entitlements are disabled.
- `scripts/release-readiness-report.sh --json-output build/release-readiness-entitlements.json --output build/release-readiness-entitlements.md --skip-release-smoke --skip-install-preflight --allow-adhoc --manual-record build/manual-qa-record-double-click-pass.md` produced a valid `pass` JSON summary with the Release entitlements check included.
- `scripts/verify-release-identity.sh` passed, confirming `com.peibin.MacPasteHistory`, `MacPasteHistory`, the handwritten Info.plist path, and `LSUIElement = true`.
- `scripts/release-readiness-report.sh --json-output build/release-readiness-identity.json --output build/release-readiness-identity.md --skip-release-smoke --skip-install-preflight --allow-adhoc --manual-record build/manual-qa-record-double-click-pass.md` produced a valid `pass` JSON summary with the Release identity check included.
- `scripts/verify-xcode-authorization.sh` passed, confirming `/Applications/Xcode.app/Contents/Developer`, Xcode first-launch authorization, and Xcode license acceptance.
- `scripts/verify-signing-identities.sh --allow-adhoc` returned `WARN`, confirming the current machine still has `0 valid identities found` and formal distribution remains blocked until an Apple signing identity is installed.
- `scripts/verify-release-app-signature.sh --allow-adhoc` returned `WARN`, confirming the current Release app is `Signature=adhoc`, `TeamIdentifier=not set`, and Sandbox-entitled for internal QA only.
- `scripts/verify-manual-release-qa-session.sh <session-dir>` passed for a generated internal QA session, confirming package, checksum, manifest, package verification, baseline, fixtures, manual record copy, and README are present before manual testing.
- `scripts/release-readiness-report.sh --qa-session <session-dir> ...` produced a valid JSON summary with a passing Manual QA session check, while omitting `--qa-session` keeps a warning for strict final gates.
- `scripts/verify-release-qa-baseline.sh <baseline.md>` passed for a generated internal QA baseline and failed against an intentionally incomplete sample.
- `scripts/verify-release-qa-manifest.sh <manifest.md>` passed for a generated internal QA manifest and failed against an intentionally incomplete sample.
- `scripts/validate-manual-qa-record.sh --allow-adhoc build/manual-qa-record-double-click-pass.md` now fails when the required Package manifest field is absent.
- `scripts/validate-manual-qa-record.sh --allow-adhoc <record>` now fails when Package manifest points to a missing file and passes when it points to a valid generated manifest.
- `scripts/validate-manual-qa-record.sh --allow-adhoc <record>` now fails when the referenced Package manifest embeds a dirty Git worktree baseline.
- `scripts/validate-manual-qa-record.sh --allow-adhoc <record>` now fails when App path is missing, not a `.app`, or does not match the manifest Packaged app.
- `scripts/validate-manual-qa-record.sh --allow-adhoc <record>` now fails when Package SHA-256 differs from the manifest checksum file and passes when both values match.
- `scripts/validate-manual-qa-record.sh --allow-adhoc <record>` now fails when Package verification reports a mismatched signature, Team, Sandbox, or missing checksum success result.
- `scripts/validate-manual-qa-record.sh --allow-adhoc <record>` now fails when Fixture directory points to a missing or invalid generated fixture set.
- `scripts/validate-manual-qa-record.sh --allow-adhoc <record>` now fails when the record Git commit differs from the referenced Package manifest commit.
- `scripts/validate-manual-qa-record.sh --allow-adhoc <record>` now fails when the record Version / build differs from the referenced Package manifest version.
- `scripts/validate-manual-qa-record.sh --allow-adhoc <record>` now fails when the record Signing identity differs from the referenced Package manifest signature, Team, or Sandbox state.
- `scripts/validate-manual-qa-record.sh --allow-adhoc <record>` now fails when table rows still contain `Filled` placeholders.
- `scripts/validate-manual-qa-record.sh --allow-adhoc <record>` now fails when a required final Decision row is missing.
- `scripts/release-readiness-report.sh --json-output build/release-readiness-openspec-green.json ...` produced `openSpecProgress` as 4/19 with 15 remaining tasks and an OpenSpec progress warning.
- Targeted `ClipboardHistoryViewModelTests` and `PasteCommandServiceTests` passed with 9 tests and 0 failures after adding double-click paste support.
- `scripts/preview-release-app.sh --build-only` and `scripts/package-release-qa-build.sh --output-dir build/release-qa-entry-verify` passed in parallel after wiring Xcode file-reference validation into release entry points and serializing XcodeGen.
- `scripts/release-smoke-test.sh` passed after wiring Xcode file-reference validation into the Release smoke build entry point.
- Targeted `ClipboardDataClearServiceTests` passed with 1 test and 0 failures after extracting clear-all behavior into a service.
- Targeted `DataCleanupServiceTests` passed with 5 tests and 0 failures after adding count-limit and storage-cap cleanup coverage.
- Targeted `DataCleanupServiceTests` passed after reproducing and fixing expired image file cleanup.
- Targeted `ClipboardReaderTests` passed with 7 tests and 0 failures after adding Finder image file URL coverage.
- Targeted `ClipboardReaderTests`, `ClipboardMonitorTests`, and `UserDefaultsConfigTests` passed with 14 tests and 0 failures after fixing image fixture dimensions and storage cap persistence.

## 2026-08-11 — Opt-in Automatic Paste and AI Polishing

- Made Automatic Paste a persisted default-off setting and removed launch-time Accessibility guidance. History, keyboard, and action-output paste paths share the same live permission policy and clipboard-only fallback.
- Added Keychain-backed DeepSeek credentials, configurable `deepseek-v4-flash` model, first-use remote-processing disclosure, cancellable asynchronous polishing in the existing action preview, and localized error/usage presentation.
- Added migration 4 and exact-once provider token accounting without persisting prompts, source text, responses, history links, or credentials. Clear All Data removes token rows while leaving credential deletion explicit.
- Added focused policy, migration, repository, Keychain, mock-network, service, stale-result, settings, localization, and privacy-log coverage. Full device QA with a real synthetic DeepSeek request remains manual.

### Risks

- Text history still needs manual GUI verification for real app copy, restart, restore, delete, and clear workflows.
- History experience still needs manual GUI verification for large-list scroll smoothness and detail interaction polish.
- Image history still needs manual GUI verification for screenshot capture, browser-copied images, and pasting restored images into real apps.
- Release preparation still needs Apple Developer signing certificates, manual sandbox runtime QA, compatibility, common-app QA, and screenshot verification.

## 2026-08-12 — Stable Accessibility Identity Across Updates

- Reproduced the permission reset using immutable release artifacts: V1.0.0 and V1.0.3 keep `com.peibin.MacPasteHistory` but are ad-hoc signed, have no Team ID, and use different CDHash-only designated requirements.
- Confirmed `AccessibilityPermissionService` and `PasteCommandService` correctly query live TCC trust; no application-side TCC reset or permission bypass was added.
- Added `stabilize-accessibility-permission-across-updates` OpenSpec artifacts and PD-009 for the externally managed Developer ID/notarization prerequisites.
- Added a TDD-tested cross-version verifier that requires matching production bundle ID, expected Team ID, Developer ID authority, stable non-CDHash designated requirements, hardened runtime, and a notarized candidate.
- Integrated identity continuity into release readiness. Missing previous-release/Team evidence remains a warning for internal QA and blocks strict final approval.
- Restored the release configuration verifier matrix by updating its stale V1.0.2 mutation fixture to the current V1.0.3 baseline.
- Known migration boundary: moving from historical ad-hoc releases to the first Developer ID release may require one final Accessibility authorization; continuity can only be promised after a signed baseline and real Sparkle upgrade smoke exist.

## 2026-08-12 — Local AI Credential Store and Translation

- Replaced the default AI API-key runtime path with `LocalFileAICredentialStore`, an Application Support credential file written through a temporary sibling replacement and restricted to owner-only permissions.
- Added explicit DeepSeek AI translation as a remote content action, with a configurable target language and the same first-use disclosure, cancellation, editable preview, copy/save/paste result flow, and provider-reported token accounting used by AI polishing.
- Clarified Automatic Paste boundaries: clipboard restore and manual `Command-V` do not require Accessibility, but universal cross-application paste injection still requires macOS Accessibility permission.
- Added focused coverage for local credential persistence, permissions, invalid/symlink/non-regular credential rejection, translation prompt construction, remote disclosure, and exact-once token persistence.

### Risks

- Local API-key storage intentionally avoids Keychain prompts but is plaintext and weaker than Keychain; users relying on stronger at-rest secret protection should avoid saving the key locally.
- Existing historical Keychain entries are not migrated or deleted automatically.
- Universal Automatic Paste still cannot be implemented without Accessibility permission using public macOS APIs.

## 2026-08-12 — V1.1 Application Rules

- Replaced the Privacy Blocked Apps editor with local Application Rules supporting exactly Record and Don't Record, normalized Bundle-ID matching, enabled state, default Record, and add/edit/remove flows.
- Consolidated clipboard capture ordering in `ClipboardMonitor.pollOnce()`: Global Pause, one foreground snapshot, Application Rule, sensitive filtering, then existing normal text/image gates. Record continues evaluation and never bypasses later privacy or content controls.
- Added a versioned `config.applicationRules` Codable envelope in UserDefaults and an additive, idempotent migration from `config.blockedApps`. The legacy key remains unchanged through V1.1 for downgrade and malformed-envelope enabled-deny fallback; no SQLite version changed.
- Added best-effort `lastExternalApplication` tracking that excludes 粘易 and supplies the Settings shortcut while documenting that pasteboard producer identity is unavailable and focus races can misattribute a copy.
- Kept rule decisions and diagnostics payload-free and local. The change adds no network access, entitlement, or permission; Retention, Preferred Content Type, Temporary, Encrypted, and other future rule actions remain deferred.
- Added the explicit `CapturePolicy` allow/reject boundary and direct precedence/payload-inspection contracts, plus scoped rule-control accessibility/removal assertions and persisted add/edit/duplicate/unavailable-source coverage. On 2026-08-13, the current-HEAD focused Application Rules and adjacent regression selection participated in a 149-test run with 0 failures; manual upgrade/source-attribution QA and final release review remain open.

## 2026-08-12 — V1.1 Pinned Slots P0 Persistence

- Added append-only migration V5 for `pinned_slots`, with slot numbers restricted to 1–9, absent-row empty semantics, independent text/custom-text snapshots, provenance-only History IDs, slot-owned image paths/metadata, revision, reserved usage counters, and timestamps.
- Added transactional compare-and-swap assignment: an occupied row requires explicit current-revision authorization, while validation, stale state, and database failures preserve the previous snapshot.
- Added the local `PinnedSlots/staging`, `PinnedSlots/assets`, and `PinnedSlots/trash` image lifecycle. Validated History originals/thumbnails are copied into UUID-owned assets; failed assignment is cleaned, superseded assets are removed after commit, and quarantine restores assets after a failed database clear.
- Constrained source reads and managed deletion to canonical roots, regular files, direct asset children, and non-symlink paths; root escapes, invalid image data, and declared-size mismatches fail without adopting external files.
- Verified the initial 24/24 focused V5, repository, and image-storage tests and 452/452 tests in the full macOS suite. Follow-up tests cover owner-only directories, configured size limits, promoted-asset accounting, conservative reconciliation, untrusted database paths, recoverable quarantine, and validation/copy races. UI, copy/paste, and shortcuts remain pending.
- The slice is local-only, does not store image blobs in SQLite, and adds no network path, entitlement, or macOS permission.
- Completed the follow-up storage slice with owner-only directories, configured image-size enforcement, independent promoted-asset accounting, conservative age-gated reconciliation, recoverable quarantine protection, and canonical validation of untrusted database paths.
- Fixed review findings with RED-first tests so staging writes already validated bytes, reconciliation never reads paths outside `PinnedSlots/assets/<UUID>`, and referenced rollback quarantine is not deleted as an orphan.
- Verified 23/23 focused image-storage/reconciliation tests and 465/465 tests in the full macOS suite; privacy-log scan, Xcode file-reference validation, OpenSpec strict validation, and independent follow-up review passed.
- Completed the Pinned Slots experience with a nine-slot main-panel bar, bounded text/image/empty previews, History and custom-text assignment, explicit CAS-backed replacement confirmation, clear-one controls, and focus-safe local `1`–`9` reuse.
- Routed slot copy and automatic paste through typed `.pinnedSlot(number)` requests, the existing clipboard writer/restoration suppression, `PasteCoordinator`, Accessibility fallback, and exact-once usage router. Copy requires no Accessibility permission; automatic paste retains the existing opt-in permission gate.
- Added independent per-slot global shortcut persistence, Carbon identities, runtime startup wiring, and a Settings editor. Missing preferences project nine disabled slots; conflicts are shown inline only for the affected slot.
- Integrated slot deletion into confirmed Clear All Data with deterministic best-effort component failure reporting, while regression fixtures prove ordinary History deletion, retention/count/storage cleanup, and reconciliation do not own slot rows or assets.
- Added matching English, Simplified Chinese, and Traditional Chinese Pinned Slot presentation strings plus automated ViewModel behavior, panel keyboard policy, shortcut service/runtime, cleanup, migration, paste integration, and Clear All Data coverage.
- Final Pinned Slots automated verification passed 517/517 tests. Follow-up contracts added real SwiftUI default-panel layout fitting, localized empty/text accessibility labels with bounded previews, database close/reopen persistence, full three-language key/interpolation parity, and unsupported-locale fallback; those follow-ups also participated in the 2026-08-13 149-test focused run with 0 failures. Manual running-app, VoiceOver interaction, external shortcut, and release QA remain open and are not substituted by the automated result.

## 2026-08-12 — V1.1 Tags And Smart Collections

- Added one shared Unicode identity normalizer for Tag names, Collection names, and Collection queries, covering trimming, canonical/compatibility normalization, POSIX case folding, control-character rejection, and user-perceived length bounds.
- Added immutable transactional migration V6 with `tags`, `history_tags`, and `smart_collections`, verified parent-directed cascades, non-redundant indexes, fresh/V4/V5 upgrades, failure rollback/retry, and reopen behavior.
- Added bounded race-safe Tag CRUD and association repositories, ordered Smart Collection CRUD/reorder/compaction, batch History Tag hydration, and a monotonic mutation revision.
- Extended the public parser, suggestions, immediate filter, and bound database provider with quoted/escaped `tag:` syntax, Unicode-key deduplication, repeated-Tag AND semantics, stale-snapshot suppression, and generation ownership.
- Added Tag-management ViewModel operations for text/image History and dynamic Smart Collection execution through the ordinary search pipeline. Malformed queries, unsupported versions, and provider failures fail closed; deleted referenced Tags produce zero matches.
- Extended confirmed Clear All so Collections, associations, Tags, and History delete in one SQLite transaction before existing best-effort file cleanup. Ordinary cleanup ignores Tags and preserves unused reusable Tags.
- Added matching English, Simplified Chinese, and Traditional Chinese controls, bounds, confirmation, fail-closed, empty-state, accessibility, retry, and Clear All messages. Documentation records the V6 schema, rollback, search, cleanup, privacy, and V7 consumer contract.
- Organization metadata remains local and payload-free in public logs, with no new network path, Keychain access, Accessibility request, automation permission, entitlement, analytics, or external storage.
- Connected History row/detail **Manage Tags** entry points and the main-panel Smart Collections bar, including create/open/edit/reorder and confirmed Collection deletion. Manual macOS UI, accessibility, keyboard, relaunch, compact/light/dark, cleanup, and Clear All QA remain open; no automated evidence substitutes for those gates.
- Reconciled the READMEs and user guide with those wired entry points, replaced the legacy blocked-only release row with Application Rules coverage, and added explicit V1.1 Application Rules plus Tags/Smart Collections manual matrices. Every new manual result remains `Not run` pending direct evidence.
- Completed atomic attach/detach result ownership: each committed association mutation returns the affected hydrated History snapshot at the repository revision while the 20-Tag limit remains enforced inside the transaction. Added one shared parser/immediate/database parity matrix for Unicode identity, repeated-Tag AND semantics, malformed safety, pagination, and mixed filters; both suites participated in the 2026-08-13 149-test focused run with 0 failures.
- Automated entry-point and ViewModel/repository contracts cover text/image row and detail Tag access, create-or-reuse/attach/detach/rename/confirmed-delete flows, and immediate row updates by stable History ID without changing payload or selection identity. Collection contracts cover pre-write validation, ordered navigation/reorder/delete controls, relaunch-stable order, and definition-only deletion. Visual/keyboard/VoiceOver/compact/light/dark manual acceptance remains open.
- Commit `afabfcb` replaced synthetic migration baselines with frozen published V1.0.5 V4 and Pinned Slots V5 fixtures, added fresh/V4/V5 V6 convergence and older-compatible reopen coverage, and retained the Unicode boundary matrix. The 2026-08-13 focused rerun passed V6 migration 10/10 and Unicode identity 8/8, closing tasks 1.4 and 4.7; RED chronology task 2.7 remains open.
- Commits `24e0414` and `0988c5c` established the RED accessibility acceptance checkpoint for Tag management, including actionable child semantics. GREEN commit `b4e9948` added explicit keyboard focus targets and restoration, VoiceOver-readable Tag identity/attachment state, adaptive compact sizing, and matching English, Simplified Chinese, and Traditional Chinese strings. The focused acceptance run passed 9/9 tests, including light/dark rendering in a 360×420 host. This closes automated task 7.4; direct running-app VoiceOver/keyboard and visual QA remains open under task 11.3.

## 2026-08-12 — V1.1 FTS5 Search V2

- Added migration V7 with an FTS5 trigram external-content index over authoritative `clipboard_history.searchable_text`, three transactional synchronization triggers, capability probing, backfill, integrity verification, and non-destructive rollback while retaining `DELETE` journal mode.
- Added bound quoted-literal `MATCH` encoding and indexed application/type/favorite/date/V6 Tag intersections. Stable three-or-more-character letter/digit literals can now recall History beyond the former 500-candidate window without exposing raw FTS syntax.
- Added a newest-first compatibility phase capped at 500 for short, Unicode-uncertain, mixed-script, Emoji/symbol, normalization-sensitive, and fuzzy-only input; indexed and compatibility results are deduplicated before the existing matcher and ranker, with generation/cancellation ownership preserved.
- Added payload-free diagnosis for missing, stale, extra, and corrupt derived index state plus idempotent transactional rebuild that preserves base History and rolls back on failure or cancellation.
- Focused functional verification passed 47/47; a follow-up 19/19 capability/migration run proved that unavailable FTS5/trigram preserves V6, base History, and `DELETE` journal mode before schema mutation. The later graceful-fallback contracts now keep database initialization and capture usable, expose the unavailable capability to search, and use bounded newest-first relational recall capped at 500 until a capable launch can retry V7. Subsequent keyset paging, batched health, and scale evidence is recorded below; full-suite/build/release evidence and manual QA remain open.
- Commit `f75f424` added deterministic pre-V7 content/filter fixtures, DDL/trigger/rebuild fault injection, verification-failure rollback, and fresh/V4/V5/V6 V7 convergence checks. The 2026-08-13 focused rerun passed `MigrationManagerV7Tests` 13/13, closing tasks 1.3, 3.5, and 3.6; RED chronology task 2.1 remains open because these GREEN follow-ups do not prove a pre-implementation failing checkpoint.
- RED commit `22fb5dc` added parser, prepare, bind, execution, cancellation, unknown-error, stale-generation, and sensitive-diagnostic contracts before GREEN commit `72f1a70` mapped those failures to typed safe categories and count-only logging. The focused run passed 9/9 tests and the privacy/log-safety scan passed, closing task 4.7 without exposing queries, generated `MATCH`, clipboard content, Tag values, underlying error text, or indexed payloads.
- Audited the Search V2 database schema, overall/search architecture, migration and explicit-recovery behavior, privacy policy, user guide, changelog, Simplified Chinese and English READMEs, candidate release notes, and local Release smoke documentation. Added the missing Simplified Chinese, Traditional Chinese, and English user-facing Search V2 summaries while preserving the smoke guide's explicit separation between capture smoke coverage and the fixed-seed FTS scale/manual gates. This closes documentation task 9.2 only; strict memory, supported-macOS, manual QA, and final release approval remain open.

## 2026-08-13 — V1.1 FTS5 Search V2 scale gate

- Added `(last_captured_at, id)` composite-keyset paging for indexed recall and generation checks around each page. Each database/hydration batch is bounded to 2,000 candidates to reduce connection churn on common terms while retaining complete recall for final Swift ranking; compatibility remains capped at 500.
- Replaced the health service's per-row phrase checks with a temporary trigram shadow index and `fts5vocab(instance)` comparison so diagnosis remains payload-free while detecting missing, stale, extra, and corrupt derived state at scale.
- Corrected the scale fixture ordering contract to account for the existing `SearchRanker` favorite weighting instead of assuming ID-only recency order, and moved the scale gate to Release configuration with testability explicitly enabled.
- Accelerated canonical SQLite timestamp decoding on the scale path while retaining legacy date fallback compatibility.
- The final Release scale matrix at test checkpoint `d34584e` passed 6/6 tests per tier at 10k/50k/100k rows with fixed seed `21761844554519349`, 20 samples, SQLite `3.51.0`, FTS5/trigram enabled, and `DELETE` journal mode. It now covers every supported structured-filter intersection plus compatibility, cancellation/latest-generation, migration/backfill, corruption, and rebuild scenarios at every tier. Search p95 was 7.146/40.872/92.390 ms against the 100/250/500 ms gates; peak RSS was 123,568,128/147,226,624/168,935,424 bytes, backfill was 19.885/94.427/200.956 ms, and rebuild was 361.961/1,879.416/3,892.967 ms. Reproducible evidence, including the retained 11:54:43/11:55:08/11:55:15 result bundles, is in `docs/testing/fts5-search-v2-scale-gate.md`. This closes FTS task 8.2; strict bounded-memory interpretation, manual QA, and release approval remain open.

## 2026-08-13 — V1.1 FTS5 Search V2 final automated composite

- At integration head `9545d41`, the complete XCTest run executed 692 tests: 691 passed, one was skipped by its documented environment guard, and none failed. Debug and universal Release builds passed on the macOS 26 release-test host; the other supported macOS destinations remain untested.
- Xcode regeneration and file-reference validation passed with 270 references before the final cross-change test and 271 afterward. Strict OpenSpec validation, privacy usage-description verification, privacy/log-safety scanning, and the scoped sensitive-data/dependency/WAL/unrelated-diff review passed.
- Independent correctness, migration-safety, privacy, performance, and coverage review passed its 38/38 focused verification with no findings. The final V5 Pinned Slots, V6 Tags and Smart Collections, Application Rules, ordinary/saved structured-query, and indexed-recall integration test passed 1/1 at `9545d41`.
- This composite closes FTS tasks 9.1, 9.4, and 9.6 only. Task 9.3 remains open because the automated build ran on the current macOS 26 host rather than every supported macOS release. Task 8.2 was subsequently closed by the final every-tier matrix recorded above; tasks 4.5, 8.5, manual QA 9.5, and final release-candidate approval remain open. Automation is not used as a substitute for those gates.

## 2026-08-13 — V1.1 final coverage and Pinned review follow-up

- At clean head `4f7855f`, the coverage-enabled complete XCTest run executed 733 tests: 732 passed, one scale test was skipped by its documented opt-in environment guard, and none failed. Differential production coverage against `main` was 4,542/5,642 executable lines (80.5033676%); application coverage was 12,132/19,677 (61.65574%). Debug and universal Release builds, Xcode file-reference validation, privacy/log scans, strict validation, and diff checks passed on the current macOS 26 host. This closes Tags/Smart Collections task 11.2 without substituting for its manual or historical TDD gates.
- Independent Pinned Slots QA and reviewer passes identified an image mutation atomicity defect. RED commits `78dba79`, `1610a9a`, `50b123d`, and `f6a5bca` reproduced the mutation and asset-loss races before GREEN commit `4f7855f` made the mutations atomic. The follow-up reviewer was clean, and independent gap QA reran 59/59 repository, image-storage, ViewModel, and Clear All tests with no failure. This closes Pinned tasks 8.4 and 8.5. Manual task 8.3 and final task 8.6 remain open because every Pinned GUI/VoiceOver/external-paste/global-shortcut/localization/cleanup/relaunch/upgrade row is still `Not run`.
- The supported macOS 14/15 destination matrix and historical checkpoint chronology deviations remain explicit product decisions under PD-018 and PD-017; their OpenSpec tasks remain unchecked.

## 2026-08-13 — V1.1 isolated Release launch attempt

- Built clean head `0d227bb` as an ad-hoc signed universal Release app and launched it with a dedicated `MACPASTEHISTORY_APP_SUPPORT_DIR` and QA-only UserDefaults suite. The isolated directory was seeded with six synthetic History rows; no production History or preferences were used.
- A post-launch read-only SQLite check confirmed migration records V1 through V7, all six synthetic History rows, empty initial Pinned/Tag/Collection organization tables, and `DELETE` journal mode. This is direct startup/migration evidence only.
- Computer Use could not inspect the running window because the macOS session was locked. No GUI, keyboard, VoiceOver, external-application paste, shortcut, localization, cleanup, relaunch, or upgrade row was marked complete; the corresponding manual QA entries remain `Not run` under PD-015.

## 2026-08-13 — V1.1 isolated Release GUI follow-up

- After the macOS session was unlocked, Computer Use still could not distinguish the accessory app from older installed bundles sharing its production identifier. A temporary `/private/tmp` derivative received a unique QA-only bundle identifier, `LSUIElement=false`, a QA-only display name, and an ad-hoc re-sign, while continuing to use the isolated App Support directory and QA-only defaults suite. Repository sources and the original built Release app were not modified, but the derivative is a QA Harness rather than the formal Release artifact; its observations cannot prove package identity, signing, menu-bar-only lifecycle, update, upgrade, or distribution behavior.
- Direct zh-Hans UI evidence covered the nine-slot empty presentation; custom-text slot save; History-image slot assignment; text and image Copy Slot without an Accessibility prompt; exact text pasteboard content; PNG/TIFF image pasteboard types; separate image/text clear-one behavior; absence of residual slot-owned files after image clear; and persistence of populated slots before they were intentionally cleared.
- Direct organization evidence covered text-row Tag entry, `Work` creation, Unicode-equivalent `ＷＯＲＫ` reuse on a second History, immediate row updates, `tag:Work` filtering, a malformed removable Tag condition that published zero History, Smart Collection create/open/edit/cancel-delete, dynamic expansion from one to two results, and relaunch persistence. Renaming `Work` to `Project` left the saved `tag:Work` Collection empty, matching the documented deleted/renamed-reference fail-closed contract.
- Direct Application Rules evidence covered the best-effort attribution disclosure, manual rule creation, Don't Record to Record action change, disable/re-enable, and persistence of the enabled Record rule across relaunch. External-app capture enforcement, rapid focus attribution, legacy preference upgrade, removal semantics, and the other two locales were not exercised.
- Direct Search V2 smoke evidence covered one stable Latin literal, a Chinese compatibility query, the structured Tag query used by the Collection, and malformed Tag fail-closed presentation. It does not replace the remaining old-record, every-query-class, mutation, repair, memory, and supported-macOS manual matrix.
- Independent QA and reviewer audit found that the derived QA Harness and several partial steps did not satisfy the formal row contracts. The affected rows were restored to `Not run`; their notes retain only scoped observations. In particular, Command-Q did not satisfy menu Quit, pre-seeded rows did not satisfy copy-then-relaunch, and attaching a Tag to an existing row did not satisfy adding newly matching History. No formal manual task or release gate is closed by this session.
- The manual-QA validator still required the removed legacy `Blocked app` row and did not require the current `Application Rules privacy gate` row. RED commit `5ed0be0` locked both the positive current-template case and the missing-row rejection before the verifier requirement was updated. This changes validation terminology only; the incomplete formal QA record continues to fail on its real placeholders, unexecuted rows, fixture, and distribution decision.
- Prepared a manual-only GitHub Actions compatibility matrix for PD-018. RED commit `5a940b0` requires an exact `macos-14`/`macos-15` matrix, complete XCTest, Debug/Release builds, file-reference and four strict OpenSpec checks, environment capture, and always-uploaded logs/xcresult evidence while rejecting automatic triggers, secrets, signing, publishing, and pushes. The workflow is repository preparation only: it has not been pushed or run, consumes no hosted-runner minutes in this state, and does not close FTS task 9.3 or any final release gate.
- Independent review found that the first failing OpenSpec command would stop the other three checks inside their shared `set -euo pipefail` step, leaving incomplete diagnostic evidence. RED commit `dcb2469` also made the upload-specific `always()` assertion resistant to unrelated steps. The four OpenSpec validations now run as independent `always()` steps, so one change failure does not suppress the other three logs; artifact upload remains an independent final `always()` step.
- Repeated scoped GUI QA against the original unmodified Release app by targeting its canonical full path instead of changing Bundle identity. A fresh App-owned sandbox directory and synthetic custom text isolated the session; recording was paused before the copy operation. Direct evidence covered nine empty slots, custom-text save, exact text Copy Slot, application-menu Quit with confirmed process exit, and same-profile relaunch persistence. A read-only database check showed zero History rows, one custom-text Slot row, reuse-copy count one, and `DELETE` journal mode. The embedded app version is still `1.0.5 (7)`, so this is development-candidate evidence only: no V1.1 formal manual row, final gate, or distribution conclusion was closed. Clear-one was intentionally not executed without action-time confirmation for permanent deletion, and the remaining image, validation, VoiceOver, shortcut, external paste, supported-macOS, upgrade, and release paths stay open.

## 2026-08-13 — V1.1 FTS5 repair and fallback hardening documentation

- Documented that a recorded V7 is ready only when the current runtime supports FTS5/trigram and the installed external-content table plus exact three-trigger set match canonical V7. Stale or unsupported installed state remains unchanged, exposes Search V2 as unavailable, and receives no automatic rebuild.
- Documented unavailable/stale-V7 recall as one newest-first structured-filtered relational set capped at 500. Provider pages use exact cursor identity only within that fixed set, so paging neither duplicates candidates nor expands fallback recall.
- Documented the shared in-process persistence-maintenance coordinator: explicit repair owns maintenance before its transaction, app-owned History mutations wait synchronously for repair commit or rollback, and then execute once. Diagnosis remains read-only; launch and diagnosis do not initiate repair.
- This entry records the behavior present at the referenced implementation head. It makes no new production, automated-test, build, release, or manual-QA pass claim; broader strict O(page) memory, complete release review, and manual acceptance tasks remain open.

## 2026-10-05 — V1.1 complete-XCTest readiness evidence hardening

- Found that the `full-xctest` readiness input previously accepted any non-empty zero-failure xcresult when the declared command merely contained `xcodebuild`, the scheme name, and `test`. A focused run could therefore be mislabeled as a complete suite.
- The release gate now checks the retained xcresult summary as a complete passing suite (at least 700 tests, no failures or expected failures), requires an unnarrowed arm64 macOS `xcodebuild test` invocation for the project and scheme, and cross-checks declared total/failure/skip counts with the bundle. It reads the retained XCTest test tree and accepts only the two known conditional test identities when skipped; the supported-macOS host verifier keeps its stricter one-skip limit because its host test must run in that matrix. The existing candidate-commit and result-tree digest checks remain in place.
- RED checkpoint `c2a076d` reproduced narrowed, tiny, wrong-destination, and count-mismatch evidence before the verifier change. The focused verifier tests and supported-macOS evidence tests pass after the change. The broader readiness self-test passed at clean GREEN head `6eb403c` with 28 named gates and zero self-test failures.
- Independent review found that a selected `-testPlan` with 700 passing tests could still look complete, while the documented leading `DEVELOPER_DIR=` assignment was rejected. RED checkpoint `11bcbd7` reproduced both; the verifier now rejects test-plan/configuration selectors and accepts the one documented absolute developer-directory assignment.
- Independent re-review of `6eb403c` found no remaining Critical or Important issue in this validator slice; its 17/17 focused verifier and 35/35 supported-macOS evidence tests passed.
- On clean app head `9fbe833`, a complete arm64 XCTest run retained at `build/evidence/v1.1/9fbe833/full-suite.xcresult` executed 741 tests: 739 passed, zero failed, and two conditionally skipped (FTS scale and supported-macOS host attestation). RED checkpoint `a96e093` showed that the former one-skip release gate rejected this legitimate full run; the follow-up tests require exact skipped leaf identities from the result tree, rejecting unknown or unproven skips. The updated verifier passed against the retained real result, while current-head release attestation and final approval remain open.
- Independent review of `af0f3e8` demonstrated that the retained `9fbe833` result bundle can be paired with a JSON wrapper claiming a newer candidate commit: the current full-XCTest verifier checks that wrapper, result-tree digest, counts, command shape, destination, and skip identities, but cannot extract a source-commit identity from the result itself. This is an Important false-PASS path. Task 5.3 remains unchecked until an actual full-suite producer embeds the clean checkout commit and unique run identity in an XCTest attachment, and readiness independently re-exports and compares them for the exact candidate. The `9fbe833` result is diagnostic regression evidence only, not final candidate attestation.
- Added a dedicated full-XCTest source-attestation test and verifier. When the release environment is supplied, the hosted XCTest checks the app's embedded source commit and run ID, then retains a JSON attachment; ordinary development runs execute the test without emitting release evidence. Readiness now delegates the full-XCTest gate to a verifier that re-exports the attachment from xcresult and cross-checks candidate, run, device, command, counts, skip identities, and result-tree digest. RED checkpoint `435e217` preceded the change; seven new Python contract tests, twenty adjacent host-evidence tests, Xcode reference validation (277/277), and the focused Swift test (1/1) passed. A clean-checkout full-suite producer and actual source-bound full run are still required before task 5.3 can close.
- Added a clean-checkout full-suite collector that records the exact `xcodebuild` command, embeds candidate commit/run ID in the test host, retains stdout and xcresult in a new explicit evidence directory outside the repository, and leaves failed evidence in place for inspection rather than deleting it. The producer derives counts and the source-attachment digest from the result; the consumer re-exports the attachment on every verification. RED checkpoint `1a601a6` preceded the producer functions and collector; ten producer/verifier contracts and twenty adjacent host-evidence tests pass. A real clean-head collector run and independent review are still needed; the earlier unattested `9fbe833` result remains diagnostic only.
- At clean collector head `c36ddd6c3a54b6afc404fcbcfdb3fb6eb146a32c`, the retained arm64 complete XCTest at `/private/tmp/v1-1-full-xctest-c36ddd6-956CD195-212F-4948-9D68-DE5C7F64F48E/full-xctest-evidence.json` executed 742 tests, zero failures, and the two known conditional skips. The verifier independently re-exported the source attachment and accepted its candidate commit, run ID, device, full-suite command, counts, and result-tree digest. This attests to `c36ddd6` only; later validator commits are not retroactively covered.
- Independent review found that direct `full-xctest-evidence.py produce` could bypass the collector's clean-checkout guard. RED checkpoint `413f20f` reproduced the bypass; GREEN commit `79dc4ff` adds a producer-entry guard for exact HEAD and no tracked or untracked changes before reading a result. The 32 focused producer/host contracts pass, and direct production of the older `c36ddd6` result from current HEAD is rejected. A standalone producer still cannot prove historical checkout cleanliness if a dirty test run is cleaned *before* evidence production; use of the guarded collector, with its pre/post-run checks, remains a release procedure requirement. The `c36ddd6` bundle is useful diagnostic evidence but is not current-head final readiness evidence.
- The follow-up source-attestation contract now requires schema 2: XCTest derives the source checkout from its compiled `#filePath`, independently queries Git HEAD and the tracked/untracked working-tree state during the test itself, fails if either differs from the clean candidate, and retains the clean-state assertion in its attachment. The verifier rejects schema 1 and any absent or false test-time cleanliness claim. RED checkpoints `6746d2e` and `d9df3c8` reproduced the missing contract; the focused Python verifier/host suite passed 33/33 after the implementation. A fresh clean-head XCTest collection and independent review remain required; the prior schema-1 bundle is intentionally no longer accepted as final readiness evidence. This is an accidental-mislabel safeguard, not a cryptographic defense against a malicious local evidence forger.
- The real clean-head collection at `0bf3dbc` invalidated that in-process design: the app-hosted XCTest inherits the production App Sandbox and its Git subprocess failed, leaving 742 tests with one failure in the new attestation test. The retained failed bundle is `/private/tmp/v1-1-full-xctest-0bf3dbc-6D973A1D-71B5-47DC-AADB-9CAB0BD3A970/full-suite.xcresult`; it is not passing evidence. The corrected contract moves the clean-source observation to the unsandboxed collector before `xcodebuild`, writes an exclusive start receipt, embeds its SHA-256 into the test host and retained XCTest attachment, and requires the producer/verifier to compare the receipt, attachment, command, and candidate/run identities. The producer still checks clean HEAD at completion. RED checkpoint `4beccb6` proved that a standalone result without a start receipt was accepted by the former path; the updated 35 focused verifier/host contracts pass. A new complete run and independent review remain required. Local receipt files prevent accidental standalone laundering but do not provide tamper-proof provenance against a malicious local actor.
- A full clean-head collection at `f97d299` passed 742 tests with zero failures and two conditional skips, and the source-bound verifier accepted its receipt/attachment chain. Before treating that design as final, a follow-up RED test at `76e3a1e` found that the start receipt was deterministic for a known candidate and run ID, so a later standalone caller could predict its digest. The start receipt now includes a fresh 128-bit random nonce; identical candidate/run inputs produce different receipt digests. The 36 focused verifier/host tests pass, while the earlier `f97d299` receipt is intentionally rejected by the strengthened validator. A new clean-head full collection and independent re-review remain required; the local record is still not a signed attestation.
- At clean head `a251012`, the nonce-bound full collector passed 742 XCTest cases with zero failures and two known conditional skips, and the retained `/private/tmp/v1-1-full-xctest-a251012-70EC8E0D-7B2D-4E4E-9246-F1AC740FA2CA/full-xctest-evidence.json` passed an independent re-export/verification and read-only review. Five relevant OpenSpec changes also passed strict validation. This evidence is exact-commit local automation only; current-head proof must be refreshed after subsequent source commits, and the manual, supported-macOS, signing, and product-decision gates remain open.
- A real V1.0.5-to-V1.1 upgrade-evidence collection at `a251012` passed all four focused migration tests but correctly rejected its attachments because their candidate identity was absent. The test target uses a generated Info.plist, yet the collector's `INFOPLIST_KEY_MACPASTEUpgradeEvidence*` build overrides did not appear in the built test bundle. RED checkpoint `975e89a` reproduced the missing test-host identity contract. The collector now supplies the exact candidate commit and run ID through the test-host launch environment, restores any previous values on exit, and no longer relies on those ineffective Info.plist overrides. The producer contract passes; a new clean-head real run and the separate cleanup-ownership attestation are still required before upgrade tasks 4.3/4.4 can close. No production database or migration behavior changed.
- The next clean-head upgrade run at `dfd0e16` passed the four migration tests and attachment identity checks but rejected mixed actual baseline checksums. A repeated independent-fixture RED test at `63a69d5` isolated byte drift to the synthetic `settings.plist`: its embedded `blockedApps` JSON was encoded without stable dictionary-key ordering. The fixture now uses sorted JSON keys, and the new 100-copy regression compares every fixture file plus its aggregate digest. RED checkpoint `1e30a53` also ensures the machine collector selects exactly its four evidence tests rather than accidentally including this separate determinism regression. This changes synthetic test data only, not deployed migration or user settings. A clean-head production collector rerun and cleanup-ownership evidence remain open.
- This is a release-evidence validator change only: no app behavior, database, user data, permissions, or package bytes change. It does not itself provide a current-candidate full XCTest result, strict OpenSpec validation, supported-macOS execution, or final distribution approval; readiness task 5.3 remains open.

## 2026-10-05 — V1.1 independent release-candidate review

- At clean candidate `7d5a5d61430035d5de346f931527b210aa60ab86`, independent QA verified the internal ad-hoc RC manifest/ZIP/DMG identity, 212/212 focused XCTest, 744 complete XCTest (742 pass, two documented conditional skips), 80.446% changed-line coverage, Debug and Universal Release builds, 10k/50k/100k scale evidence, privacy scans, and five focused database/settings/credential upgrade tests. This does not attest GUI/Sparkle installed-update behavior. The readiness report remained FAIL with 17 blockers, notably incomplete manual QA (128 placeholder lines), macOS 14/15 evidence, product decisions, signing/notarization, and release DoD.
- Independent diff review found one Important evidence-scope mismatch: the previous `Candidate local appcast` gate checked only local XML/archive integrity while requiring a future GitHub Release URL; it did not exercise the design's isolated local HTTPS appcast or copied V1.0.5 upgrade path. RED checkpoint `624e801` required the narrower gate name; the follow-up scopes the gate to `Candidate appcast artifact integrity` and explicitly documents that task 4.4 remains open for live HTTPS/Sparkle success and failure paths. No local HTTPS or invalid-signature proof was fabricated.
- Independent QA and diff-review access tasks 7.1 and 7.2 are complete as reviews performed, not release approvals. P1 follow-up task 7.3 and the final evidence report 7.4 remain open. Any artifact tied to `7d5a5d6` is stale for commits after that exact candidate and must be regenerated before final readiness.
- On 2026-10-05, `origin/main` was fetched and remained at `6675a9b5d345d8c119de03099f318784383ea4b0`, an ancestor of `release/v1.1`. The published V1.0.5 ZIP and adjacent SHA-256 were downloaded read-only into `/private/tmp/macpaste-v105-public-baseline.0uFWvV`; the SHA-256 matched `77e8f3696d5696378aac0bea5c7f600c7c1686eeee3b98676690916b7abec56a`, and `verify-sparkle-appcast.sh --require-cryptographic-signature` verified the archived bytes against the committed Ed25519 public key. An isolated extraction contains a universal `1.0.5 (7)` `com.peibin.MacPasteHistory` app with a valid ad-hoc code signature. This obtains a real historical app artifact, not an installed V1.0.5 profile or a completed local HTTPS/Sparkle upgrade test; task 4.4 and manual upgrade rows remain open.
- Corrected the release guide's stale claim that the appcast verifier can only check signature shape. Default verification is structural, while `--require-cryptographic-signature`, formal generation, and strict-final readiness verify the archive's Ed25519 signature with the committed public key. The focused signature negative tests, Sparkle artifact tooling self-test, and V1.1 target verifier passed. No signing credentials, public feed, repository user data, or installed app were changed.

## 2026-10-05 — Isolated V1.1 appcast preparation

- RED checkpoints `ba92bb0` and `8c300bc` reproduced missing isolated-output controls, including an empty output argument that would otherwise take the public-feed path. GREEN checkpoint `7ca4def` adds `--isolated-output-path` to `generate-sparkle-appcast.sh`: it requires a new physical output outside the repository and input directory plus an explicit loopback HTTPS URL, stages the archive and checksum before invoking Sparkle's official generator, cryptographically verifies the generated XML against the exact staged ZIP and committed Ed25519 public key, and publishes only the verified isolated XML with an exclusive destination link. Existing public generation remains unchanged. The focused artifact-tooling self-test and shell syntax check pass.
- This is a prerequisite, not task 4.4 completion: no real V1.1 signed appcast, running HTTPS server, installed Sparkle success/rejection evidence, or baseline-preservation result was produced. The original V1.0.5 app's fixed public feed cannot target localhost without an isolated routing method; PD-027 records the unresolved choice between a re-signed QA client copy (limited identity proof) and another approved method preserving the original app identity. The public `docs/appcast.xml`, installed app, user data, and signing credentials were not changed.
