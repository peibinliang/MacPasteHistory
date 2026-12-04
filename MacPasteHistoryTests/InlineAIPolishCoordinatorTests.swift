import XCTest
@testable import MacPasteHistory

@MainActor
final class InlineAIPolishCoordinatorTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var config: UserDefaultsConfig!

    override func setUpWithError() throws {
        try super.setUpWithError()
        suiteName = "InlineAIPolishCoordinatorTests-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        config = UserDefaultsConfig(defaults: defaults)
        config.hasAcknowledgedAIRemoteProcessing = true
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
        config = nil
        defaults = nil
        suiteName = nil
        try super.tearDownWithError()
    }

    func testRun_whenSimulatedCopySucceeds_shouldPolishPasteRestorePriorClipboardAndSuppressHistory() async {
        let snapshotter = FakePasteboardSnapshotter(initialText: "用户的原始剪贴板内容")
        let priorSnapshot = snapshotter.captureSnapshot()
        let reader = StubSelectedTextReader {
            _ = snapshotter.writePlainText("这句微信草稿有点乱帮我改通顺")
            return .simulatedCopy(text: "这句微信草稿有点乱帮我改通顺", priorSnapshot: priorSnapshot)
        }
        let restorationState = ClipboardRestorationState()
        let polishingService = StubInlinePolishingService(output: "这句微信消息已经整理得清晰自然。")
        var clipboardObservedAtPasteMoment: String?
        let pasteSender = SpyPasteCommandDispatcher {
            clipboardObservedAtPasteMoment = snapshotter.currentString()
        }
        let hud = SpyInlinePolishHUDPresenter()
        let coordinator = makeCoordinator(
            reader: reader,
            snapshotter: snapshotter,
            restorationState: restorationState,
            polishingService: polishingService,
            pasteSender: pasteSender,
            hud: hud
        )

        let outcome = await coordinator.runForTesting()

        XCTAssertEqual(outcome, .pastedAndRestoredClipboard)
        XCTAssertEqual(clipboardObservedAtPasteMoment, "这句微信消息已经整理得清晰自然。")
        XCTAssertEqual(snapshotter.currentString(), "用户的原始剪贴板内容")
        XCTAssertEqual(pasteSender.pasteCallCount, 1)
        XCTAssertTrue(restorationState.shouldSkipChange(currentChangeCount: snapshotter.changeCount))
        XCTAssertFalse(restorationState.shouldSkipChange(currentChangeCount: snapshotter.changeCount + 1))
        XCTAssertEqual(hud.succeededMessages.count, 1)
    }

    func testRun_whenFocusChangesWhilePolishing_shouldAbortPasteAndPreservePriorClipboard() async {
        let snapshotter = FakePasteboardSnapshotter(initialText: "保持不变的原剪贴板")
        let priorSnapshot = snapshotter.captureSnapshot()
        let frontmost = MutableFrontmostProcessProvider(pid: 4242)
        let reader = StubSelectedTextReader {
            _ = snapshotter.writePlainText("待润色文本")
            return .simulatedCopy(text: "待润色文本", priorSnapshot: priorSnapshot)
        }
        let polishingService = StubInlinePolishingService(
            output: "润色后的文本",
            onPolish: { frontmost.pid = 9999 }
        )
        let pasteSender = SpyPasteCommandDispatcher()
        let hud = SpyInlinePolishHUDPresenter()
        let coordinator = makeCoordinator(
            reader: reader,
            snapshotter: snapshotter,
            restorationState: ClipboardRestorationState(),
            polishingService: polishingService,
            pasteSender: pasteSender,
            frontmost: frontmost,
            hud: hud
        )

        let outcome = await coordinator.runForTesting()

        XCTAssertEqual(outcome, .abortedFocusChanged)
        XCTAssertEqual(pasteSender.pasteCallCount, 0)
        XCTAssertEqual(snapshotter.currentString(), "保持不变的原剪贴板")
        XCTAssertEqual(hud.warningMessages.count, 1)
    }

    func testRun_whenSensitiveTextSelectedAndFilterEnabled_shouldBlockRemoteCallAndKeepPriorClipboard() async {
        config.filterSensitiveContent = true
        let snapshotter = FakePasteboardSnapshotter(initialText: "原剪贴板")
        let priorSnapshot = snapshotter.captureSnapshot()
        let reader = StubSelectedTextReader {
            _ = snapshotter.writePlainText("Authorization: Bearer sk-live-1234567890abcdefghijklmnop")
            return .simulatedCopy(
                text: "Authorization: Bearer sk-live-1234567890abcdefghijklmnop",
                priorSnapshot: priorSnapshot
            )
        }
        let polishingService = StubInlinePolishingService(output: "should-not-run")
        let pasteSender = SpyPasteCommandDispatcher()
        let hud = SpyInlinePolishHUDPresenter()
        let coordinator = makeCoordinator(
            reader: reader,
            snapshotter: snapshotter,
            restorationState: ClipboardRestorationState(),
            polishingService: polishingService,
            pasteSender: pasteSender,
            hud: hud
        )

        let outcome = await coordinator.runForTesting()

        XCTAssertEqual(outcome, .skippedSensitiveContent)
        XCTAssertEqual(polishingService.callCount, 0)
        XCTAssertEqual(pasteSender.pasteCallCount, 0)
        XCTAssertEqual(snapshotter.currentString(), "原剪贴板")
    }

    func testRun_whenAPIKeyMissing_shouldSkipBeforeReadingSelection() async {
        let snapshotter = FakePasteboardSnapshotter(initialText: "原剪贴板")
        var didAttemptRead = false
        let reader = StubSelectedTextReader {
            didAttemptRead = true
            return .accessibility("文本")
        }
        let hud = SpyInlinePolishHUDPresenter()
        let coordinator = makeCoordinator(
            reader: reader,
            snapshotter: snapshotter,
            restorationState: ClipboardRestorationState(),
            polishingService: StubInlinePolishingService(output: "ignored"),
            credentialStore: StubInlineCredentialStore(apiKey: nil),
            pasteSender: SpyPasteCommandDispatcher(),
            hud: hud
        )

        let outcome = await coordinator.runForTesting()

        XCTAssertEqual(outcome, .skippedMissingAPIKey)
        XCTAssertFalse(didAttemptRead)
        XCTAssertEqual(hud.warningMessages.count, 1)
    }

    func testTriggerFromShortcut_whenAlreadyRunning_shouldCancelInFlightTask() async {
        let snapshotter = FakePasteboardSnapshotter(initialText: "原剪贴板")
        let reader = StubSelectedTextReader { .accessibility("需要长时间润色的文本") }
        let polishingService = SlowCancellablePolishingService()
        let pasteSender = SpyPasteCommandDispatcher()
        let hud = SpyInlinePolishHUDPresenter()
        let coordinator = makeCoordinator(
            reader: reader,
            snapshotter: snapshotter,
            restorationState: ClipboardRestorationState(),
            polishingService: polishingService,
            pasteSender: pasteSender,
            hud: hud
        )

        coordinator.triggerFromShortcut()
        try? await Task.sleep(for: .milliseconds(20))
        coordinator.triggerFromShortcut()

        XCTAssertEqual(coordinator.lastOutcome, .cancelled)
        XCTAssertEqual(pasteSender.pasteCallCount, 0)
        XCTAssertEqual(snapshotter.currentString(), "原剪贴板")
    }

    func testRunTranslate_shouldUseConfiguredInlineTargetPasteAndRestorePriorClipboard() async {
        config.inlineAITranslationTarget = .japanese
        let snapshotter = FakePasteboardSnapshotter(initialText: "触发前的原剪贴板")
        let priorSnapshot = snapshotter.captureSnapshot()
        let reader = StubSelectedTextReader {
            _ = snapshotter.writePlainText("明天下午三点开评审会")
            return .simulatedCopy(text: "明天下午三点开评审会", priorSnapshot: priorSnapshot)
        }
        let restorationState = ClipboardRestorationState()
        let translationService = SpyInlineTranslationService(output: "明日の午後3時にレビュー会議を開きます。")
        var clipboardObservedAtPasteMoment: String?
        let pasteSender = SpyPasteCommandDispatcher {
            clipboardObservedAtPasteMoment = snapshotter.currentString()
        }
        let hud = SpyInlinePolishHUDPresenter()
        let coordinator = makeCoordinator(
            reader: reader,
            snapshotter: snapshotter,
            restorationState: restorationState,
            polishingService: StubInlinePolishingService(output: "unused"),
            translationService: translationService,
            pasteSender: pasteSender,
            hud: hud
        )

        let outcome = await coordinator.runTranslateForTesting()

        XCTAssertEqual(outcome, .pastedAndRestoredClipboard)
        XCTAssertEqual(translationService.recordedTargets, [.japanese])
        XCTAssertEqual(clipboardObservedAtPasteMoment, "明日の午後3時にレビュー会議を開きます。")
        XCTAssertEqual(snapshotter.currentString(), "触发前的原剪贴板")
        XCTAssertEqual(pasteSender.pasteCallCount, 1)
        XCTAssertTrue(restorationState.shouldSkipChange(currentChangeCount: snapshotter.changeCount))
        XCTAssertFalse(restorationState.shouldSkipChange(currentChangeCount: snapshotter.changeCount + 1))
        XCTAssertEqual(hud.succeededMessages.count, 1)
    }

    func testTriggerTranslate_whenPolishAlreadyRunning_shouldCancelActiveTaskWithoutPasting() async {
        let snapshotter = FakePasteboardSnapshotter(initialText: "原剪贴板")
        let reader = StubSelectedTextReader { .accessibility("在途文本") }
        let pasteSender = SpyPasteCommandDispatcher()
        let hud = SpyInlinePolishHUDPresenter()
        let coordinator = makeCoordinator(
            reader: reader,
            snapshotter: snapshotter,
            restorationState: ClipboardRestorationState(),
            polishingService: SlowCancellablePolishingService(),
            translationService: SpyInlineTranslationService(output: "translated"),
            pasteSender: pasteSender,
            hud: hud
        )

        coordinator.triggerFromShortcut()
        try? await Task.sleep(for: .milliseconds(20))
        coordinator.triggerTranslateFromShortcut()

        XCTAssertEqual(coordinator.lastOutcome, .cancelled)
        XCTAssertEqual(pasteSender.pasteCallCount, 0)
        XCTAssertEqual(snapshotter.currentString(), "原剪贴板")
    }

    func testRunPolishAndTranslate_shouldPassCustomRolePromptsAndResolveTargetPlaceholder() async {
        config.inlineAIPolishRolePrompt = "请改为简洁专业的技术周报语气，仅输出正文。"
        config.inlineAITranslateRolePrompt = "你是资深海外客服，请把文本译为地道的 {{target_language}}，仅输出译文。"
        config.inlineAITranslationTarget = .korean

        let snapshotter = FakePasteboardSnapshotter(initialText: "原剪贴板")
        let reader = StubSelectedTextReader { .accessibility("今天把接口修好了") }
        let polishingService = StubInlinePolishingService(output: "已完成接口问题修复。")
        let translationService = SpyInlineTranslationService(output: "오늘 인터페이스 문제를 수정했습니다.")
        let coordinator = makeCoordinator(
            reader: reader,
            snapshotter: snapshotter,
            restorationState: ClipboardRestorationState(),
            polishingService: polishingService,
            translationService: translationService,
            pasteSender: SpyPasteCommandDispatcher(),
            hud: SpyInlinePolishHUDPresenter()
        )

        _ = await coordinator.runForTesting()
        _ = await coordinator.runTranslateForTesting()

        XCTAssertEqual(polishingService.recordedPrompts, ["请改为简洁专业的技术周报语气，仅输出正文。"])
        XCTAssertEqual(
            translationService.recordedPrompts,
            ["你是资深海外客服，请把文本译为地道的 Korean，仅输出译文。"]
        )

        // When user omits {{target_language}}, resolver appends target language requirement automatically.
        config.inlineAITranslateRolePrompt = "请用礼貌商务口吻翻译，仅输出结果。"
        _ = await coordinator.runTranslateForTesting()
        XCTAssertTrue(translationService.recordedPrompts.last??.contains("Target language: Korean.") == true)
    }

    private func makeCoordinator(
        reader: any SelectedTextReading,
        snapshotter: any PasteboardSnapshotting,
        restorationState: ClipboardRestorationState,
        polishingService: any AITextPolishingServing,
        translationService: any AITextTranslationServing = SpyInlineTranslationService(output: "translated"),
        credentialStore: any AICredentialStoring = StubInlineCredentialStore(apiKey: "sk-test-key"),
        accessibility: any AccessibilityPermissionServing = StubInlineAccessibilityService(isGranted: true),
        pasteSender: any PasteCommandDispatching,
        frontmost: any FrontmostProcessProviding = MutableFrontmostProcessProvider(pid: 4242),
        hud: any InlinePolishHUDPresenting
    ) -> InlineAIPolishCoordinator {
        let testConfig = self.config!
        return InlineAIPolishCoordinator(
            selectedTextReader: reader,
            snapshotter: snapshotter,
            restorationState: restorationState,
            polishingService: polishingService,
            translationService: translationService,
            credentialStore: credentialStore,
            accessibilityPermissionService: accessibility,
            pasteSender: pasteSender,
            frontmostProvider: frontmost,
            consentPrompter: StubConsentPrompter(accepts: true),
            hudPresenter: hud,
            configProvider: { testConfig },
            setRemoteConsentAccepted: {},
            openSettingsHandler: {},
            pasteRestoreDelay: .zero
        )
    }
}

