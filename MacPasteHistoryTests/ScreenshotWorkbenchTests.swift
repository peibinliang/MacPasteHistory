import AppKit
import XCTest
@testable import MacPasteHistory

@MainActor
final class ScreenshotWorkbenchTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "com.peibin.MacPasteHistory.ScreenshotWorkbenchTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        if let suiteName {
            defaults?.removePersistentDomain(forName: suiteName)
        }
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    func testCoordinatorSkipsAndPromptsWhenScreenRecordingPermissionMissing() async {
        let permission = StubScreenRecordingPermissionService(hasPermission: false)
        let clipboard = RecordingScreenshotClipboardBridge()
        let presenter = RecordingWorkbenchPresenter()
        let hud = RecordingHUDPresenter()
        let coordinator = makeCoordinator(
            captureResult: .cancelled,
            permission: permission,
            clipboard: clipboard,
            presenter: presenter,
            hud: hud
        )

        let outcome = await coordinator.runForTesting(mode: .workbench)

        XCTAssertEqual(outcome, .skippedPermissionRequired)
        XCTAssertEqual(permission.requestCallCount, 1)
        XCTAssertNil(presenter.presentedViewModel)
        XCTAssertTrue(clipboard.copiedImages.isEmpty)
        XCTAssertTrue(clipboard.copiedTexts.isEmpty)
        hud.lastWarningAction?()
        XCTAssertEqual(permission.openSettingsCallCount, 1)
    }

    func testCoordinatorCancelDoesNotTouchClipboardOrPresentWorkbench() async {
        let permission = StubScreenRecordingPermissionService(hasPermission: true)
        let clipboard = RecordingScreenshotClipboardBridge()
        let presenter = RecordingWorkbenchPresenter()
        let hud = RecordingHUDPresenter()
        let coordinator = makeCoordinator(
            captureResult: .cancelled,
            permission: permission,
            clipboard: clipboard,
            presenter: presenter,
            hud: hud
        )

        let outcome = await coordinator.runForTesting(mode: .workbench)

        XCTAssertEqual(outcome, .cancelled)
        XCTAssertNil(presenter.presentedViewModel)
        XCTAssertTrue(clipboard.copiedImages.isEmpty)
        XCTAssertTrue(clipboard.copiedTexts.isEmpty)
    }

    func testViewingOCRAndTranslationDoesNotPolluteClipboardUntilExplicitCopy() async throws {
        var config = UserDefaultsConfig(defaults: defaults)
        config.hasAcknowledgedAIRemoteProcessing = true
        config.screenshotAutoCopyResult = false
        config.inlineAITranslateRolePrompt = "请专业翻译为 {{target_language}}"

        let samplePNG = try InteractiveScreenshotServiceTests.makeSamplePNGData(width: 120, height: 80)
        let payload = try XCTUnwrap(InteractiveScreenshotService.decodePayload(from: samplePNG))
        let clipboard = RecordingScreenshotClipboardBridge()
        let translator = RecordingTranslationService(outputText: "你好，世界")

        let viewModel = ScreenshotWorkbenchViewModel(
            payload: payload,
            originProcessID: 4242,
            launchMode: .workbench,
            ocrService: StubOCRService(text: "Hello, world"),
            barcodeService: StubBarcodeService(barcodes: []),
            translationService: translator,
            credentialStore: StubCredentialStore(hasKey: true),
            consentPrompter: StubConsentPrompter(grant: true),
            clipboardBridge: clipboard,
            configProvider: { UserDefaultsConfig(defaults: self.defaults) },
            updateConfig: { _ in }
        )

        await viewModel.performTranslate(autoCopyIfConfigured: true)

        XCTAssertEqual(viewModel.recognizedText, "Hello, world")
        XCTAssertEqual(viewModel.translatedText, "你好，世界")
        XCTAssertEqual(translator.lastTarget, .simplifiedChinese)
        XCTAssertEqual(translator.lastSystemPrompt, "请专业翻译为 Simplified Chinese")
        XCTAssertTrue(clipboard.copiedTexts.isEmpty, "Viewing translation must not write to clipboard")
        XCTAssertTrue(clipboard.copiedImages.isEmpty)

        XCTAssertTrue(viewModel.copyTranslatedText())
        XCTAssertEqual(clipboard.copiedTexts, ["你好，世界"])
    }

    func testDirectTranslateAutoCopiesWhenEnabledAndTargetSwitchPersistsAndRetranslates() async throws {
        var config = UserDefaultsConfig(defaults: defaults)
        config.hasAcknowledgedAIRemoteProcessing = true
        config.screenshotAutoCopyResult = true

        let samplePNG = try InteractiveScreenshotServiceTests.makeSamplePNGData(width: 100, height: 60)
        let payload = try XCTUnwrap(InteractiveScreenshotService.decodePayload(from: samplePNG))
        let clipboard = RecordingScreenshotClipboardBridge()
        let translator = RecordingTranslationService(outputText: "自动复制的中文译文")

        let viewModel = ScreenshotWorkbenchViewModel(
            payload: payload,
            originProcessID: 99,
            launchMode: .directTranslate,
            ocrService: StubOCRService(text: "Source English line"),
            barcodeService: StubBarcodeService(barcodes: []),
            translationService: translator,
            credentialStore: StubCredentialStore(hasKey: true),
            consentPrompter: StubConsentPrompter(grant: true),
            clipboardBridge: clipboard,
            configProvider: { UserDefaultsConfig(defaults: self.defaults) },
            updateConfig: { _ in }
        )

        await viewModel.performTranslate(autoCopyIfConfigured: true)
        XCTAssertEqual(clipboard.copiedTexts, ["自动复制的中文译文"])

        translator.outputText = "日本語の翻訳"
        viewModel.selectTranslationTarget(.japanese)
        try? await Task.sleep(for: .milliseconds(60))

        XCTAssertEqual(UserDefaultsConfig(defaults: defaults).screenshotTranslationTarget, .japanese)
        XCTAssertEqual(translator.lastTarget, .japanese)
        XCTAssertEqual(viewModel.translatedText, "日本語の翻訳")
    }

    func testCopyAndPasteToOriginReactivatesPreviousProcessAndDispatchesPaste() async throws {
        let samplePNG = try InteractiveScreenshotServiceTests.makeSamplePNGData(width: 80, height: 60)
        let payload = try XCTUnwrap(InteractiveScreenshotService.decodePayload(from: samplePNG))
        let clipboard = RecordingScreenshotClipboardBridge()
        let accessibility = StubAccessibilityService(hasPermission: true)
        let frontmost = RecordingFrontmostProvider(currentPID: 777)
        let pasteSender = RecordingPasteDispatcher(succeeds: true)
        var didDismiss = false

        let viewModel = ScreenshotWorkbenchViewModel(
            payload: payload,
            originProcessID: 777,
            launchMode: .workbench,
            ocrService: StubOCRService(text: "Line"),
            barcodeService: StubBarcodeService(barcodes: []),
            translationService: RecordingTranslationService(outputText: "行"),
            credentialStore: StubCredentialStore(hasKey: true),
            consentPrompter: StubConsentPrompter(grant: true),
            clipboardBridge: clipboard,
            accessibilityPermissionService: accessibility,
            frontmostProvider: frontmost,
            pasteSender: pasteSender,
            dismissHandler: { didDismiss = true },
            pasteActivationDelay: .milliseconds(5)
        )

        let didPaste = await viewModel.copyAndPasteToOrigin("Pasted result")

        XCTAssertTrue(didPaste)
        XCTAssertTrue(didDismiss)
        XCTAssertEqual(clipboard.copiedTexts, ["Pasted result"])
        XCTAssertEqual(frontmost.reactivatedPIDs, [777])
        XCTAssertEqual(pasteSender.sendCount, 1)
    }

    private func makeCoordinator(
        captureResult: InteractiveScreenshotResult,
        permission: StubScreenRecordingPermissionService,
        clipboard: RecordingScreenshotClipboardBridge,
        presenter: RecordingWorkbenchPresenter,
        hud: RecordingHUDPresenter
    ) -> ScreenshotWorkbenchCoordinator {
        ScreenshotWorkbenchCoordinator(
            screenshotService: StubInteractiveScreenshotService(result: captureResult),
            screenRecordingPermissionService: permission,
            accessibilityPermissionService: StubAccessibilityService(hasPermission: true),
            ocrService: StubOCRService(text: "Sample OCR"),
            barcodeService: StubBarcodeService(barcodes: []),
            translationService: RecordingTranslationService(outputText: "示例译文"),
            credentialStore: StubCredentialStore(hasKey: true),
            consentPrompter: StubConsentPrompter(grant: true),
            clipboardBridge: clipboard,
            frontmostProvider: RecordingFrontmostProvider(currentPID: 1001),
            pasteSender: RecordingPasteDispatcher(succeeds: true),
            presenter: presenter,
            hudPresenter: hud,
            configProvider: { UserDefaultsConfig(defaults: self.defaults) },
            openSettingsHandler: {}
        )
    }
}

