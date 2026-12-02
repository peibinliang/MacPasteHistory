import AppKit
import Foundation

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
    private(set) var lastOutcome: InlineAIPolishOutcome?

    init(
        selectedTextReader: any SelectedTextReading,
        snapshotter: any PasteboardSnapshotting,
        restorationState: ClipboardRestorationState,
        polishingService: any AITextPolishingServing,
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
        if activeTask != nil {
            cancelActiveExecution()
            return
        }
        activeTask = Task { [weak self] in
            guard let self else { return .cancelled }
            let outcome = await self.performInlinePolish()
            self.lastOutcome = outcome
            self.activeTask = nil
            return outcome
        }
    }

    @discardableResult
    func runForTesting() async -> InlineAIPolishOutcome {
        let outcome = await performInlinePolish()
        lastOutcome = outcome
        return outcome
    }

    func cancelActiveExecution() {
        activeTask?.cancel()
        activeTask = nil
        lastOutcome = .cancelled
        hudPresenter.showWarning(
            message: L10n.string("ai.inline-polish.hud.cancelled"),
            actionTitle: nil,
            onAction: nil
        )
    }

    private func performInlinePolish() async -> InlineAIPolishOutcome {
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
            logger.info("Skipped inline AI polish because sensitive content was detected")
            hudPresenter.showWarning(
                message: L10n.string("ai.inline-polish.hud.sensitive-blocked"),
                actionTitle: nil,
                onAction: nil
            )
            return .skippedSensitiveContent
        }

        return await polishAndReplaceSelection(selectedText: selectedText, originPID: originPID)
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

    private func polishAndReplaceSelection(
        selectedText: String,
        originPID: pid_t
    ) async -> InlineAIPolishOutcome {
        hudPresenter.showPolishing { [weak self] in
            self?.cancelActiveExecution()
        }
        logger.info("Starting inline AI polish, input length: \(selectedText.count)")

        let polishedText: String
        do {
            let outcome = try await polishingService.polish(selectedText)
            polishedText = outcome.text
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

        return await writePasteAndRestoreClipboard(polishedText: polishedText)
    }

    private func writePasteAndRestoreClipboard(polishedText: String) async -> InlineAIPolishOutcome {
        restorationState.beginSuppression()
        let priorSnapshot = snapshotter.captureSnapshot()
        defer {
            snapshotter.restore(priorSnapshot)
            restorationState.endSuppression(ignoringUpToChangeCount: snapshotter.changeCount)
        }

        guard snapshotter.writePlainText(polishedText),
              pasteSender.sendPasteCommand() else {
            let message = L10n.string("ai.inline-polish.hud.paste-failed")
            hudPresenter.showFailed(message: message)
            return .failed(message)
        }

        try? await Task.sleep(for: pasteRestoreDelay)
        logger.info("Inline AI polish pasted and restored clipboard, output length: \(polishedText.count)")
        hudPresenter.showSucceeded(message: L10n.string("ai.inline-polish.hud.succeeded"))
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