@MainActor
private final class StubSelectedTextReader: SelectedTextReading {
    private let handler: () -> SelectedTextReadResult

    init(handler: @escaping () -> SelectedTextReadResult) {
        self.handler = handler
    }

    func readSelectedText() async -> SelectedTextReadResult {
        handler()
    }
}

private final class StubInlinePolishingService: AITextPolishingServing, @unchecked Sendable {
    private(set) var callCount = 0
    private(set) var recordedPrompts: [String?] = []
    private let output: String
    private let onPolish: (@MainActor () -> Void)?

    init(output: String, onPolish: (@MainActor () -> Void)? = nil) {
        self.output = output
        self.onPolish = onPolish
    }

    func polish(_ text: String) async throws -> AITextPolishingOutcome {
        try await polish(text, systemPrompt: nil)
    }

    func polish(_ text: String, systemPrompt: String?) async throws -> AITextPolishingOutcome {
        callCount += 1
        recordedPrompts.append(systemPrompt)
        if let onPolish {
            await onPolish()
        }
        return AITextPolishingOutcome(text: output, usage: nil, usagePersistenceFailed: false)
    }
}

private final class SlowCancellablePolishingService: AITextPolishingServing, @unchecked Sendable {
    func polish(_ text: String) async throws -> AITextPolishingOutcome {
        try await Task.sleep(for: .seconds(5))
        return AITextPolishingOutcome(text: text, usage: nil, usagePersistenceFailed: false)
    }
}