private struct StubInteractiveScreenshotService: InteractiveScreenshotServing {
    let result: InteractiveScreenshotResult
    func captureInteractiveSelection() async throws -> InteractiveScreenshotResult { result }
}

private final class StubScreenRecordingPermissionService: ScreenRecordingPermissionServing {
    var hasScreenRecordingPermission: Bool
    private(set) var requestCallCount = 0
    private(set) var openSettingsCallCount = 0

    init(hasPermission: Bool) {
        self.hasScreenRecordingPermission = hasPermission
    }

    func requestPermission() -> Bool {
        requestCallCount += 1
        return hasScreenRecordingPermission
    }

    func openSystemSettings() {
        openSettingsCallCount += 1
    }
}

private final class RecordingScreenshotClipboardBridge: ScreenshotClipboardWriting {
    private(set) var copiedImages: [Data] = []
    private(set) var copiedTexts: [String] = []

    func copyImageToClipboardAndHistory(_ pngData: Data) -> Bool {
        copiedImages.append(pngData)
        return true
    }

    func copyTextToClipboardAndHistory(_ text: String) -> Bool {
        copiedTexts.append(text)
        return true
    }
}

@MainActor
private final class RecordingWorkbenchPresenter: ScreenshotWorkbenchPresenting {
    private(set) var presentedViewModel: ScreenshotWorkbenchViewModel?
    private(set) var dismissCount = 0

