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

        // Privacy: skip if recording is paused
        guard privacyService.recordingPaused == false else {
            return
        }

        // Privacy: snapshot once and apply the matching application rule before reading payloads.
        let captureContext = ClipboardCaptureContext(
            sourceApplication: sourceApplicationProvider.currentSourceApplication(),
            capturedAt: Date()
        )
        if privacyService.applicationAction(for: captureContext.sourceApplication.bundleID) == .dontRecord {
            logger.info(
                "Skipped clipboard change by application rule: "
                    + (captureContext.sourceApplication.bundleID ?? "unknown")
            )
            return
        }

        if recordingSettings.shouldRecordImage, let image = reader.readImage() {
            saveImage(image, context: captureContext)
            return
        }

        guard recordingSettings.shouldRecordText else {
            return
        }
        guard let text = reader.readPlainText() else {
            return
        }

        // Privacy: skip if sensitive content detected
        if privacyService.isSensitiveContent(text) {
            logger.info("Skipped sensitive clipboard content")
            return
        }

        saveText(text, context: captureContext)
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

    @objc private func handleTimer() {
        pollOnce()
    }
}

extension Notification.Name {
    static let clipboardHistoryDidChange = Notification.Name("clipboardHistoryDidChange")
}
