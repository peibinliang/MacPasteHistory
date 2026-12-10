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

private struct StitchWorkerUpdate: Sendable {
    let outcome: ScrollingStitchStepOutcome
    let acceptedFrameCount: Int
    let totalPixelHeight: Int
    let previewCGImage: CGImage?
}

private actor ScrollingStitchSessionWorker {
    private static let previewThrottleInterval: Duration = .milliseconds(110)

    private let stitcher: ScrollingImageStitcher
    private var lastPreviewTimestamp: ContinuousClock.Instant?
    private var isClosed = false

    init(minimumImmediateCommitRatio: CGFloat = 0.12) {
        self.stitcher = ScrollingImageStitcher(
            minimumImmediateCommitRatio: minimumImmediateCommitRatio
        )
    }

    func seedInitialFrame(_ cgImage: CGImage) -> StitchWorkerUpdate {
        let outcome = stitcher.appendFrame(cgImage)
        let preview = stitcher.buildStitchedCGImage(maxPixelWidth: 360, maxPixelHeight: 8_192)
        lastPreviewTimestamp = ContinuousClock.now
        return StitchWorkerUpdate(
            outcome: outcome,
            acceptedFrameCount: stitcher.acceptedFrameCount,
            totalPixelHeight: stitcher.currentTotalPixelHeight,
            previewCGImage: preview
        )
    }

    func ingestStreamFrame(_ cgImage: CGImage) -> StitchWorkerUpdate? {
        guard !isClosed else { return nil }
        let outcome = stitcher.appendFrame(cgImage)
        switch outcome {
        case .unchanged:
            return nil
        case .initialized, .appended, .reachedMaxHeight:
            let now = ContinuousClock.now
            let shouldRefreshPreview: Bool
            if case .reachedMaxHeight = outcome {
                shouldRefreshPreview = true
            } else if let last = lastPreviewTimestamp {
                shouldRefreshPreview = (now - last) >= Self.previewThrottleInterval
            } else {
                shouldRefreshPreview = true
            }

            let preview: CGImage?
            if shouldRefreshPreview {
                preview = stitcher.buildStitchedCGImage(maxPixelWidth: 360, maxPixelHeight: 8_192)
                lastPreviewTimestamp = now
            } else {
                preview = nil
            }
            return StitchWorkerUpdate(
                outcome: outcome,
                acceptedFrameCount: stitcher.acceptedFrameCount,
                totalPixelHeight: stitcher.currentTotalPixelHeight,
                previewCGImage: preview
            )
        case .overlapLost:
            return StitchWorkerUpdate(
                outcome: .overlapLost,
                acceptedFrameCount: stitcher.acceptedFrameCount,
                totalPixelHeight: stitcher.currentTotalPixelHeight,
                previewCGImage: nil
            )
        }
    }

    func flushPendingAndRefreshPreview() -> StitchWorkerUpdate? {
        guard !isClosed else { return nil }
        let flushOutcome = stitcher.flushPending()
        let preview = stitcher.buildStitchedCGImage(maxPixelWidth: 360, maxPixelHeight: 8_192)
        lastPreviewTimestamp = ContinuousClock.now
        return StitchWorkerUpdate(
            outcome: flushOutcome,
            acceptedFrameCount: stitcher.acceptedFrameCount,
            totalPixelHeight: stitcher.currentTotalPixelHeight,
            previewCGImage: preview
        )
    }

    func finishAndBuildFinalImage(finalFrame: CGImage?) -> (image: CGImage?, frames: Int) {
        isClosed = true
        if let finalFrame {
            _ = stitcher.appendFrame(finalFrame)
        }
        _ = stitcher.flushPending()
        return (stitcher.buildStitchedCGImage(maxPixelWidth: nil), stitcher.acceptedFrameCount)
    }
}

@MainActor
final class ScrollingCaptureSessionController: ScrollingCaptureControlling {
    private static let borderOutset: CGFloat = 4
    private static let hudWidth: CGFloat = 208
    private static let hudHeight: CGFloat = 372
    private static let fallbackSampleThrottle: Duration = .milliseconds(45)
    private static let scrollSettleFlushDelay: Duration = .milliseconds(140)
    private static let autoScrollTickInterval: Duration = .milliseconds(32)
    private static let autoScrollDeltaPoints: Int32 = 15
    private static let autoScrollBottomStallTicks = 24
    private static let autoScrollOutsidePauseTicks = 4

