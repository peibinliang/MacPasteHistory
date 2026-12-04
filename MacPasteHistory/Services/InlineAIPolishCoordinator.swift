import AppKit
import Foundation

enum InlineAIOperation: Equatable {
    case polish
    case translate
}

enum InlineAIPolishOutcome: Equatable {
    case pastedAndRestoredClipboard
    case cancelled
    case skippedPermissionRequired
    case skippedMissingAPIKey
    case skippedConsentDeclined
    case skippedNoTargetApplication
    case skippedNoSelection
    case skippedSensitiveContent
    case abortedFocusChanged
    case failed(String)
}

@MainActor
protocol FrontmostProcessProviding {
    func frontmostProcessIdentifier() -> pid_t?
    func reactivateProcess(_ pid: pid_t)
}

@MainActor
protocol InlineAIRemoteConsentPrompting {
    func requestRemoteProcessingConsent() -> Bool
}

@MainActor
final class InlineAIPolishCoordinator {
    private let logger = Logger(category: "InlineAIPolishCoordinator")
    private let selectedTextReader: any SelectedTextReading
    private let snapshotter: any PasteboardSnapshotting
    private let restorationState: ClipboardRestorationState
    private let polishingService: any AITextPolishingServing
    private let translationService: any AITextTranslationServing
    private let credentialStore: any AICredentialStoring
    private let accessibilityPermissionService: any AccessibilityPermissionServing
    private let pasteSender: any PasteCommandDispatching
    private let frontmostProvider: any FrontmostProcessProviding
    private let consentPrompter: any InlineAIRemoteConsentPrompting
    private let hudPresenter: any InlinePolishHUDPresenting
    private let configProvider: () -> UserDefaultsConfig
    private let setRemoteConsentAccepted: () -> Void
    private let openSettingsHandler: () -> Void
    private let pasteRestoreDelay: Duration

    private var activeTask: Task<InlineAIPolishOutcome, Never>?
    private var activeOperation: InlineAIOperation?
    private(set) var lastOutcome: InlineAIPolishOutcome?

    init(
        selectedTextReader: any SelectedTextReading,
        snapshotter: any PasteboardSnapshotting,
        restorationState: ClipboardRestorationState,
        polishingService: any AITextPolishingServing,
        translationService: any AITextTranslationServing = AITextTranslationService(),
        credentialStore: any AICredentialStoring,
        accessibilityPermissionService: any AccessibilityPermissionServing,
        pasteSender: any PasteCommandDispatching,
        frontmostProvider: any FrontmostProcessProviding = SystemFrontmostProcessProvider(),
        consentPrompter: any InlineAIRemoteConsentPrompting = SystemInlineAIRemoteConsentPrompter(),
        hudPresenter: any InlinePolishHUDPresenting,
        configProvider: @escaping () -> UserDefaultsConfig = { UserDefaultsConfig() },
        setRemoteConsentAccepted: @escaping () -> Void = {
            var config = UserDefaultsConfig()
            config.hasAcknowledgedAIRemoteProcessing = true
        },
        openSettingsHandler: @escaping () -> Void,
        pasteRestoreDelay: Duration = .milliseconds(300)
    ) {
        self.selectedTextReader = selectedTextReader
        self.snapshotter = snapshotter
        self.restorationState = restorationState
        self.polishingService = polishingService
        self.translationService = translationService
        self.credentialStore = credentialStore
        self.accessibilityPermissionService = accessibilityPermissionService
        self.pasteSender = pasteSender
        self.frontmostProvider = frontmostProvider
        self.consentPrompter = consentPrompter
        self.hudPresenter = hudPresenter
        self.configProvider = configProvider
        self.setRemoteConsentAccepted = setRemoteConsentAccepted
        self.openSettingsHandler = openSettingsHandler
        self.pasteRestoreDelay = pasteRestoreDelay
    }

    func triggerFromShortcut() {
        trigger(operation: .polish)
    }

    func triggerTranslateFromShortcut() {
        trigger(operation: .translate)
    }

    @discardableResult
    func runForTesting() async -> InlineAIPolishOutcome {
        let outcome = await performInlineOperation(.polish)
        lastOutcome = outcome
        return outcome
    }

    @discardableResult
    func runTranslateForTesting() async -> InlineAIPolishOutcome {
        let outcome = await performInlineOperation(.translate)
        lastOutcome = outcome
        return outcome
    }

