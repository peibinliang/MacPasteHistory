import AppKit
import Foundation

final class ClipboardMonitor: NSObject {
    private let pasteboard: PasteboardProviding
    private let reader: ClipboardReader
    private let repository: ClipboardHistoryRepository
    private let imageStorageService: ImageStorageService
    private let sourceApplicationProvider: SourceApplicationProviding
    private let restorationState: ClipboardRestorationState
    private let recordingSettings: RecordingSettingsProviding
    private var privacyService: PrivacyService
    private let capturePolicy: CapturePolicy
    private let logger: Logger
    private let contentClassifier: ContentClassifier
    private var lastChangeCount: Int
    private var timer: Timer?

    init(
        pasteboard: PasteboardProviding = NSPasteboard.general,
        reader: ClipboardReader? = nil,
        repository: ClipboardHistoryRepository,
        imageStorageService: ImageStorageService,
        sourceApplicationProvider: SourceApplicationProviding = SourceApplicationProvider(),
        restorationState: ClipboardRestorationState,
        recordingSettings: RecordingSettingsProviding = DefaultRecordingSettingsProvider(),
        privacyService: PrivacyService = PrivacyService(),
        capturePolicy: CapturePolicy = CapturePolicy(),
        logger: Logger = Logger(category: "ClipboardMonitor"),
        contentClassifier: ContentClassifier = ContentClassifier()
    ) {
        self.pasteboard = pasteboard
        self.reader = reader ?? ClipboardReader(pasteboard: pasteboard)
        self.repository = repository
        self.imageStorageService = imageStorageService
        self.sourceApplicationProvider = sourceApplicationProvider
        self.restorationState = restorationState
        self.recordingSettings = recordingSettings
        self.privacyService = privacyService
        self.capturePolicy = capturePolicy
        self.logger = logger
        self.contentClassifier = contentClassifier
        self.lastChangeCount = pasteboard.changeCount
        super.init()
    }

    func start() {
        guard timer == nil else {
            return
        }
        timer = Timer.scheduledTimer(
            timeInterval: DefaultSettings.clipboardPollingInterval,
            target: self,
            selector: #selector(handleTimer),
            userInfo: nil,
            repeats: true
        )
        if let timer {
            RunLoop.main.add(timer, forMode: .common)
        }
        logger.info("Clipboard monitor started")
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        logger.info("Clipboard monitor stopped")
    }

    func pollOnce() {
        guard pasteboard.changeCount != lastChangeCount else {
            return
        }
        lastChangeCount = pasteboard.changeCount

        guard restorationState.consumeShouldSkipNextChange() == false else {
            logger.info("Skipped internally restored clipboard change")
            return
        }

        let recordingDecision = capturePolicy.decide(
            isRecordingPaused: privacyService.recordingPaused,
            applicationAction: .record,
            normalizedBundleID: nil,
            sensitiveContentEvaluation: { false },
            isNormalCaptureEnabled: true
        )
        guard recordingDecision == .allow else {
            logRejection(recordingDecision)
            return
        }

        // Privacy: snapshot once and apply the matching application rule before reading payloads.
        let captureContext = ClipboardCaptureContext(
            sourceApplication: sourceApplicationProvider.currentSourceApplication(),
            capturedAt: Date()
        )
        let applicationAction = privacyService.applicationAction(
            for: captureContext.sourceApplication.bundleID
        )
        var candidate: ClipboardCaptureCandidate?
        let captureDecision = capturePolicy.decide(
            isRecordingPaused: false,
            applicationAction: applicationAction,
            normalizedBundleID: captureContext.sourceApplication.bundleID,
            sensitiveContentEvaluation: {
                if recordingSettings.shouldRecordImage,
                   let image = reader.readImage() {
                    candidate = .image(image)
                    return false
                }

                guard recordingSettings.shouldRecordText,
                      let text = reader.readPlainText() else {
                    return false
                }
                candidate = .text(text)
                return privacyService.isSensitiveContent(text)
            },
            isNormalCaptureEnabled: recordingSettings.shouldRecordImage || recordingSettings.shouldRecordText
        )
        guard captureDecision == .allow else {
            logRejection(captureDecision)
            return
        }

        switch candidate {
        case let .image(image):
            saveImage(image, context: captureContext)
        case let .text(text):
            saveText(text, context: captureContext)
        case nil:
            break
        }
    }

    private func saveText(_ text: String, context: ClipboardCaptureContext) {
        do {
            _ = try repository.saveText(
                text,
                sourceApp: context.sourceApplication.name,
                sourceBundleID: context.sourceApplication.bundleID,
                detection: contentClassifier.classifyComplete(text),
                capturedAt: context.capturedAt
            )
            logger.info("Clipboard text saved, length: \(text.count)")
            NotificationCenter.default.post(name: .clipboardHistoryDidChange, object: nil)
        } catch {
            logger.error("Failed to save clipboard text: \(error.localizedDescription)")
        }
    }

    private func saveImage(_ image: ClipboardImageCandidate, context: ClipboardCaptureContext) {
        do {
            let storedImage = try imageStorageService.storeImage(image)
            _ = try repository.saveImage(
                storedImage,
                sourceApp: context.sourceApplication.name,
                sourceBundleID: context.sourceApplication.bundleID,
                capturedAt: context.capturedAt
            )
            logger.info("Clipboard image saved, bytes: \(storedImage.fileSize)")
            NotificationCenter.default.post(name: .clipboardHistoryDidChange, object: nil)
        } catch ImageStorageError.imageTooLarge {
            logger.info("Clipboard image skipped because it exceeds the configured size limit")
        } catch {
            logger.error("Failed to save clipboard image: \(error.localizedDescription)")
        }
    }

    private func logRejection(_ decision: CapturePolicyDecision) {
        guard case let .reject(reason) = decision else {
            return
        }

        switch reason {
        case .recordingPaused:
            logger.info("Capture policy rejected clipboard change: recording paused")
        case let .applicationRuleDontRecord(bundleID):
            logger.info("Capture policy rejected clipboard change: Don't Record rule for \(bundleID ?? "unknown")")
        case .sensitiveContent:
            logger.info("Capture policy rejected clipboard change: sensitive content")
        case .normalCaptureDisabled:
            logger.info("Capture policy rejected clipboard change: content type disabled")
        }
    }

    @objc private func handleTimer() {
        pollOnce()
    }
}

private enum ClipboardCaptureCandidate {
    case image(ClipboardImageCandidate)
    case text(String)
}

extension Notification.Name {
    static let clipboardHistoryDidChange = Notification.Name("clipboardHistoryDidChange")
}
