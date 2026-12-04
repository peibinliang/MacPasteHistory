import AppKit
import CoreGraphics
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import ScreenCaptureKit
import VideoToolbox

enum ScreenRegionCaptureError: Error, Equatable, Sendable {
    case displayNotFound
    case captureFailed
}

protocol ScrollingFrameStreamSession: Sendable {
    func stop() async
}

protocol ScreenRegionCapturing: Sendable {
    func captureFullDisplay(
        displayID: CGDirectDisplayID,
        backingScaleFactor: CGFloat,
        excludingWindowIDs: Set<CGWindowID>
    ) async throws -> CGImage

    func captureRegion(
        _ region: LocatedScreenRegion,
        excludingWindowIDs: Set<CGWindowID>
    ) async throws -> CGImage

    func startRegionStream(
        _ region: LocatedScreenRegion,
        excludingWindowIDs: Set<CGWindowID>,
        onFrame: @escaping @Sendable (CGImage) -> Void
    ) async throws -> any ScrollingFrameStreamSession
}

extension ScreenRegionCapturing {
    func startRegionStream(
        _ region: LocatedScreenRegion,
        excludingWindowIDs: Set<CGWindowID>,
        onFrame: @escaping @Sendable (CGImage) -> Void
    ) async throws -> any ScrollingFrameStreamSession {
        throw ScreenRegionCaptureError.captureFailed
    }
}

struct SystemScreenRegionCaptureService: ScreenRegionCapturing {
    func captureFullDisplay(
        displayID: CGDirectDisplayID,
        backingScaleFactor: CGFloat,
        excludingWindowIDs: Set<CGWindowID>
    ) async throws -> CGImage {
        let filter = try await makeDisplayFilter(
            displayID: displayID,
            excludingWindowIDs: excludingWindowIDs
        )
        let pixelScale = filter.pointPixelScale > 0
            ? CGFloat(filter.pointPixelScale)
            : max(1.0, backingScaleFactor)
        let logicalWidth = filter.contentRect.width > 0 ? filter.contentRect.width : 1_440
        let logicalHeight = filter.contentRect.height > 0 ? filter.contentRect.height : 900

        let streamConfig = SCStreamConfiguration()
        streamConfig.width = max(64, Int((logicalWidth * pixelScale).rounded()))
        streamConfig.height = max(64, Int((logicalHeight * pixelScale).rounded()))
        streamConfig.captureResolution = .best
        streamConfig.showsCursor = false
        streamConfig.scalesToFit = true

        do {
            return try await SCScreenshotManager.captureImage(
                contentFilter: filter,
                configuration: streamConfig
            )
        } catch {
            throw ScreenRegionCaptureError.captureFailed
        }
    }

    func captureRegion(
        _ region: LocatedScreenRegion,
        excludingWindowIDs: Set<CGWindowID>
    ) async throws -> CGImage {
        let filter = try await makeDisplayFilter(
            displayID: region.displayID,
            excludingWindowIDs: excludingWindowIDs
        )
        let streamConfig = makeRegionStreamConfiguration(for: region)

        do {
            return try await SCScreenshotManager.captureImage(
                contentFilter: filter,
                configuration: streamConfig
            )
        } catch {
            throw ScreenRegionCaptureError.captureFailed
        }
    }

    func startRegionStream(
        _ region: LocatedScreenRegion,
        excludingWindowIDs: Set<CGWindowID>,
        onFrame: @escaping @Sendable (CGImage) -> Void
    ) async throws -> any ScrollingFrameStreamSession {
        let filter = try await makeDisplayFilter(
            displayID: region.displayID,
            excludingWindowIDs: excludingWindowIDs
        )
        let streamConfig = makeRegionStreamConfiguration(for: region)
        streamConfig.pixelFormat = kCVPixelFormatType_32BGRA
        streamConfig.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        streamConfig.queueDepth = 8

        let sampleQueue = DispatchQueue(
            label: "com.peibin.MacPasteHistory.ScrollingRegionStream",
            qos: .userInteractive
        )
        let bridge = RegionStreamOutputBridge(onFrame: onFrame)
        let stream = SCStream(filter: filter, configuration: streamConfig, delegate: bridge)

        do {
            try stream.addStreamOutput(bridge, type: .screen, sampleHandlerQueue: sampleQueue)
            try await stream.startCapture()
            return ActiveRegionStreamSession(stream: stream, outputBridge: bridge)
        } catch {
            throw ScreenRegionCaptureError.captureFailed
        }
    }

