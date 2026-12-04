import AppKit
import CoreGraphics
import Foundation
import ImageIO

struct ScreenshotSelectionHint: Equatable, Sendable {
    let displayID: CGDirectDisplayID?
    /// AppKit global screen coordinates (bottom-left origin) captured from cursor press-to-release.
    let dragAppKitRect: CGRect?
    /// AppKit global cursor position when selection completed.
    let releaseAppKitPoint: CGPoint?
    let backingScaleFactor: CGFloat?

    init(
        displayID: CGDirectDisplayID? = nil,
        dragAppKitRect: CGRect? = nil,
        releaseAppKitPoint: CGPoint? = nil,
        backingScaleFactor: CGFloat? = nil
    ) {
        self.displayID = displayID
        self.dragAppKitRect = dragAppKitRect
        self.releaseAppKitPoint = releaseAppKitPoint
        self.backingScaleFactor = backingScaleFactor
    }
}

struct ScreenshotCapturePayload: Equatable, Sendable {
    let pngData: Data
    let pixelWidth: Int
    let pixelHeight: Int
    let pointSize: CGSize
    let selectionHint: ScreenshotSelectionHint?

    init(
        pngData: Data,
        pixelWidth: Int,
        pixelHeight: Int,
        pointSize: CGSize,
        selectionHint: ScreenshotSelectionHint? = nil
    ) {
        self.pngData = pngData
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.pointSize = pointSize
        self.selectionHint = selectionHint
    }

    func makeCGImage() -> CGImage? {
        guard let source = CGImageSourceCreateWithData(pngData as CFData, nil) else {
            return nil
        }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    func makeNSImage() -> NSImage? {
        guard let cgImage = makeCGImage() else {
            return nil
        }
        let targetSize = pointSize.width > 0 && pointSize.height > 0
            ? pointSize
            : NSSize(width: pixelWidth, height: pixelHeight)
        return NSImage(cgImage: cgImage, size: targetSize)
    }
}

enum InteractiveScreenshotResult: Equatable, Sendable {
    case captured(ScreenshotCapturePayload)
    case cancelled
}

enum InteractiveScreenshotError: Error, Equatable, Sendable {
    case temporaryDirectoryFailed
    case processLaunchFailed
    case processFailed(Int32)
    case invalidImageData
}

protocol ScreenCaptureProcessRunning: Sendable {
    func runInteractiveCapture(outputURL: URL) async throws -> Int32
}

protocol InteractiveScreenshotServing: Sendable {
    func captureInteractiveSelection() async throws -> InteractiveScreenshotResult
}

final class InteractiveScreenshotService: InteractiveScreenshotServing, @unchecked Sendable {
    private let logger = Logger(category: "InteractiveScreenshotService")
    private let runner: any ScreenCaptureProcessRunning
    private let fileManager: FileManager
    private let baseTemporaryDirectory: URL

    init(
        runner: any ScreenCaptureProcessRunning = SystemScreenCaptureProcessRunner(),
        fileManager: FileManager = .default,
        baseTemporaryDirectory: URL = FileManager.default.temporaryDirectory
    ) {
        self.runner = runner
        self.fileManager = fileManager
        self.baseTemporaryDirectory = baseTemporaryDirectory
    }

    func captureInteractiveSelection() async throws -> InteractiveScreenshotResult {
        let captureDirectory = baseTemporaryDirectory
            .appendingPathComponent("MacPasteHistory-Screenshots", isDirectory: true)
        do {
            try fileManager.createDirectory(
                at: captureDirectory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        } catch {
            logger.error("Failed to create temporary screenshot directory")
            throw InteractiveScreenshotError.temporaryDirectoryFailed
        }

        let outputURL = captureDirectory.appendingPathComponent("\(UUID().uuidString).png")
        defer {
            if fileManager.fileExists(atPath: outputURL.path) {
                try? fileManager.removeItem(at: outputURL)
            }
        }

        let monitor: InteractiveSelectionMonitor? = runner is SystemScreenCaptureProcessRunner
            ? await InteractiveSelectionMonitor.startOnMain()
            : nil
        let exitStatus: Int32
        do {
            exitStatus = try await runner.runInteractiveCapture(outputURL: outputURL)
        } catch {
            await monitor?.stop()
            throw error
        }
        let selectionHint = await monitor?.stopAndBuildHint()

        guard fileManager.fileExists(atPath: outputURL.path) else {
            if exitStatus == 0 || exitStatus == 1 {
                logger.info("Interactive screenshot cancelled by user")
                return .cancelled
            }
            logger.error("screencapture exited without file, status: \(exitStatus)")
            throw InteractiveScreenshotError.processFailed(exitStatus)
        }

        guard exitStatus == 0 else {
            logger.error("screencapture failed with status: \(exitStatus)")
            throw InteractiveScreenshotError.processFailed(exitStatus)
        }

        try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: outputURL.path)
        guard let data = try? Data(contentsOf: outputURL),
              data.isEmpty == false,
              let payload = Self.decodePayload(from: data, selectionHint: selectionHint) else {
            logger.error("Captured screenshot file could not be decoded")
            throw InteractiveScreenshotError.invalidImageData
        }

        logger.info(
            "Interactive screenshot captured, width: \(payload.pixelWidth), height: \(payload.pixelHeight)"
        )
        return .captured(payload)
    }