    private let logger = Logger(category: "ScrollingCaptureSessionController")
    private let regionCaptureService: any ScreenRegionCapturing
    private let frontmostProvider: any FrontmostProcessProviding
    private let autoScroller: any ScrollingAutoScrollDriving

    private var viewportPanel: ClickThroughOverlayPanel?
    private var hudPanel: NonActivatingControlPanel?
    private var globalScrollMonitor: Any?
    private var globalMouseDownMonitor: Any?
    private var globalKeyMonitor: Any?
    private var localKeyMonitor: Any?
    private var settleFlushTask: Task<Void, Never>?
    private var autoScrollTask: Task<Void, Never>?
    private var streamSession: (any ScrollingFrameStreamSession)?
    private var activeContinuation: CheckedContinuation<ScreenshotCapturePayload?, Never>?
    private var stitchWorker: ScrollingStitchSessionWorker?
    private var sessionModel: ScrollingCaptureSessionModel?
    private var activeRegion: LocatedScreenRegion?
    private var activeOriginPID: pid_t?
    private var backingScale: CGFloat = 2.0
    private var isLiveStreamActive = false
    private var isFallbackSampling = false
    private var lastFallbackSampleTimestamp: ContinuousClock.Instant?
    private var lastScrollEventTimestamp: ContinuousClock.Instant?
    private var lastStreamFrameTimestamp: ContinuousClock.Instant?

    init(
        regionCaptureService: any ScreenRegionCapturing = SystemScreenRegionCaptureService(),
        frontmostProvider: any FrontmostProcessProviding = SystemFrontmostProcessProvider(),
        autoScroller: (any ScrollingAutoScrollDriving)? = nil
    ) {
        self.regionCaptureService = regionCaptureService
        self.frontmostProvider = frontmostProvider
        self.autoScroller = autoScroller ?? SystemScrollingAutoScroller()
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
        activeRegion = locatedRegion
        activeOriginPID = originProcessID

        let worker = ScrollingStitchSessionWorker()
        let model = ScrollingCaptureSessionModel()
        let firstImage: CGImage
        if locatedRegion.didMatchExactPixels {
            firstImage = initialCGImage
        } else if let freshFirst = try? await regionCaptureService.captureRegion(
            locatedRegion,
            excludingWindowIDs: []
        ) {
            firstImage = freshFirst
        } else {
            firstImage = initialCGImage
        }

        let seedUpdate = await worker.seedInitialFrame(firstImage)
        model.lastKnownFrameCount = seedUpdate.acceptedFrameCount
        model.lastKnownPixelHeight = seedUpdate.totalPixelHeight
        if let previewCG = seedUpdate.previewCGImage {
            model.previewImage = NSImage(
                cgImage: previewCG,
                size: NSSize(width: previewCG.width, height: previewCG.height)
            )
        }

        self.stitchWorker = worker
        self.sessionModel = model

        presentOverlayAndHUD(for: locatedRegion, screen: screen, model: model)
        if let originProcessID {
            frontmostProvider.reactivateProcess(originProcessID)
        }
        await startLiveStreamIfAvailable(for: locatedRegion, worker: worker)
        installEventMonitors()

        return await withCheckedContinuation { continuation in
            self.activeContinuation = continuation
        }
    }

    func cancelActiveSession() {
        resolveSession(with: nil)
    }

    func finishActiveSession() {
        triggerFinishSession()
    }

    private func startLiveStreamIfAvailable(
        for region: LocatedScreenRegion,
        worker: ScrollingStitchSessionWorker
    ) async {
        let excludedIDs = currentOwnOverlayWindowIDs()
        do {
            let session = try await regionCaptureService.startRegionStream(
                region,
                excludingWindowIDs: excludedIDs
            ) { [weak self] frame in
                Task { @MainActor [weak self] in
                    self?.lastStreamFrameTimestamp = ContinuousClock.now
                }
                Task {
                    guard let update = await worker.ingestStreamFrame(frame) else {
                        return
                    }
                    await self?.applyWorkerUpdate(update)
                }
            }
            streamSession = session
            isLiveStreamActive = true
        } catch {
            isLiveStreamActive = false
            logger.warning("Live SCStream unavailable for scrolling capture; using snapshot fallback")
        }
    }