private final class SpyInlineTranslationService: AITextTranslationServing, @unchecked Sendable {
    private(set) var recordedTargets: [AITranslationTarget?] = []
    private(set) var recordedPrompts: [String?] = []
    private let output: String

    init(output: String) {
        self.output = output
    }

    func translate(_ text: String) async throws -> AITextTranslationOutcome {
        try await translate(text, target: nil, systemPrompt: nil)
    }

    func translate(
        _ text: String,
        target: AITranslationTarget?,
        systemPrompt: String?
    ) async throws -> AITextTranslationOutcome {
        recordedTargets.append(target)
        recordedPrompts.append(systemPrompt)
        return AITextTranslationOutcome(text: output, usage: nil, usagePersistenceFailed: false)
    }
}

private struct StubInlineCredentialStore: AICredentialStoring {
    let apiKey: String?
    func saveAPIKey(_ apiKey: String) throws {}
    func readAPIKey() throws -> String? { apiKey }
    func deleteAPIKey() throws {}
    func hasAPIKey() throws -> Bool { apiKey != nil }
}

private final class StubInlineAccessibilityService: AccessibilityPermissionServing {
    let isGranted: Bool
    init(isGranted: Bool) { self.isGranted = isGranted }
    var hasAccessibilityPermission: Bool { isGranted }
    func openSystemSettings() {}
}