    func cancelActiveExecution() {
        let cancelledOperation = activeOperation
        activeTask?.cancel()
        activeTask = nil
        activeOperation = nil
        lastOutcome = .cancelled
        let messageKey = cancelledOperation == .translate
            ? "ai.inline-translate.hud.cancelled"
            : "ai.inline-polish.hud.cancelled"
        hudPresenter.showWarning(
            message: L10n.string(messageKey),
            actionTitle: nil,
            onAction: nil
        )
    }

    private func trigger(operation: InlineAIOperation) {
        if activeTask != nil {
            cancelActiveExecution()
            return
        }
        activeOperation = operation
        activeTask = Task { [weak self] in
            guard let self else { return .cancelled }
            let outcome = await self.performInlineOperation(operation)
            self.lastOutcome = outcome
            self.activeTask = nil
            self.activeOperation = nil
            return outcome
        }
    }

    private func performInlineOperation(_ operation: InlineAIOperation) async -> InlineAIPolishOutcome {
        if let blockedOutcome = validatePrerequisites() {
            return blockedOutcome
        }
        guard let originPID = validOriginProcessIdentifier() else {
            hudPresenter.showWarning(
                message: L10n.string("ai.inline-polish.hud.no-selection"),
                actionTitle: nil,
                onAction: nil
            )
            return .skippedNoTargetApplication
        }
        if await ensureRemoteConsentIfNeeded(originPID: originPID) == false {
            return .skippedConsentDeclined
        }

        guard let selectedText = await readSelectionWithoutPollutingHistory() else {
            return .skippedNoSelection
        }
        if configProvider().filterSensitiveContent,
           SensitiveContentDetector.isSensitive(selectedText) {
            logger.info("Skipped inline AI operation because sensitive content was detected")
            hudPresenter.showWarning(
                message: L10n.string("ai.inline-polish.hud.sensitive-blocked"),
                actionTitle: nil,
                onAction: nil
            )
            return .skippedSensitiveContent
        }

        return await transformAndReplaceSelection(
            selectedText: selectedText,
            originPID: originPID,
            operation: operation
        )
    }

    private func validatePrerequisites() -> InlineAIPolishOutcome? {
        guard accessibilityPermissionService.hasAccessibilityPermission else {
            hudPresenter.showWarning(
                message: L10n.string("ai.inline-polish.hud.permission-required"),
                actionTitle: L10n.string("Open System Settings"),
                onAction: { [accessibilityPermissionService] in
                    accessibilityPermissionService.openSystemSettings()
                }
            )
            return .skippedPermissionRequired
        }
        guard (try? credentialStore.hasAPIKey()) == true else {
            hudPresenter.showWarning(
                message: L10n.string("ai.error.missing-api-key"),
                actionTitle: L10n.string("Settings"),
                onAction: openSettingsHandler
            )
            return .skippedMissingAPIKey
        }
        return nil
    }

    private func validOriginProcessIdentifier() -> pid_t? {
        guard let pid = frontmostProvider.frontmostProcessIdentifier(),
              pid != ProcessInfo.processInfo.processIdentifier else {
            return nil
        }
        return pid
    }

    private func ensureRemoteConsentIfNeeded(originPID: pid_t) async -> Bool {
        guard configProvider().hasAcknowledgedAIRemoteProcessing == false else {
            return true
        }
        let accepted = consentPrompter.requestRemoteProcessingConsent()
        if accepted {
            setRemoteConsentAccepted()
            frontmostProvider.reactivateProcess(originPID)
            try? await Task.sleep(for: pasteRestoreDelay)
        }
        return accepted
    }

    private func readSelectionWithoutPollutingHistory() async -> String? {
        restorationState.beginSuppression()
        defer {
            restorationState.endSuppression(ignoringUpToChangeCount: snapshotter.changeCount)
        }

        let readResult = await selectedTextReader.readSelectedText()
        switch readResult {
        case .accessibility(let text):
            return text
        case let .simulatedCopy(text, priorSnapshot):
            snapshotter.restore(priorSnapshot)
            return text
        case .permissionDenied:
            hudPresenter.showWarning(
                message: L10n.string("ai.inline-polish.hud.permission-required"),
                actionTitle: L10n.string("Open System Settings"),
                onAction: { [accessibilityPermissionService] in
                    accessibilityPermissionService.openSystemSettings()
                }
            )
            return nil
        case .noSelection:
            hudPresenter.showWarning(
                message: L10n.string("ai.inline-polish.hud.no-selection"),
                actionTitle: nil,
                onAction: nil
            )
            return nil
        }
    }

