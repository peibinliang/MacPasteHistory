import AppKit
import Foundation
import UniformTypeIdentifiers

@MainActor
final class ScreenshotWorkbenchViewModel: ObservableObject {
    let payload: ScreenshotCapturePayload
    let previewImage: NSImage?
    let originProcessID: pid_t?
    let launchMode: ScreenshotLaunchMode

    @Published private(set) var renderedPreviewImage: NSImage?
    @Published private(set) var annotationDocument = ScreenshotAnnotationDocument()
    @Published var activeAnnotationTool: ScreenshotAnnotationTool?
    @Published var selectedAnnotationColor: ScreenshotAnnotationColor = .red
    @Published var selectedStrokeSize: ScreenshotStrokeSize = .medium
    @Published private(set) var detectedBarcodes: [DetectedBarcode] = []
    @Published var isTextSectionExpanded: Bool
    @Published private(set) var ocrPhase: ScreenshotAsyncPhase = .idle
    @Published var recognizedText: String = ""
    @Published private(set) var translationTarget: AITranslationTarget
    @Published private(set) var translationPhase: ScreenshotAsyncPhase = .idle
    @Published var translatedText: String = ""
    @Published private(set) var isMissingAPIKeyError = false
    @Published private(set) var statusBannerMessage: String?

    private let logger = Logger(category: "ScreenshotWorkbenchViewModel")
    private let ocrService: any OCRServicing
    private let barcodeService: any BarcodeDetecting
    private let translationService: any AITextTranslationServing
    private let credentialStore: any AICredentialStoring
    private let consentPrompter: any InlineAIRemoteConsentPrompting
    private let clipboardBridge: any ScreenshotClipboardWriting
    private let pinner: (any ScreenshotPinning)?
    private let accessibilityPermissionService: any AccessibilityPermissionServing
    private let frontmostProvider: any FrontmostProcessProviding
    private let pasteSender: any PasteCommandDispatching
    private let hudPresenter: (any InlinePolishHUDPresenting)?
    private let configProvider: () -> UserDefaultsConfig
    private let updateConfig: (inout UserDefaultsConfig) -> Void
    private let imageSaveHandler: (Data) -> Bool
    private let urlOpener: (URL) -> Void
    private let openSettingsHandler: () -> Void
    private let scrollingCaptureHandler: (() -> Void)?
    private let dismissHandler: () -> Void
    private let pasteActivationDelay: Duration

    private var barcodeTask: Task<Void, Never>?
    private var activeProcessingTask: Task<Void, Never>?
    private var hasStartedInitialTasks = false