    static func decodePayload(
        from pngData: Data,
        selectionHint: ScreenshotSelectionHint? = nil
    ) -> ScreenshotCapturePayload? {
        guard let source = CGImageSourceCreateWithData(pngData as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil),
              cgImage.width > 0,
              cgImage.height > 0 else {
            return nil
        }

        let scale: Double
        if let backingScale = selectionHint?.backingScaleFactor, backingScale >= 1.0 {
            // 优先采用选区所在屏幕的真实 backingScaleFactor，避免外接高 PPI 1x 4K 显示器
            // 因 PNG 内嵌物理 DPI >= 140 被误判为 2x Retina 导致逻辑尺寸缩小一半。
            scale = Double(backingScale)
        } else {
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            let dpiWidth = (properties?[kCGImagePropertyDPIWidth] as? Double) ?? 72.0
            scale = dpiWidth >= 140.0 ? (dpiWidth / 72.0) : 1.0
        }
        let pointSize = CGSize(
            width: max(1, CGFloat(Double(cgImage.width) / scale)),
            height: max(1, CGFloat(Double(cgImage.height) / scale))
        )

        return ScreenshotCapturePayload(
            pngData: pngData,
            pixelWidth: cgImage.width,
            pixelHeight: cgImage.height,
            pointSize: pointSize,
            selectionHint: selectionHint
        )
    }
}

struct CursorSelectionSampler: Sendable {
    private static let minDragEdgePoints: CGFloat = 8

    private(set) var latestPoint: CGPoint?
    private var activePressStart: CGPoint?
    private var activePressCurrent: CGPoint?
    private var completedStart: CGPoint?
    private var completedEnd: CGPoint?

    mutating func recordSample(point: CGPoint, isPrimaryButtonPressed: Bool) {
        latestPoint = point
        if isPrimaryButtonPressed {
            if activePressStart == nil {
                activePressStart = point
            }
            activePressCurrent = point
        } else if let pressStart = activePressStart {
            completedStart = pressStart
            completedEnd = point
            activePressStart = nil
            activePressCurrent = nil
        }
    }

    func buildHint(
        screenResolver: (CGPoint) -> (displayID: CGDirectDisplayID?, backingScaleFactor: CGFloat?)
    ) -> ScreenshotSelectionHint? {
        let releasePoint = completedEnd ?? activePressCurrent ?? latestPoint
        guard let releasePoint else {
            return nil
        }
        let resolvedScreen = screenResolver(releasePoint)
        let startPoint = completedStart ?? activePressStart
        let endPoint = completedEnd ?? activePressCurrent
        var dragRect: CGRect?
        if let startPoint, let endPoint {
            let candidate = CGRect(
                x: min(startPoint.x, endPoint.x),
                y: min(startPoint.y, endPoint.y),
                width: abs(endPoint.x - startPoint.x),
                height: abs(endPoint.y - startPoint.y)
            )
            if candidate.width >= Self.minDragEdgePoints && candidate.height >= Self.minDragEdgePoints {
                dragRect = candidate
            }
        }
        return ScreenshotSelectionHint(
            displayID: resolvedScreen.displayID,
            dragAppKitRect: dragRect,
            releaseAppKitPoint: releasePoint,
            backingScaleFactor: resolvedScreen.backingScaleFactor
        )
    }
}

@MainActor
private final class InteractiveSelectionMonitor {
    private var sampler = CursorSelectionSampler()
    private var timer: DispatchSourceTimer?

    static func startOnMain() -> InteractiveSelectionMonitor {
        let monitor = InteractiveSelectionMonitor()
        monitor.start()
        return monitor
    }

    private func start() {
        sampleCurrentPointer()
        let sourceTimer = DispatchSource.makeTimerSource(queue: .main)
        sourceTimer.schedule(deadline: .now() + .milliseconds(8), repeating: .milliseconds(8))
        sourceTimer.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.sampleCurrentPointer()
            }
        }
        sourceTimer.resume()
        timer = sourceTimer
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }

    func stopAndBuildHint() -> ScreenshotSelectionHint? {
        sampleCurrentPointer()
        stop()
        return sampler.buildHint { point in
            let screen = NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
            let displayID = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
            return (displayID, screen?.backingScaleFactor)
        }
    }

    private func sampleCurrentPointer() {
        let isPressed = (NSEvent.pressedMouseButtons & 1) != 0
        sampler.recordSample(point: NSEvent.mouseLocation, isPrimaryButtonPressed: isPressed)
    }
}

struct SystemScreenCaptureProcessRunner: ScreenCaptureProcessRunning {
    private static let executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")

    func runInteractiveCapture(outputURL: URL) async throws -> Int32 {
        let process = Process()
        process.executableURL = Self.executableURL
        // -o 禁用窗口截取模式下的大尺寸半透明阴影边框，保证窗口截图尺寸与屏幕实际窗口区域严格一致。
        process.arguments = ["-i", "-o", "-x", outputURL.path]

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                process.terminationHandler = { terminatedProcess in
                    continuation.resume(returning: terminatedProcess.terminationStatus)
                }
                do {
                    try process.run()
                } catch {
                    process.terminationHandler = nil
                    continuation.resume(throwing: InteractiveScreenshotError.processLaunchFailed)
                }
            }
        } onCancel: {
            if process.isRunning {
                process.terminate()
            }
        }
    }
}