    private func applyWorkerUpdate(_ update: StitchWorkerUpdate) {
        guard let model = sessionModel, !model.isFinishing else {
            return
        }
        model.lastKnownFrameCount = update.acceptedFrameCount
        model.lastKnownPixelHeight = update.totalPixelHeight

        if let previewCG = update.previewCGImage {
            model.previewImage = NSImage(
                cgImage: previewCG,
                size: NSSize(width: previewCG.width, height: previewCG.height)
            )
            model.previewScrollRevision &+= 1
        }

        switch update.outcome {
        case .unchanged, .initialized:
            break
        case let .appended(_, totalPixelHeight):
            if model.isAutoScrolling {
                model.status = .autoScrolling(
                    frames: update.acceptedFrameCount,
                    pixelHeight: totalPixelHeight
                )
            } else {
                model.status = .stitching(
                    frames: update.acceptedFrameCount,
                    pixelHeight: totalPixelHeight
                )
            }
        case .overlapLost:
            model.status = .overlapWarning
        case let .reachedMaxHeight(totalPixelHeight):
            stopAutoScroll()
            model.status = .reachedMaxLimit(pixelHeight: totalPixelHeight)
        }
    }

    // MARK: - Auto-Scroll Control (PixPin-Style Smooth Closed-Loop Scroll)

    private func toggleAutoScroll() {
        guard let model = sessionModel, !model.isFinishing else { return }
        if model.isAutoScrolling {
            stopAutoScroll()
            if model.lastKnownFrameCount > 1 {
                model.status = .stitching(
                    frames: model.lastKnownFrameCount,
                    pixelHeight: model.lastKnownPixelHeight
                )
            } else {
                model.status = .waitingForScroll
            }
        } else {
            startAutoScroll()
        }
    }

    private func startAutoScroll() {
        guard let model = sessionModel,
              let region = activeRegion,
              !model.isFinishing else {
            return
        }
        if case .reachedMaxLimit = model.status {
            return
        }
        guard autoScroller.hasAccessibilityPermission else {
            _ = autoScroller.requestAccessibilityPermission()
            model.isAutoScrolling = false
            model.status = .autoScrollPermissionNeeded
            return
        }

        let primaryHeight = Self.primaryScreenHeight()
        if let originPID = activeOriginPID {
            frontmostProvider.reactivateProcess(originPID)
        }
        autoScroller.prepareCursorInViewport(
            appKitViewportRect: region.appKitScreenRect,
            avoidingHUDRect: hudPanel?.frame,
            primaryScreenHeight: primaryHeight
        )

        model.isAutoScrolling = true
        model.status = .autoScrolling(
            frames: model.lastKnownFrameCount,
            pixelHeight: model.lastKnownPixelHeight
        )

        autoScrollTask?.cancel()
        autoScrollTask = Task { [weak self] in
            var stalledTicks = 0
            var outsideViewportTicks = 0
            var tickIndex = 0
            var hasOpenScrollGesture = false
            let startedAt = ContinuousClock.now
            var previousHeight = self?.sessionModel?.lastKnownPixelHeight ?? 0

            // Brief initial delay so reactivated window & initial cursor placement settle before first wheel tick
            try? await Task.sleep(for: .milliseconds(70))

            while !Task.isCancelled {
                guard let self,
                      let currentModel = self.sessionModel,
                      currentModel.isAutoScrolling,
                      !currentModel.isFinishing,
                      let currentRegion = self.activeRegion else {
                    break
                }

                let cursorLocation = NSEvent.mouseLocation
                let shouldEmit = SystemScrollingAutoScroller.shouldEmitAutoScrollTick(
                    cursorAppKitPoint: cursorLocation,
                    viewportRect: currentRegion.appKitScreenRect,
                    hudRect: self.hudPanel?.frame
                )

                if !shouldEmit {
                    if hasOpenScrollGesture {
                        _ = self.autoScroller.postDownwardPixelScroll(deltaPoints: 0, phase: .ended)
                        hasOpenScrollGesture = false
                    }
                    // Ignore brief cursor jitter during initial 380ms warp settle; afterward, moving the mouse
                    // onto the HUD or outside the selection cleanly pauses auto-scroll AND updates status text
                    // so the UI never stays stuck saying "自动滚动中" while stationary!
                    if ContinuousClock.now - startedAt >= .milliseconds(380) {
                        outsideViewportTicks += 1
                        if outsideViewportTicks >= Self.autoScrollOutsidePauseTicks {
                            self.pauseAutoScrollAndSyncStatus()
                            break
                        }
                    }
                    do {
                        try await Task.sleep(for: Self.autoScrollTickInterval)
                    } catch {
                        break
                    }
                    continue
                }
                outsideViewportTicks = 0

                let phase = SystemScrollingAutoScroller.phaseForTick(tickIndex)
                tickIndex += 1
                let posted = self.autoScroller.postDownwardPixelScroll(
                    deltaPoints: Self.autoScrollDeltaPoints,
                    phase: phase
                )
                hasOpenScrollGesture = (phase != .ended)
                if !posted {
                    self.stopAutoScroll()
                    currentModel.status = .autoScrollPermissionNeeded
                    break
                }

                if !self.isLiveStreamActive {
                    self.triggerFallbackSample()
                } else if let lastStream = self.lastStreamFrameTimestamp,
                          ContinuousClock.now - lastStream >= .milliseconds(220) {
                    self.triggerFallbackSample()
                } else if self.lastStreamFrameTimestamp == nil {
                    self.triggerFallbackSample()
                }

                do {
                    try await Task.sleep(for: Self.autoScrollTickInterval)
                } catch {
                    break
                }

                let latestHeight = currentModel.lastKnownPixelHeight
                if latestHeight > previousHeight {
                    previousHeight = latestHeight
                    stalledTicks = 0
                } else if phase != .ended {
                    stalledTicks += 1
                    if stalledTicks >= Self.autoScrollBottomStallTicks {
                        if hasOpenScrollGesture {
                            _ = self.autoScroller.postDownwardPixelScroll(deltaPoints: 0, phase: .ended)
                            hasOpenScrollGesture = false
                        }
                        self.stopAutoScroll()
                        if let worker = self.stitchWorker,
                           let flushed = await worker.flushPendingAndRefreshPreview() {
                            self.applyWorkerUpdate(flushed)
                        }
                        currentModel.status = .reachedBottom(
                            pixelHeight: currentModel.lastKnownPixelHeight
                        )
                        break
                    }
                }
            }
        }
    }

