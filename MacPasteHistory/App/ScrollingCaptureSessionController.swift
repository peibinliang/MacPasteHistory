import AppKit
import Carbon
import CoreGraphics
import Foundation
import SwiftUI

@MainActor
protocol ScrollingCaptureControlling: AnyObject {
    func runSession(
        initialPayload: ScreenshotCapturePayload,
        originProcessID: pid_t?
    ) async -> ScreenshotCapturePayload?
    func cancelActiveSession()
}

@MainActor
final class ScrollingCaptureSessionController: ScrollingCaptureControlling {
    private static let borderOutset: CGFloat = 4
    private static let hudWidth: CGFloat = 200
    private static let hudHeight: CGFloat = 336
    private static let sampleThrottleInterval: Duration = .milliseconds(90)
    private static let settleCaptureDelay: Duration = .milliseconds(185)

    private let logger = Logger(category: "ScrollingCaptureSessionController")
    private let regionCaptureService: any ScreenRegionCapturing
    private let frontmostProvider: any FrontmostProcessProviding

    private var viewportPanel: ClickThroughOverlayPanel?
    private var hudPanel: NonActivatingControlPanel?
    private var globalScrollMonitor: Any?
    private var globalKeyMonitor: Any?
    private var localKeyMonitor: Any?
    private var trailingCaptureTask: Task<Void, Never>?
    private var activeContinuation: CheckedContinuation<ScreenshotCapturePayload?, Never>?
    private var stitcher: ScrollingImageStitcher?
    private var sessionModel: ScrollingCaptureSessionModel?
    private var activeRegion: LocatedScreenRegion?
    private var backingScale: CGFloat = 2.0
    private var isSamplingFrame = false
    private var lastSampleTimestamp: ContinuousClock.Instant?

    init(
        regionCaptureService: any ScreenRegionCapturing = SystemScreenRegionCaptureService(),
        frontmostProvider: any FrontmostProcessProviding = SystemFrontmostProcessProvider()
    ) {
        self.regionCaptureService = regionCaptureService
        self.frontmostProvider = frontmostProvider
    }

    func runSession(
        initialPayload: ScreenshotCapturePayload,
        originProcessID: pid_t?
    ) async -> ScreenshotCapturePayload? {
        cancelActiveSession()

        guard let initialCGImage = initialPayload.makeCGImage() else {
            return nil
        }

        let candidateScreens = Self.orderedCandidateScreens(for: initialPayload.selectionHint)
        guard let resolved = await locateAcrossCandidateScreens(
            candidateScreens: candidateScreens,
            initialCGImage: initialCGImage,
            initialPayload: initialPayload
        ) else {
            return nil
        }
        let screen = resolved.screen
        let locatedRegion = resolved.region
        let scale = resolved.scale
        backingScale = scale

        let newStitcher = ScrollingImageStitcher()
        let model = ScrollingCaptureSessionModel()

        if locatedRegion.didMatchExactPixels {
            _ = newStitcher.appendFrame(initialCGImage)
            model.previewImage = newStitcher.buildPreviewNSImage(pointScale: scale)
        } else if let freshFirst = try? await regionCaptureService.captureRegion(
            locatedRegion,
            excludingWindowIDs: []
        ) {
            _ = newStitcher.appendFrame(freshFirst)
            model.previewImage = newStitcher.buildPreviewNSImage(pointScale: scale)
        } else {
            _ = newStitcher.appendFrame(initialCGImage)
            model.previewImage = newStitcher.buildPreviewNSImage(pointScale: scale)
        }

        self.stitcher = newStitcher
        self.sessionModel = model
        self.activeRegion = locatedRegion

        presentOverlayAndHUD(for: locatedRegion, screen: screen, model: model)
        if let originProcessID {
            frontmostProvider.reactivateProcess(originProcessID)
        }
        installEventMonitors()

        return await withCheckedContinuation { continuation in
            self.activeContinuation = continuation
        }
    }

    func cancelActiveSession() {
        resolveSession(with: nil)
    }

    private func finishActiveSession() {
        guard let currentStitcher = stitcher,
              let stitchedCGImage = currentStitcher.buildStitchedCGImage() else {
            resolveSession(with: nil)
            return
        }

        let scale = max(1.0, backingScale)
        let pointSize = CGSize(
            width: max(1, CGFloat(stitchedCGImage.width) / scale),
            height: max(1, CGFloat(stitchedCGImage.height) / scale)
        )
        let bitmap = NSBitmapImageRep(cgImage: stitchedCGImage)
        bitmap.size = pointSize
        guard let pngData = bitmap.representation(using: .png, properties: [:]) else {
            resolveSession(with: nil)
            return
        }

        let finalPayload = ScreenshotCapturePayload(
            pngData: pngData,
            pixelWidth: stitchedCGImage.width,
            pixelHeight: stitchedCGImage.height,
            pointSize: pointSize
        )
        logger.info(
            "Scrolling screenshot finished, frames: \(currentStitcher.acceptedFrameCount), height: \(stitchedCGImage.height)"
        )
        resolveSession(with: finalPayload)
    }