    private func makeDisplayFilter(
        displayID: CGDirectDisplayID,
        excludingWindowIDs: Set<CGWindowID>
    ) async throws -> SCContentFilter {
        let shareable = try await SCShareableContent.excludingDesktopWindows(
            false,
            onScreenWindowsOnly: true
        )
        guard let scDisplay = shareable.displays.first(where: { $0.displayID == displayID }) else {
            throw ScreenRegionCaptureError.displayNotFound
        }

        let ownPID = ProcessInfo.processInfo.processIdentifier
        let excludedWindows = shareable.windows.filter { window in
            excludingWindowIDs.contains(window.windowID)
                || window.owningApplication?.processID == ownPID
        }
        return SCContentFilter(display: scDisplay, excludingWindows: excludedWindows)
    }

    private func makeRegionStreamConfiguration(for region: LocatedScreenRegion) -> SCStreamConfiguration {
        let streamConfig = SCStreamConfiguration()
        streamConfig.sourceRect = region.displayLocalTopLeftRect
        streamConfig.width = max(32, region.pixelWidth)
        streamConfig.height = max(32, region.pixelHeight)
        streamConfig.captureResolution = .best
        streamConfig.showsCursor = false
        streamConfig.scalesToFit = true
        return streamConfig
    }
}

private final class ActiveRegionStreamSession: ScrollingFrameStreamSession, @unchecked Sendable {
    private let lock = NSLock()
    private var stream: SCStream?
    private var outputBridge: RegionStreamOutputBridge?

    init(stream: SCStream, outputBridge: RegionStreamOutputBridge) {
        self.stream = stream
        self.outputBridge = outputBridge
    }

    func stop() async {
        let activeStream: SCStream? = lock.withLock {
            let current = stream
            stream = nil
            outputBridge = nil
            return current
        }
        guard let activeStream else { return }
        try? await activeStream.stopCapture()
    }
}

private final class RegionStreamOutputBridge: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let onFrame: @Sendable (CGImage) -> Void
    private let fallbackCIContext = CIContext(options: [.cacheIntermediates: false])

    init(onFrame: @escaping @Sendable (CGImage) -> Void) {
        self.onFrame = onFrame
    }

    func stream(
        _ stream: SCStream,
        didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
        of outputType: SCStreamOutputType
    ) {
        guard outputType == .screen,
              CMSampleBufferIsValid(sampleBuffer),
              let attachmentsArray = CMSampleBufferGetSampleAttachmentsArray(
                  sampleBuffer,
                  createIfNecessary: false
              ) as? [[SCStreamFrameInfo: Any]],
              let attachments = attachmentsArray.first,
              let rawStatus = attachments[.status] as? Int,
              let status = SCFrameStatus(rawValue: rawStatus),
              status == .complete,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            return
        }

        var fastImage: CGImage?
        let vtStatus = VTCreateCGImageFromCVPixelBuffer(pixelBuffer, options: nil, imageOut: &fastImage)
        if vtStatus == noErr, let fastImage {
            onFrame(fastImage)
            return
        }

        let bounds = CGRect(
            x: 0,
            y: 0,
            width: CVPixelBufferGetWidth(pixelBuffer),
            height: CVPixelBufferGetHeight(pixelBuffer)
        )
        if let fallbackImage = fallbackCIContext.createCGImage(CIImage(cvPixelBuffer: pixelBuffer), from: bounds) {
            onFrame(fallbackImage)
        }
    }
}