    init(
        payload: ScreenshotCapturePayload,
        originProcessID: pid_t?,
        launchMode: ScreenshotLaunchMode,
        ocrService: any OCRServicing = OCRService(),
        barcodeService: any BarcodeDetecting = BarcodeDetectionService(),
        translationService: any AITextTranslationServing = AITextTranslationService(),
        credentialStore: any AICredentialStoring = LocalFileAICredentialStore(),
        consentPrompter: any InlineAIRemoteConsentPrompting = SystemInlineAIRemoteConsentPrompter(),
        clipboardBridge: any ScreenshotClipboardWriting,
        pinner: (any ScreenshotPinning)? = nil,
        accessibilityPermissionService: any AccessibilityPermissionServing = AccessibilityPermissionService(),
        frontmostProvider: any FrontmostProcessProviding = SystemFrontmostProcessProvider(),
        pasteSender: any PasteCommandDispatching = PasteCommandService(),
        hudPresenter: (any InlinePolishHUDPresenting)? = nil,
        configProvider: @escaping () -> UserDefaultsConfig = { UserDefaultsConfig() },
        updateConfig: @escaping (inout UserDefaultsConfig) -> Void = { updated in
            _ = updated
        },
        imageSaveHandler: ((Data) -> Bool)? = nil,
        urlOpener: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) },
        openSettingsHandler: @escaping () -> Void = {},
        scrollingCaptureHandler: (() -> Void)? = nil,
        dismissHandler: @escaping () -> Void = {},
        pasteActivationDelay: Duration = .milliseconds(120)
    ) {
        self.payload = payload
        let initialImage = Self.makeMetalSafeDisplayImage(
            payload.makeNSImage(),
            pixelWidth: payload.pixelWidth,
            pixelHeight: payload.pixelHeight
        )
        self.previewImage = initialImage
        self.renderedPreviewImage = initialImage
        self.originProcessID = originProcessID
        self.launchMode = launchMode
        self.isTextSectionExpanded = (launchMode == .directOCR || launchMode == .directTranslate)
        let initialConfig = configProvider()
        self.translationTarget = initialConfig.screenshotTranslationTarget
        self.ocrService = ocrService
        self.barcodeService = barcodeService
        self.translationService = translationService
        self.credentialStore = credentialStore
        self.consentPrompter = consentPrompter
        self.clipboardBridge = clipboardBridge
        self.pinner = pinner
        self.accessibilityPermissionService = accessibilityPermissionService
        self.frontmostProvider = frontmostProvider
        self.pasteSender = pasteSender
        self.hudPresenter = hudPresenter
        self.configProvider = configProvider
        self.updateConfig = updateConfig
        self.imageSaveHandler = imageSaveHandler ?? Self.presentSystemSavePanel
        self.urlOpener = urlOpener
        self.openSettingsHandler = openSettingsHandler
        self.scrollingCaptureHandler = scrollingCaptureHandler
        self.dismissHandler = dismissHandler
        self.pasteActivationDelay = pasteActivationDelay
    }

    var dimensionsLabel: String {
        "\(payload.pixelWidth) × \(payload.pixelHeight) px"
    }

    var imageAspectRatio: CGFloat {
        CGFloat(payload.pixelWidth) / CGFloat(max(1, payload.pixelHeight))
    }

    func toggleAnnotationTool(_ tool: ScreenshotAnnotationTool) {
        if activeAnnotationTool == tool {
            activeAnnotationTool = nil
        } else {
            activeAnnotationTool = tool
        }
    }

    func selectAnnotationColor(_ color: ScreenshotAnnotationColor) {
        selectedAnnotationColor = color
    }

    func selectStrokeSize(_ size: ScreenshotStrokeSize) {
        selectedStrokeSize = size
    }

    func addAnnotation(_ kind: ScreenshotAnnotationKind) {
        let item = ScreenshotAnnotationItem(kind: kind)
        annotationDocument.append(item)
        refreshRenderedPreviewImage()
        if item.isMosaic {
            invalidateRecognizedTextAfterMosaicChange()
        }
    }

    func undoAnnotation() {
        guard let removed = annotationDocument.undo() else {
            return
        }
        refreshRenderedPreviewImage()
        if removed.isMosaic {
            invalidateRecognizedTextAfterMosaicChange()
        }
    }

    func redoAnnotation() {
        guard let restored = annotationDocument.redo() else {
            return
        }
        refreshRenderedPreviewImage()
        if restored.isMosaic {
            invalidateRecognizedTextAfterMosaicChange()
        }
    }

    func clearAnnotations() {
        let hadMosaic = annotationDocument.hasMosaicAnnotations
        annotationDocument.clearAll()
        refreshRenderedPreviewImage()
        if hadMosaic {
            invalidateRecognizedTextAfterMosaicChange()
        }
    }

    func effectiveExportPNGData() -> Data {
        ScreenshotImageRenderer.renderPNGData(
            basePayload: payload,
            annotations: annotationDocument.items
        ) ?? payload.pngData
    }

    func effectiveOCRImageData() -> Data {
        guard annotationDocument.hasMosaicAnnotations else {
            return payload.pngData
        }
        return ScreenshotImageRenderer.renderMosaicOnlyPNGData(
            basePayload: payload,
            annotations: annotationDocument.items
        ) ?? payload.pngData
    }

    func startInitialTasksIfNeeded() {
        guard hasStartedInitialTasks == false else {
            return
        }
        hasStartedInitialTasks = true

        barcodeTask = Task { [weak self] in
            guard let self else { return }
            let barcodes = await self.barcodeService.detectBarcodes(in: self.payload.pngData)
            guard Task.isCancelled == false else { return }
            self.detectedBarcodes = barcodes
        }

        switch launchMode {
        case .workbench, .directScrolling:
            break
        case .directOCR:
            triggerExtractText(autoCopyIfConfigured: true)
        case .directTranslate:
            triggerTranslate(autoCopyIfConfigured: true)
        }
    }

    func cancelActiveTasks() {
        barcodeTask?.cancel()
        barcodeTask = nil
        activeProcessingTask?.cancel()
        activeProcessingTask = nil
        if ocrPhase.isRunning {
            ocrPhase = .idle
        }
        if translationPhase.isRunning {
            translationPhase = .idle
        }
    }

    func closeWorkbench() {
        cancelActiveTasks()
        dismissHandler()
    }

    @discardableResult
    func copyImage() -> Bool {
        let exportData = effectiveExportPNGData()
        guard clipboardBridge.copyImageToClipboardAndHistory(exportData) else {
            statusBannerMessage = L10n.string("screenshot.status.copy-failed")
            return false
        }
        hudPresenter?.showSucceeded(message: L10n.string("screenshot.hud.image-copied"))
        closeWorkbench()
        return true
    }

    @discardableResult
    func saveImage() -> Bool {
        let exportData = effectiveExportPNGData()
        let didSave = imageSaveHandler(exportData)
        if didSave {
            statusBannerMessage = L10n.string("screenshot.status.image-saved")
        }
        return didSave
    }

    var canStartScrollingCapture: Bool {
        scrollingCaptureHandler != nil
    }

    func startScrollingCapture() {
        guard let scrollingCaptureHandler else {
            return
        }
        cancelActiveTasks()
        scrollingCaptureHandler()
    }

    @discardableResult
    func pinImage() -> Bool {
        guard let pinner else {
            return false
        }
        let exportData = effectiveExportPNGData()
        guard pinner.pinScreenshot(pngData: exportData, pointSize: payload.pointSize) != nil else {
            return false
        }
        hudPresenter?.showSucceeded(message: L10n.string("screenshot.hud.pinned"))
        closeWorkbench()
        return true
    }

    func triggerExtractText(autoCopyIfConfigured: Bool = false) {
        activeProcessingTask?.cancel()
        isTextSectionExpanded = true
        activeProcessingTask = Task { [weak self] in
            await self?.performExtractText(autoCopyIfConfigured: autoCopyIfConfigured)
        }
    }

    func triggerTranslate(autoCopyIfConfigured: Bool = false) {
        activeProcessingTask?.cancel()
        isTextSectionExpanded = true
        activeProcessingTask = Task { [weak self] in
            await self?.performTranslate(autoCopyIfConfigured: autoCopyIfConfigured)
        }
    }

    func selectTranslationTarget(_ target: AITranslationTarget) {
        guard translationTarget != target else {
            return
        }
        translationTarget = target
        var config = configProvider()
        config.screenshotTranslationTarget = target
        updateConfig(&config)

        if recognizedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false {
            triggerTranslate(autoCopyIfConfigured: false)
        }
    }

    func performExtractText(autoCopyIfConfigured: Bool = false) async {
        ocrPhase = .running
        statusBannerMessage = nil
        let ocrInputData = effectiveOCRImageData()
        do {
            let result = try await ocrService.recognizeText(in: ocrInputData)
            guard Task.isCancelled == false else { return }
            recognizedText = result.text
            ocrPhase = .succeeded
            logger.info("Screenshot OCR succeeded, observations: \(result.observationsCount)")
            if autoCopyIfConfigured && configProvider().screenshotAutoCopyResult {
                if clipboardBridge.copyTextToClipboardAndHistory(result.text) {
                    statusBannerMessage = L10n.string("screenshot.status.auto-copied-ocr")
                }
            }
        } catch is CancellationError {
            ocrPhase = .idle
        } catch let error as OCRServiceError {
            ocrPhase = .failed(Self.localizedOCRErrorMessage(error))
        } catch {
            ocrPhase = .failed(L10n.string("screenshot.ocr.failed"))
        }
    }

    func performTranslate(autoCopyIfConfigured: Bool = false) async {
        isMissingAPIKeyError = false
        statusBannerMessage = nil

        if recognizedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            await performExtractText(autoCopyIfConfigured: false)
            guard Task.isCancelled == false,
                  case .succeeded = ocrPhase,
                  recognizedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else {
                return
            }
        }

        guard (try? credentialStore.hasAPIKey()) == true else {
            isMissingAPIKeyError = true
            translationPhase = .failed(L10n.string("ai.error.missing-api-key"))
            return
        }

        var currentConfig = configProvider()
        if currentConfig.hasAcknowledgedAIRemoteProcessing == false {
            guard consentPrompter.requestRemoteProcessingConsent() else {
                translationPhase = .idle
                return
            }
            currentConfig.hasAcknowledgedAIRemoteProcessing = true
            updateConfig(&currentConfig)
        }

        let sourceText = recognizedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard sourceText.isEmpty == false else {
            translationPhase = .failed(L10n.string("screenshot.ocr.no-text"))
            return
        }

        translationPhase = .running
        let resolvedPrompt = AIRolePromptResolver.resolveTranslationPrompt(
            currentConfig.inlineAITranslateRolePrompt,
            target: translationTarget
        )

        do {
            let result = try await translationService.translate(
                sourceText,
                target: translationTarget,
                systemPrompt: resolvedPrompt
            )
            guard Task.isCancelled == false else { return }
            translatedText = result.text
            translationPhase = .succeeded
            logger.info("Screenshot translation succeeded, output length: \(result.text.count)")
            if autoCopyIfConfigured && configProvider().screenshotAutoCopyResult {
                if clipboardBridge.copyTextToClipboardAndHistory(result.text) {
                    statusBannerMessage = L10n.string("screenshot.status.auto-copied-translation")
                }
            }
        } catch is CancellationError {
            translationPhase = .idle
        } catch let error as ContentActionError {
            isMissingAPIKeyError = (error.messageKey == "ai.error.missing-api-key")
            translationPhase = .failed(L10n.string(error.messageKey))
        } catch {
            translationPhase = .failed(L10n.string("ai.error.service-unavailable"))
        }
    }

    @discardableResult
    func copyRecognizedText() -> Bool {
        copyTextWithFeedback(
            recognizedText,
            bannerMessage: L10n.string("screenshot.status.ocr-copied")
        )
    }

    @discardableResult
    func copyTranslatedText() -> Bool {
        copyTextWithFeedback(
            translatedText,
            bannerMessage: L10n.string("screenshot.status.translation-copied")
        )
    }

    @discardableResult
    func copyBarcodePayload(_ barcode: DetectedBarcode) -> Bool {
        copyTextWithFeedback(
            barcode.payload,
            bannerMessage: L10n.string("screenshot.status.barcode-copied")
        )
    }

    func openBarcodeURL(_ barcode: DetectedBarcode) {
        guard let url = barcode.openableWebURL else {
            return
        }
        urlOpener(url)
    }

    func openSettingsForAPIKey() {
        closeWorkbench()
        openSettingsHandler()
    }

    func copyAndPasteToOrigin(_ text: String) async -> Bool {
        guard clipboardBridge.copyTextToClipboardAndHistory(text) else {
            statusBannerMessage = L10n.string("screenshot.status.copy-failed")
            return false
        }

        guard let originProcessID else {
            hudPresenter?.showSucceeded(message: L10n.string("screenshot.hud.text-copied"))
            closeWorkbench()
            return false
        }

        guard accessibilityPermissionService.hasAccessibilityPermission else {
            let permissionService = accessibilityPermissionService
            closeWorkbench()
            hudPresenter?.showWarning(
                message: L10n.string("screenshot.hud.copied-accessibility-needed"),
                actionTitle: L10n.string("Open System Settings"),
                onAction: {
                    permissionService.openSystemSettings()
                }
            )
            return false
        }

        closeWorkbench()
        frontmostProvider.reactivateProcess(originProcessID)
        try? await Task.sleep(for: pasteActivationDelay)
        let didPaste = pasteSender.sendPasteCommand()
        if didPaste {
            hudPresenter?.showSucceeded(message: L10n.string("screenshot.hud.pasted"))
        } else {
            hudPresenter?.showWarning(
                message: L10n.string("screenshot.hud.copied-paste-fallback"),
                actionTitle: nil,
                onAction: nil
            )
        }
        return didPaste
    }

    private func copyTextWithFeedback(_ text: String, bannerMessage: String) -> Bool {
        guard clipboardBridge.copyTextToClipboardAndHistory(text) else {
            statusBannerMessage = L10n.string("screenshot.status.copy-failed")
            return false
        }
        statusBannerMessage = bannerMessage
        return true
    }

    private func refreshRenderedPreviewImage() {
        if annotationDocument.hasAnnotations == false {
            renderedPreviewImage = previewImage
            return
        }
        let fullAnnotated = ScreenshotImageRenderer.renderNSImage(
            basePayload: payload,
            annotations: annotationDocument.items
        )
        renderedPreviewImage = Self.makeMetalSafeDisplayImage(
            fullAnnotated,
            pixelWidth: payload.pixelWidth,
            pixelHeight: payload.pixelHeight
        ) ?? previewImage
    }

    private static func makeMetalSafeDisplayImage(
        _ source: NSImage?,
        pixelWidth: Int,
        pixelHeight: Int,
        maxTextureDimension: Int = 12_000
    ) -> NSImage? {
        guard let source else { return nil }
        let largest = max(pixelWidth, pixelHeight)
        guard largest > maxTextureDimension,
              let cgImage = source.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return source
        }
        let scale = CGFloat(maxTextureDimension) / CGFloat(largest)
        let targetW = max(1, Int((CGFloat(cgImage.width) * scale).rounded()))
        let targetH = max(1, Int((CGFloat(cgImage.height) * scale).rounded()))
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: targetW,
            height: targetH,
            bitsPerComponent: 8,
            bytesPerRow: targetW * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return source
        }
        ctx.interpolationQuality = .high
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: targetW, height: targetH))
        guard let downsampled = ctx.makeImage() else {
            return source
        }
        return NSImage(cgImage: downsampled, size: source.size)
    }

    private func invalidateRecognizedTextAfterMosaicChange() {
        guard recognizedText.isEmpty == false || translatedText.isEmpty == false else {
            return
        }
        activeProcessingTask?.cancel()
        recognizedText = ""
        translatedText = ""
        ocrPhase = .idle
        translationPhase = .idle
    }

    private static func localizedOCRErrorMessage(_ error: OCRServiceError) -> String {
        switch error {
        case .noTextFound:
            return L10n.string("screenshot.ocr.no-text")
        case .imageMissing, .imageDecodeFailed, .visionFailed:
            return L10n.string("screenshot.ocr.failed")
        }
    }

    private static func presentSystemSavePanel(_ pngData: Data) -> Bool {
        NSApp.activate()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        panel.nameFieldStringValue = "Screenshot-\(formatter.string(from: Date())).png"
        guard panel.runModal() == .OK, let destinationURL = panel.url else {
            return false
        }
        do {
            try pngData.write(to: destinationURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}