    private func transformAndReplaceSelection(
        selectedText: String,
        originPID: pid_t,
        operation: InlineAIOperation
    ) async -> InlineAIPolishOutcome {
        let target = configProvider().inlineAITranslationTarget
        let progressMessage = progressHUDMessage(for: operation, target: target)
        hudPresenter.showProcessing(message: progressMessage) { [weak self] in
            self?.cancelActiveExecution()
        }
        logger.info("Starting inline AI operation, input length: \(selectedText.count)")

        let transformedText: String
        do {
            transformedText = try await executeRemoteOperation(
                operation,
                text: selectedText,
                target: target
            )
        } catch is CancellationError {
            return .cancelled
        } catch let error as ContentActionError {
            let message = L10n.string(error.messageKey)
            hudPresenter.showFailed(message: message)
            return .failed(message)
        } catch {
            let message = L10n.string("ai.error.service-unavailable")
            hudPresenter.showFailed(message: message)
            return .failed(message)
        }

        guard Task.isCancelled == false else {
            return .cancelled
        }
        guard frontmostProvider.frontmostProcessIdentifier() == originPID else {
            hudPresenter.showWarning(
                message: L10n.string("ai.inline-polish.hud.focus-changed"),
                actionTitle: nil,
                onAction: nil
            )
            return .abortedFocusChanged
        }

        let successKey = operation == .translate
            ? "ai.inline-translate.hud.succeeded"
            : "ai.inline-polish.hud.succeeded"
        return await writePasteAndRestoreClipboard(
            outputText: transformedText,
            successMessage: L10n.string(successKey)
        )
    }

    private func executeRemoteOperation(
        _ operation: InlineAIOperation,
        text: String,
        target: AITranslationTarget
    ) async throws -> String {
        let currentConfig = configProvider()
        switch operation {
        case .polish:
            let prompt = AIRolePromptResolver.resolvePolishPrompt(currentConfig.inlineAIPolishRolePrompt)
            return try await polishingService.polish(text, systemPrompt: prompt).text
        case .translate:
            let prompt = AIRolePromptResolver.resolveTranslationPrompt(
                currentConfig.inlineAITranslateRolePrompt,
                target: target
            )
            return try await translationService.translate(
                text,
                target: target,
                systemPrompt: prompt
            ).text
        }
    }

    private func progressHUDMessage(
        for operation: InlineAIOperation,
        target: AITranslationTarget
    ) -> String {
        switch operation {
        case .polish:
            return L10n.string("ai.inline-polish.hud.polishing")
        case .translate:
            return String(
                format: L10n.string("ai.inline-translate.hud.translating"),
                L10n.string(target.titleKey)
            )
        }
    }

    private func writePasteAndRestoreClipboard(
        outputText: String,
        successMessage: String
    ) async -> InlineAIPolishOutcome {
        restorationState.beginSuppression()
        let priorSnapshot = snapshotter.captureSnapshot()
        defer {
            snapshotter.restore(priorSnapshot)
            restorationState.endSuppression(ignoringUpToChangeCount: snapshotter.changeCount)
        }

        guard snapshotter.writePlainText(outputText),
              pasteSender.sendPasteCommand() else {
            let message = L10n.string("ai.inline-polish.hud.paste-failed")
            hudPresenter.showFailed(message: message)
            return .failed(message)
        }

        try? await Task.sleep(for: pasteRestoreDelay)
        logger.info("Inline AI operation pasted and restored clipboard, output length: \(outputText.count)")
        hudPresenter.showSucceeded(message: successMessage)
        return .pastedAndRestoredClipboard
    }
}

struct SystemFrontmostProcessProvider: FrontmostProcessProviding {
    func frontmostProcessIdentifier() -> pid_t? {
        NSWorkspace.shared.frontmostApplication?.processIdentifier
    }

    func reactivateProcess(_ pid: pid_t) {
        NSRunningApplication(processIdentifier: pid)?.activate(options: PasteActivationPolicy.options)
    }
}

struct SystemInlineAIRemoteConsentPrompter: InlineAIRemoteConsentPrompting {
    func requestRemoteProcessingConsent() -> Bool {
        NSApp.activate()
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L10n.string("ai.consent.title")
        alert.informativeText = L10n.string("ai.consent.message")
        alert.addButton(withTitle: L10n.string("ai.consent.continue"))
        alert.addButton(withTitle: L10n.string("Cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }
}
