import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit

enum ScreenRegionCaptureError: Error, Equatable, Sendable {
    case displayNotFound
    case captureFailed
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
}

struct SystemScreenRegionCaptureService: ScreenRegionCapturing {
    func captureFullDisplay(
        displayID: CGDirectDisplayID,
        backingScaleFactor: CGFloat,
        excludingWindowIDs: Set<CGWindowID>
    ) async throws -> CGImage {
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
        let filter = SCContentFilter(display: scDisplay, excludingWindows: excludedWindows)

        let scale = max(1.0, backingScaleFactor)
        let streamConfig = SCStreamConfiguration()
        streamConfig.width = max(64, Int((CGFloat(scDisplay.width) * scale).rounded()))
        streamConfig.height = max(64, Int((CGFloat(scDisplay.height) * scale).rounded()))
        streamConfig.showsCursor = false
        streamConfig.scalesToFit = false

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
        let shareable = try await SCShareableContent.excludingDesktopWindows(
            false,
            onScreenWindowsOnly: true
        )
        guard let scDisplay = shareable.displays.first(where: { $0.displayID == region.displayID }) else {
            throw ScreenRegionCaptureError.displayNotFound
        }

        let ownPID = ProcessInfo.processInfo.processIdentifier
        let excludedWindows = shareable.windows.filter { window in
            excludingWindowIDs.contains(window.windowID)
                || window.owningApplication?.processID == ownPID
        }
        let filter = SCContentFilter(display: scDisplay, excludingWindows: excludedWindows)

        let streamConfig = SCStreamConfiguration()
        streamConfig.sourceRect = region.displayLocalTopLeftRect
        streamConfig.width = max(32, region.pixelWidth)
        streamConfig.height = max(32, region.pixelHeight)
        streamConfig.showsCursor = false
        streamConfig.scalesToFit = false

        do {
            return try await SCScreenshotManager.captureImage(
                contentFilter: filter,
                configuration: streamConfig
            )
        } catch {
            throw ScreenRegionCaptureError.captureFailed
        }
    }
}