    private func resolveSession(with payload: ScreenshotCapturePayload?) {
        trailingCaptureTask?.cancel()
        trailingCaptureTask = nil
        removeEventMonitors()

        if let vp = viewportPanel {
            vp.orderOut(nil)
            vp.close()
            viewportPanel = nil
        }
        if let hp = hudPanel {
            hp.orderOut(nil)
            hp.close()
            hudPanel = nil
        }

        stitcher = nil
        sessionModel = nil
        activeRegion = nil
        isSamplingFrame = false
        lastSampleTimestamp = nil

        if let continuation = activeContinuation {
            activeContinuation = nil
            continuation.resume(returning: payload)
        }
    }

    private func presentOverlayAndHUD(
        for region: LocatedScreenRegion,
        screen: NSScreen,
        model: ScrollingCaptureSessionModel
    ) {
        let borderFrame = region.appKitScreenRect.insetBy(
            dx: -Self.borderOutset,
            dy: -Self.borderOutset
        )
        let overlay = ClickThroughOverlayPanel(contentRect: borderFrame)
        overlay.contentView = NSHostingView(
            rootView: ScrollingViewportBorderView(insetPadding: 0)
        )
        overlay.setFrame(borderFrame, display: true)
        overlay.orderFrontRegardless()
        viewportPanel = overlay

        let hudFrame = Self.computeHUDFrame(
            viewportRect: region.appKitScreenRect,
            visibleScreenFrame: screen.visibleFrame
        )
        let controlPanel = NonActivatingControlPanel(contentRect: hudFrame)
        controlPanel.contentView = NSHostingView(
            rootView: ScrollingCaptureControlHUDView(
                model: model,
                onFinish: { [weak self] in self?.finishActiveSession() },
                onCancel: { [weak self] in self?.cancelActiveSession() }
            )
        )
        controlPanel.setFrame(hudFrame, display: true)
        controlPanel.orderFrontRegardless()
        hudPanel = controlPanel
    }

