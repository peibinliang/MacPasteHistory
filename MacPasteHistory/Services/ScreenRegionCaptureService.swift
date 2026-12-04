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

        let pixelScale = filter.pointPixelScale > 0
            ? CGFloat(filter.pointPixelScale)
            : max(1.0, backingScaleFactor)
        let logicalWidth = filter.contentRect.width > 0
            ? filter.contentRect.width
            : CGFloat(scDisplay.width)
        let logicalHeight = filter.contentRect.height > 0
            ? filter.contentRect.height
            : CGFloat(scDisplay.height)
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
}