    private func pauseAutoScrollAndSyncStatus() {
        stopAutoScroll()
        guard let model = sessionModel, !model.isFinishing else { return }
        if model.lastKnownFrameCount > 1 {
            model.status = .stitching(
                frames: model.lastKnownFrameCount,
                pixelHeight: model.lastKnownPixelHeight
            )
        } else {
            model.status = .waitingForScroll
        }
    }

    private func stopAutoScroll() {
        autoScrollTask?.cancel()
        autoScrollTask = nil
        sessionModel?.isAutoScrolling = false
    }

    // MARK: - Finish & Session Teardown

    private func triggerFinishSession() {
        guard let model = sessionModel, !model.isFinishing else {
            return
        }
        model.isFinishing = true
        stopAutoScroll()
        settleFlushTask?.cancel()
        settleFlushTask = nil

        Task { [weak self] in
            await self?.finishActiveSessionAsync()
        }
    }

    private func finishActiveSessionAsync() async {
        guard let worker = stitchWorker else {
            resolveSession(with: nil)
            return
        }

        // If user just flicked manually within the last 100ms, let the final compositor frame settle briefly
        if let lastScroll = lastScrollEventTimestamp,
           ContinuousClock.now - lastScroll < .milliseconds(100) {
            try? await Task.sleep(for: .milliseconds(45))
        }

        var finalSnapshot: CGImage?
        if let region = activeRegion {
            finalSnapshot = try? await regionCaptureService.captureRegion(
                region,
                excludingWindowIDs: currentOwnOverlayWindowIDs()
            )
        }

        if let activeStream = streamSession {
            streamSession = nil
            await activeStream.stop()
        }

        let built = await worker.finishAndBuildFinalImage(finalFrame: finalSnapshot)
        guard let stitchedCGImage = built.image else {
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
            "Scrolling screenshot finished, frames: \(built.frames), height: \(stitchedCGImage.height)"
        )
        resolveSession(with: finalPayload)
    }

    private func resolveSession(with payload: ScreenshotCapturePayload?) {
        stopAutoScroll()
        settleFlushTask?.cancel()
        settleFlushTask = nil
        removeEventMonitors()

        if let activeStream = streamSession {
            streamSession = nil
            Task {
                await activeStream.stop()
            }
        }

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

        stitchWorker = nil
        sessionModel = nil
        activeRegion = nil
        activeOriginPID = nil
        isLiveStreamActive = false
        isFallbackSampling = false
        lastFallbackSampleTimestamp = nil
        lastScrollEventTimestamp = nil
        lastStreamFrameTimestamp = nil

        if let continuation = activeContinuation {
            activeContinuation = nil
            continuation.resume(returning: payload)
        }
    }