    private func installEventMonitors() {
        globalScrollMonitor = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleScrollActivity()
            }
        }

        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard Int(event.keyCode) == kVK_Escape else { return }
            Task { @MainActor [weak self] in
                self?.cancelActiveSession()
            }
        }

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if Int(event.keyCode) == kVK_Escape {
                self?.cancelActiveSession()
                return nil
            }
            return event
        }
    }

    private func removeEventMonitors() {
        if let globalScrollMonitor {
            NSEvent.removeMonitor(globalScrollMonitor)
            self.globalScrollMonitor = nil
        }
        if let globalKeyMonitor {
            NSEvent.removeMonitor(globalKeyMonitor)
            self.globalKeyMonitor = nil
        }
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
    }

    private func handleScrollActivity() {
        let now = ContinuousClock.now
        if let last = lastSampleTimestamp, now - last >= Self.sampleThrottleInterval {
            triggerSingleSample()
        } else if lastSampleTimestamp == nil {
            triggerSingleSample()
        }

        trailingCaptureTask?.cancel()
        trailingCaptureTask = Task { [weak self] in
            do {
                try await Task.sleep(for: Self.settleCaptureDelay)
            } catch {
                return
            }
            self?.triggerSingleSample()
        }
    }

    private func triggerSingleSample() {
        guard isSamplingFrame == false,
              let region = activeRegion else {
            return
        }
        isSamplingFrame = true
        lastSampleTimestamp = ContinuousClock.now
        let excludedIDs = currentOwnOverlayWindowIDs()

        Task { [weak self] in
            guard let self else { return }
            defer { self.isSamplingFrame = false }
            guard let frame = try? await self.regionCaptureService.captureRegion(
                region,
                excludingWindowIDs: excludedIDs
            ),
                  let activeStitcher = self.stitcher,
                  let model = self.sessionModel else {
                return
            }

            let stepOutcome = activeStitcher.appendFrame(frame)
            switch stepOutcome {
            case .unchanged, .initialized:
                break
            case let .appended(_, totalPixelHeight):
                model.status = .stitching(
                    frames: activeStitcher.acceptedFrameCount,
                    pixelHeight: totalPixelHeight
                )
                model.previewImage = activeStitcher.buildPreviewNSImage(pointScale: self.backingScale)
            case .overlapLost:
                model.status = .overlapWarning
            case let .reachedMaxHeight(totalPixelHeight):
                model.status = .reachedMaxLimit(pixelHeight: totalPixelHeight)
                model.previewImage = activeStitcher.buildPreviewNSImage(pointScale: self.backingScale)
            }
        }
    }

    private func currentOwnOverlayWindowIDs() -> Set<CGWindowID> {
        var ids = Set<CGWindowID>()
        if let vpNumber = viewportPanel?.windowNumber, vpNumber > 0 {
            ids.insert(CGWindowID(vpNumber))
        }
        if let hpNumber = hudPanel?.windowNumber, hpNumber > 0 {
            ids.insert(CGWindowID(hpNumber))
        }
        return ids
    }

    private static func computeHUDFrame(viewportRect: CGRect, visibleScreenFrame: CGRect) -> NSRect {
        let spacing: CGFloat = 14
        var x = viewportRect.maxX + spacing
        if x + hudWidth > visibleScreenFrame.maxX - 8 {
            x = viewportRect.minX - hudWidth - spacing
        }
        if x < visibleScreenFrame.minX + 8 {
            x = max(visibleScreenFrame.minX + 8, visibleScreenFrame.maxX - hudWidth - 12)
        }
        let idealY = viewportRect.maxY - hudHeight
        let clampedY = min(
            max(idealY, visibleScreenFrame.minY + 12),
            max(visibleScreenFrame.minY + 12, visibleScreenFrame.maxY - hudHeight - 12)
        )
        return NSRect(x: x, y: clampedY, width: hudWidth, height: hudHeight)
    }

    private func locateAcrossCandidateScreens(
        candidateScreens: [NSScreen],
        initialCGImage: CGImage,
        initialPayload: ScreenshotCapturePayload
    ) async -> (screen: NSScreen, region: LocatedScreenRegion, scale: CGFloat)? {
        var firstFallback: (screen: NSScreen, region: LocatedScreenRegion, scale: CGFloat)?
        let hint = initialPayload.selectionHint

        for candidateScreen in candidateScreens {
            guard let displayID = Self.displayID(for: candidateScreen) else {
                continue
            }
            let backingScaleFactor = max(1.0, candidateScreen.backingScaleFactor)
            do {
                let fullDisplayImage = try await regionCaptureService.captureFullDisplay(
                    displayID: displayID,
                    backingScaleFactor: backingScaleFactor,
                    excludingWindowIDs: []
                )
                let located = ScrollingRegionLocator.locateRegion(
                    templateCGImage: initialCGImage,
                    templatePointSize: initialPayload.pointSize,
                    in: fullDisplayImage,
                    displayID: displayID,
                    screenFrame: candidateScreen.frame,
                    selectionHint: hint
                )
                let effectiveScale = candidateScreen.frame.width > 0
                    ? max(1.0, CGFloat(fullDisplayImage.width) / candidateScreen.frame.width)
                    : backingScaleFactor
                let hasDirectDragMatch = hint?.dragAppKitRect != nil
                    && (hint?.displayID == nil || hint?.displayID == displayID)
                    && (hint?.dragAppKitRect?.intersects(candidateScreen.frame) == true)
                if located.didMatchExactPixels || hasDirectDragMatch {
                    return (candidateScreen, located, effectiveScale)
                }
                if firstFallback == nil {
                    firstFallback = (candidateScreen, located, effectiveScale)
                }
            } catch {
                logger.error("Failed to capture display \(displayID) for scrolling region location")
            }
        }
        return firstFallback
    }

    private static func orderedCandidateScreens(for hint: ScreenshotSelectionHint?) -> [NSScreen] {
        var ordered: [NSScreen] = []
        var seenDisplayIDs = Set<CGDirectDisplayID>()
        let allScreens = NSScreen.screens

        func appendIfNeeded(_ screen: NSScreen?) {
            guard let screen, let id = displayID(for: screen) else { return }
            if seenDisplayIDs.insert(id).inserted {
                ordered.append(screen)
            }
        }

        if let hintedID = hint?.displayID {
            appendIfNeeded(allScreens.first { displayID(for: $0) == hintedID })
        }
        if let releasePoint = hint?.releaseAppKitPoint {
            appendIfNeeded(allScreens.first { $0.frame.contains(releasePoint) })
        }
        appendIfNeeded(activeScreen())
        for screen in allScreens {
            appendIfNeeded(screen)
        }
        return ordered
    }

    private static func activeScreen() -> NSScreen? {
        let mouseLocation = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouseLocation) } ?? NSScreen.main
    }

    private static func displayID(for screen: NSScreen) -> CGDirectDisplayID? {
        screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }
}

private final class ClickThroughOverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
    }
}

private final class NonActivatingControlPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
    }
}
