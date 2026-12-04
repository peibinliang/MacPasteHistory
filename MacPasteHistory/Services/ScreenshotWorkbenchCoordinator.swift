import AppKit
import Foundation

@MainActor
final class ScreenshotWorkbenchCoordinator {
    private let logger = Logger(category: "ScreenshotWorkbenchCoordinator")
    private let screenshotService: any InteractiveScreenshotServing
    private let screenRecordingPermissionService: any ScreenRecordingPermissionServing
    private let accessibilityPermissionService: any AccessibilityPermissionServing
    private let ocrService: any OCRServicing
    private let barcodeService: any BarcodeDetecting
    private let translationService: any AITextTranslationServing
    private let credentialStore: any AICredentialStoring
    private let consentPrompter: any InlineAIRemoteConsentPrompting
    private let clipboardBridge: any ScreenshotClipboardWriting
    private let pinner: (any ScreenshotPinning)?
    private let scrollingCaptureController: (any ScrollingCaptureControlling)?
    private let frontmostProvider: any FrontmostProcessProviding
    private let pasteSender: any PasteCommandDispatching
    private let presenter: any ScreenshotWorkbenchPresenting
    private let hudPresenter: any InlinePolishHUDPresenting
    private let configProvider: () -> UserDefaultsConfig
    private let updateConfig: (inout UserDefaultsConfig) -> Void
    private let openSettingsHandler: () -> Void

    private var activeCaptureTask: Task<ScreenshotCoordinatorOutcome, Never>?
    private(set) var lastOutcome: ScreenshotCoordinatorOutcome?
    private(set) var lastPresentedViewModel: ScreenshotWorkbenchViewModel?

    init(
        screenshotService: any InteractiveScreenshotServing = InteractiveScreenshotService(),
        screenRecordingPermissionService: any ScreenRecordingPermissionServing = ScreenRecordingPermissionService(),
        accessibilityPermissionService: any AccessibilityPermissionServing = AccessibilityPermissionService(),
        ocrService: any OCRServicing = OCRService(),
        barcodeService: any BarcodeDetecting = BarcodeDetectionService(),
        translationService: any AITextTranslationServing = AITextTranslationService(),
        credentialStore: any AICredentialStoring = LocalFileAICredentialStore(),
        consentPrompter: any InlineAIRemoteConsentPrompting = SystemInlineAIRemoteConsentPrompter(),
        clipboardBridge: any ScreenshotClipboardWriting,
        pinner: (any ScreenshotPinning)? = nil,
        scrollingCaptureController: (any ScrollingCaptureControlling)? = nil,
        frontmostProvider: any FrontmostProcessProviding = SystemFrontmostProcessProvider(),
        pasteSender: any PasteCommandDispatching = PasteCommandService(),
        presenter: any ScreenshotWorkbenchPresenting,
        hudPresenter: any InlinePolishHUDPresenting,
        configProvider: @escaping () -> UserDefaultsConfig = { UserDefaultsConfig() },
        updateConfig: @escaping (inout UserDefaultsConfig) -> Void = { _ in },
        openSettingsHandler: @escaping () -> Void
    ) {
        self.screenshotService = screenshotService
        self.screenRecordingPermissionService = screenRecordingPermissionService
        self.accessibilityPermissionService = accessibilityPermissionService
        self.ocrService = ocrService
        self.barcodeService = barcodeService
        self.translationService = translationService
        self.credentialStore = credentialStore
        self.consentPrompter = consentPrompter
        self.clipboardBridge = clipboardBridge
        self.pinner = pinner
        self.scrollingCaptureController = scrollingCaptureController
        self.frontmostProvider = frontmostProvider
        self.pasteSender = pasteSender
        self.presenter = presenter
        self.hudPresenter = hudPresenter
        self.configProvider = configProvider
        self.updateConfig = updateConfig
        self.openSettingsHandler = openSettingsHandler
    }

    func triggerWorkbenchFromShortcut() {
        trigger(mode: .workbench)
    }

    func triggerDirectOCRFromShortcut() {
        trigger(mode: .directOCR)
    }

    func triggerDirectTranslateFromShortcut() {
        trigger(mode: .directTranslate)
    }

    func triggerDirectScrollingFromShortcut() {
        trigger(mode: .directScrolling)
    }

    @discardableResult
    func runForTesting(mode: ScreenshotLaunchMode) async -> ScreenshotCoordinatorOutcome {
        let outcome = await performCaptureFlow(mode: mode)
        lastOutcome = outcome
        return outcome
    }