    // MARK: - Overlay, HUD & Event Monitors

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
        controlPanel.contentView = FirstMouseHostingView(
            rootView: ScrollingCaptureControlHUDView(
                model: model,
                onToggleAutoScroll: { [weak self] in self?.toggleAutoScroll() },
                onFinish: { [weak self] in self?.triggerFinishSession() },
                onCancel: { [weak self] in self?.cancelActiveSession() }
            )
        )
        controlPanel.setFrame(hudFrame, display: true)
        controlPanel.orderFrontRegardless()
        hudPanel = controlPanel
    }

    private func installEventMonitors() {
        globalScrollMonitor = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            let isSynthetic = SystemScrollingAutoScroller.isSyntheticAutoScrollEvent(event)
            Task { @MainActor [weak self] in
                self?.handleScrollActivity(isSynthetic: isSynthetic)
            }
        }

        globalMouseDownMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleExternalMouseClick()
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
        if let globalMouseDownMonitor {
            NSEvent.removeMonitor(globalMouseDownMonitor)
            self.globalMouseDownMonitor = nil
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

    private func handleExternalMouseClick() {
        guard let model = sessionModel, model.isAutoScrolling else {
            return
        }
        let clickPoint = NSEvent.mouseLocation
        if let hudRect = hudPanel?.frame, hudRect.insetBy(dx: -8, dy: -8).contains(clickPoint) {
            return
        }
        stopAutoScroll()
        if model.lastKnownFrameCount > 1 {
            model.status = .stitching(
                frames: model.lastKnownFrameCount,
                pixelHeight: model.lastKnownPixelHeight
            )
        } else {
            model.status = .waitingForScroll
        }
    }

    private func handleScrollActivity(isSynthetic: Bool) {
        lastScrollEventTimestamp = ContinuousClock.now

        // Physical user scrolling immediately takes over from auto-scroll
        if !isSynthetic, let model = sessionModel, model.isAutoScrolling {
            stopAutoScroll()
            if model.lastKnownFrameCount > 1 {
                model.status = .stitching(
                    frames: model.lastKnownFrameCount,
                    pixelHeight: model.lastKnownPixelHeight
                )
            }
        }

        if !isLiveStreamActive {
            let now = ContinuousClock.now
            if let last = lastFallbackSampleTimestamp, now - last >= Self.fallbackSampleThrottle {
                triggerFallbackSample()
            } else if lastFallbackSampleTimestamp == nil {
                triggerFallbackSample()
            }
        } else {
            let now = ContinuousClock.now
            let streamStalled = lastStreamFrameTimestamp.map { now - $0 >= .milliseconds(220) } ?? true
            if streamStalled {
                let canSample = lastFallbackSampleTimestamp.map { now - $0 >= Self.fallbackSampleThrottle } ?? true
                if canSample {
                    triggerFallbackSample()
                }
            }
        }

        settleFlushTask?.cancel()
        settleFlushTask = Task { [weak self] in
            do {
                try await Task.sleep(for: Self.scrollSettleFlushDelay)
            } catch {
                return
            }
            guard let self else { return }
            if !self.isLiveStreamActive {
                self.triggerFallbackSample()
            } else if let worker = self.stitchWorker,
                      let flushed = await worker.flushPendingAndRefreshPreview() {
                self.applyWorkerUpdate(flushed)
            }
        }
    }

    private func triggerFallbackSample() {
        guard !isFallbackSampling,
              let region = activeRegion,
              let worker = stitchWorker else {
            return
        }
        isFallbackSampling = true
        lastFallbackSampleTimestamp = ContinuousClock.now
        let excludedIDs = currentOwnOverlayWindowIDs()

        Task { [weak self] in
            guard let self else { return }
            defer { self.isFallbackSampling = false }
            guard let frame = try? await self.regionCaptureService.captureRegion(
                region,
                excludingWindowIDs: excludedIDs
            ),
                  let update = await worker.ingestStreamFrame(frame) else {
                return
            }
            self.applyWorkerUpdate(update)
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

    private static func primaryScreenHeight() -> CGFloat {
        NSScreen.screens.first?.frame.height ?? NSScreen.main?.frame.height ?? 1_080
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

private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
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
        isMovableByWindowBackground = false
        isReleasedWhenClosed = false
    }
}