    func present(viewModel: ScreenshotWorkbenchViewModel) {
        presentedViewModel = viewModel
    }

    func dismiss() {
        dismissCount += 1
    }
}

@MainActor
private final class RecordingHUDPresenter: InlinePolishHUDPresenting {
    private(set) var lastWarningAction: (() -> Void)?

    func showPolishing(onCancel: @escaping () -> Void) {}
    func showSucceeded(message: String) {}
    func showWarning(message: String, actionTitle: String?, onAction: (() -> Void)?) {
        lastWarningAction = onAction
    }
    func showFailed(message: String) {}
    func dismiss() {}
}

private struct StubOCRService: OCRServicing {
    let text: String
    func recognizeText(in imageURL: URL) async throws -> OCRResult {
        OCRResult(text: text, observationsCount: 1, languages: ["en-US"])
    }
    func recognizeText(in imageData: Data) async throws -> OCRResult {
        OCRResult(text: text, observationsCount: 1, languages: ["en-US"])
    }
}

private struct StubBarcodeService: BarcodeDetecting {
    let barcodes: [DetectedBarcode]
    func detectBarcodes(in imageData: Data) async -> [DetectedBarcode] { barcodes }
}

private final class RecordingTranslationService: AITextTranslationServing, @unchecked Sendable {
    var outputText: String
    private(set) var lastTarget: AITranslationTarget?
    private(set) var lastSystemPrompt: String?

    init(outputText: String) {
        self.outputText = outputText
    }

    func translate(_ text: String) async throws -> AITextTranslationOutcome {
        try await translate(text, target: nil, systemPrompt: nil)
    }

    func translate(
        _ text: String,
        target: AITranslationTarget?,
        systemPrompt: String?
    ) async throws -> AITextTranslationOutcome {
        lastTarget = target
        lastSystemPrompt = systemPrompt
        return AITextTranslationOutcome(
            text: outputText,
            usage: nil,
            usagePersistenceFailed: false
        )
    }
}

private struct StubCredentialStore: AICredentialStoring {
    let hasKey: Bool
    func saveAPIKey(_ apiKey: String) throws {}
    func readAPIKey() throws -> String? { hasKey ? "sk-test" : nil }
    func deleteAPIKey() throws {}
    func hasAPIKey() throws -> Bool { hasKey }
}

@MainActor
private struct StubConsentPrompter: InlineAIRemoteConsentPrompting {
    let grant: Bool
    func requestRemoteProcessingConsent() -> Bool { grant }
}

private final class StubAccessibilityService: AccessibilityPermissionServing {
    var hasAccessibilityPermission: Bool
    init(hasPermission: Bool) {
        self.hasAccessibilityPermission = hasPermission
    }
    func openSystemSettings() {}
}

@MainActor
private final class RecordingFrontmostProvider: FrontmostProcessProviding {
    let currentPID: pid_t?
    private(set) var reactivatedPIDs: [pid_t] = []

    init(currentPID: pid_t?) {
        self.currentPID = currentPID
    }

    func frontmostProcessIdentifier() -> pid_t? { currentPID }
    func reactivateProcess(_ pid: pid_t) {
        reactivatedPIDs.append(pid)
    }
}

private final class RecordingPasteDispatcher: PasteCommandDispatching {
    let succeeds: Bool
    private(set) var sendCount = 0

    init(succeeds: Bool) {
        self.succeeds = succeeds
    }

    func sendPasteCommand() -> Bool {
        sendCount += 1
        return succeeds
    }
}