    private func trigger(mode: ScreenshotLaunchMode) {
        guard activeCaptureTask == nil else {
            lastOutcome = .skippedAlreadyCapturing
            return
        }
        activeCaptureTask = Task { [weak self] in
            guard let self else { return .cancelled }
            let outcome = await self.performCaptureFlow(mode: mode)
            self.lastOutcome = outcome
            self.activeCaptureTask = nil
            return outcome
        }
    }

    private func performCaptureFlow(mode: ScreenshotLaunchMode) async -> ScreenshotCoordinatorOutcome {
        guard screenRecordingPermissionService.hasScreenRecordingPermission else {
            _ = screenRecordingPermissionService.requestPermission()
            let permissionService = screenRecordingPermissionService
            hudPresenter.showWarning(
                message: L10n.string("screenshot.hud.permission-required"),
                actionTitle: L10n.string("Open System Settings"),
                onAction: {
                    permissionService.openSystemSettings()
                }
            )
            logger.info("Screenshot skipped because Screen Recording permission is missing")
            return .skippedPermissionRequired
        }

        let originPID = frontmostProvider.frontmostProcessIdentifier()
        scrollingCaptureController?.cancelActiveSession()
        presenter.dismiss()

        let captureResult: InteractiveScreenshotResult
        do {
            captureResult = try await screenshotService.captureInteractiveSelection()
        } catch {
            let message = L10n.string("screenshot.hud.capture-failed")
            hudPresenter.showFailed(message: message)
            return .failed(message)
        }

        switch captureResult {
        case .cancelled:
            return .cancelled
        case .captured(let payload):
            if mode == .directScrolling, let scrollingCaptureController {
                guard let stitchedPayload = await scrollingCaptureController.runSession(
                    initialPayload: payload,
                    originProcessID: originPID
                ) else {
                    return .cancelled
                }
                presentWorkbench(payload: stitchedPayload, originPID: originPID, mode: .workbench, allowFurtherScrolling: false)
                return .presented(.directScrolling)
            }

            presentWorkbench(
                payload: payload,
                originPID: originPID,
                mode: mode,
                allowFurtherScrolling: scrollingCaptureController != nil
            )
            return .presented(mode)
        }
    }

    private func presentWorkbench(
        payload: ScreenshotCapturePayload,
        originPID: pid_t?,
        mode: ScreenshotLaunchMode,
        allowFurtherScrolling: Bool
    ) {
        let scrollHandler: (() -> Void)? = allowFurtherScrolling ? { [weak self] in
            self?.beginScrollingFromWorkbench(initialPayload: payload, originPID: originPID)
        } : nil

        let viewModel = ScreenshotWorkbenchViewModel(
            payload: payload,
            originProcessID: originPID,
            launchMode: mode,
            ocrService: ocrService,
            barcodeService: barcodeService,
            translationService: translationService,
            credentialStore: credentialStore,
            consentPrompter: consentPrompter,
            clipboardBridge: clipboardBridge,
            pinner: pinner,
            accessibilityPermissionService: accessibilityPermissionService,
            frontmostProvider: frontmostProvider,
            pasteSender: pasteSender,
            hudPresenter: hudPresenter,
            configProvider: configProvider,
            updateConfig: updateConfig,
            openSettingsHandler: openSettingsHandler,
            scrollingCaptureHandler: scrollHandler,
            dismissHandler: { [weak self] in
                self?.presenter.dismiss()
            }
        )
        lastPresentedViewModel = viewModel
        presenter.present(viewModel: viewModel)
    }

    private func beginScrollingFromWorkbench(
        initialPayload: ScreenshotCapturePayload,
        originPID: pid_t?
    ) {
        guard let scrollingCaptureController, activeCaptureTask == nil else {
            return
        }
        presenter.dismiss()
        activeCaptureTask = Task { [weak self] in
            guard let self else { return .cancelled }
            defer { self.activeCaptureTask = nil }
            if let stitchedPayload = await scrollingCaptureController.runSession(
                initialPayload: initialPayload,
                originProcessID: originPID
            ) {
                self.presentWorkbench(
                    payload: stitchedPayload,
                    originPID: originPID,
                    mode: .workbench,
                    allowFurtherScrolling: false
                )
                return .presented(.directScrolling)
            } else {
                // Restore the original single-frame workbench if the user cancelled scrolling capture.
                self.presentWorkbench(
                    payload: initialPayload,
                    originPID: originPID,
                    mode: .workbench,
                    allowFurtherScrolling: true
                )
                return .cancelled
            }
        }
    }
}
