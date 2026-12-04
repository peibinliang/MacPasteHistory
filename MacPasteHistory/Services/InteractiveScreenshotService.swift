import AppKit
import CoreGraphics
import Foundation
import ImageIO

struct ScreenshotCapturePayload: Equatable, Sendable {
    let pngData: Data
    let pixelWidth: Int
    let pixelHeight: Int
    let pointSize: CGSize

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

        let exitStatus = try await runner.runInteractiveCapture(outputURL: outputURL)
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
              let payload = Self.decodePayload(from: data) else {
            logger.error("Captured screenshot file could not be decoded")
            throw InteractiveScreenshotError.invalidImageData
        }

        logger.info(
            "Interactive screenshot captured, width: \(payload.pixelWidth), height: \(payload.pixelHeight)"
        )
        return .captured(payload)
    }

    static func decodePayload(from pngData: Data) -> ScreenshotCapturePayload? {
        guard let source = CGImageSourceCreateWithData(pngData as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil),
              cgImage.width > 0,
              cgImage.height > 0 else {
            return nil
        }

        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let dpiWidth = (properties?[kCGImagePropertyDPIWidth] as? Double) ?? 72.0
        let scale = dpiWidth >= 140.0 ? (dpiWidth / 72.0) : 1.0
        let pointSize = CGSize(
            width: max(1, CGFloat(Double(cgImage.width) / scale)),
            height: max(1, CGFloat(Double(cgImage.height) / scale))
        )

        return ScreenshotCapturePayload(
            pngData: pngData,
            pixelWidth: cgImage.width,
            pixelHeight: cgImage.height,
            pointSize: pointSize
        )
    }
}

struct SystemScreenCaptureProcessRunner: ScreenCaptureProcessRunning {
    private static let executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")

    func runInteractiveCapture(outputURL: URL) async throws -> Int32 {
        let process = Process()
        process.executableURL = Self.executableURL
        process.arguments = ["-i", "-x", outputURL.path]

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