@MainActor
private final class SpyPasteCommandDispatcher: PasteCommandDispatching {
    private(set) var pasteCallCount = 0
    private let onPaste: (() -> Void)?

    init(onPaste: (() -> Void)? = nil) {
        self.onPaste = onPaste
    }

    func sendPasteCommand() -> Bool {
        pasteCallCount += 1
        onPaste?()
        return true
    }
}

@MainActor
private final class MutableFrontmostProcessProvider: FrontmostProcessProviding {
    var pid: pid_t?

    init(pid: pid_t?) {
        self.pid = pid
    }

    func frontmostProcessIdentifier() -> pid_t? { pid }
    func reactivateProcess(_ pid: pid_t) {}
}

@MainActor
private struct StubConsentPrompter: InlineAIRemoteConsentPrompting {
    let accepts: Bool
    func requestRemoteProcessingConsent() -> Bool { accepts }
}

@MainActor
private final class SpyInlinePolishHUDPresenter: InlinePolishHUDPresenting {
    private(set) var succeededMessages: [String] = []
    private(set) var warningMessages: [String] = []
    private(set) var failedMessages: [String] = []

    func showPolishing(onCancel: @escaping () -> Void) {}
    func showSucceeded(message: String) { succeededMessages.append(message) }
    func showWarning(message: String, actionTitle: String?, onAction: (() -> Void)?) {
        warningMessages.append(message)
    }
    func showFailed(message: String) { failedMessages.append(message) }
    func dismiss() {}
}
