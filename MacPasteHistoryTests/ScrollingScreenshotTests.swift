import AppKit
import Carbon
import CoreGraphics
import CoreVideo
import XCTest
@testable import MacPasteHistory

@MainActor
final class ScrollingScreenshotTests: XCTestCase {
    func testStitcherStripsStickyHeaderAndFooterIgnoresScrollbarAndStitchesSeamlessly() throws {
        let viewportWidth = 360
        let viewportHeight = 420
        let stickyHeaderHeight = 52
        let stickyFooterHeight = 48
        let scrollBandHeight = viewportHeight - stickyHeaderHeight - stickyFooterHeight // 320

        let stitcher = ScrollingImageStitcher()

        let frame0 = try Self.makeSyntheticViewportFrame(
            width: viewportWidth,
            height: viewportHeight,
            stickyHeader: stickyHeaderHeight,
            stickyFooter: stickyFooterHeight,
            scrollOffset: 0,
            scrollbarProgress: 0.05
        )
        XCTAssertEqual(stitcher.appendFrame(frame0), .initialized(totalPixelHeight: viewportHeight))
        // Identical frame should be ignored
        XCTAssertEqual(stitcher.appendFrame(frame0), .unchanged)

        let stepShift = 100
        for step in 1...3 {
            let nextFrame = try Self.makeSyntheticViewportFrame(
                width: viewportWidth,
                height: viewportHeight,
                stickyHeader: stickyHeaderHeight,
                stickyFooter: stickyFooterHeight,
                scrollOffset: step * stepShift,
                scrollbarProgress: CGFloat(step) * 0.25
            )
            let outcome = stitcher.appendFrame(nextFrame)
            guard case let .appended(addedPixels, _) = outcome else {
                return XCTFail("Expected .appended at step \(step), got \(outcome)")
            }
            XCTAssertEqual(addedPixels, stepShift, accuracy: 2)
        }

        let stitched = try XCTUnwrap(stitcher.buildStitchedCGImage())
        XCTAssertEqual(stitched.width, viewportWidth)
        let expectedTotalHeight = stickyHeaderHeight + scrollBandHeight + (3 * stepShift) + stickyFooterHeight
        XCTAssertEqual(stitched.height, expectedTotalHeight, accuracy: 6)
    }

    func testStitcherIgnoresReverseScrollAndRecoversFromOverlapLossAndHonorsMaxHeight() throws {
        let width = 320
        let height = 360
        let stitcher = ScrollingImageStitcher(maxOutputPixelHeight: 850)

        let f0 = try Self.makeSyntheticViewportFrame(
            width: width,
            height: height,
            stickyHeader: 40,
            stickyFooter: 40,
            scrollOffset: 100,
            scrollbarProgress: 0.2
        )
        _ = stitcher.appendFrame(f0)

        // Reverse scroll (offset 40 < 100) must not duplicate content
        let reverseFrame = try Self.makeSyntheticViewportFrame(
            width: width,
            height: height,
            stickyHeader: 40,
            stickyFooter: 40,
            scrollOffset: 40,
            scrollbarProgress: 0.1
        )
        XCTAssertEqual(stitcher.appendFrame(reverseFrame), .unchanged)

        // Jumping way ahead with zero overlap triggers .overlapLost
        let disjointFrame = try Self.makeSyntheticViewportFrame(
            width: width,
            height: height,
            stickyHeader: 40,
            stickyFooter: 40,
            scrollOffset: 2_000,
            scrollbarProgress: 0.9
        )
        XCTAssertEqual(stitcher.appendFrame(disjointFrame), .overlapLost)

        // Scrolling back into overlap range with f0 (offset 200) cleanly recovers!
        let recoveredFrame = try Self.makeSyntheticViewportFrame(
            width: width,
            height: height,
            stickyHeader: 40,
            stickyFooter: 40,
            scrollOffset: 200,
            scrollbarProgress: 0.35
        )
        if case .appended = stitcher.appendFrame(recoveredFrame) {
            // Expected recovery
        } else {
            XCTFail("Expected stitcher to recover once scrolled back into overlap range")
        }
    }

    func testRegionLocatorMatchesExactRetinaSubregionAndConvertsAppKitCoordinates() throws {
        let fullDisplay = try Self.makeSyntheticViewportFrame(
            width: 1_200,
            height: 800,
            stickyHeader: 60,
            stickyFooter: 60,
            scrollOffset: 25,
            scrollbarProgress: 0.3
        )
        let cropPixelRect = CGRect(x: 240, y: 160, width: 400, height: 300)
        let template = try XCTUnwrap(fullDisplay.cropping(to: cropPixelRect))

        // Simulate a 2x Retina screen of 600 x 400 points
        let screenFrame = CGRect(x: 0, y: 0, width: 600, height: 400)
        let located = ScrollingRegionLocator.locateRegion(
            templateCGImage: template,
            templatePointSize: CGSize(width: 200, height: 150),
            in: fullDisplay,
            displayID: 1,
            screenFrame: screenFrame
        )

        XCTAssertTrue(located.didMatchExactPixels)
        XCTAssertEqual(located.displayLocalTopLeftRect.origin.x, 120, accuracy: 2)
        XCTAssertEqual(located.displayLocalTopLeftRect.origin.y, 80, accuracy: 2)
        XCTAssertEqual(located.displayLocalTopLeftRect.width, 200, accuracy: 1)
        XCTAssertEqual(located.displayLocalTopLeftRect.height, 150, accuracy: 1)
        // AppKit Y = 400 - 80 - 150 = 170
        XCTAssertEqual(located.appKitScreenRect.origin.y, 170, accuracy: 2)
    }

    func testRegionLocatorLocksExactCoordinatesOnNegativeOriginSecondary4KDisplayWithSparseContent() throws {
        let fullW = 3_840
        let fullH = 2_160
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: fullW,
            height: fullH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return XCTFail("Failed to allocate 4K test context")
        }
        // Dark left pane + mostly uniform white right pane (classic reproduction where old 8x8 locator failed)
        ctx.setFillColor(CGColor(red: 0.12, green: 0.12, blue: 0.14, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 1_500, height: fullH))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 1_500, y: 0, width: fullW - 1_500, height: fullH))
        // Sparse thin text lines inside top-left (1778, 543, 488, 72) -> CG bottom-left y = 2160 - 543 - 72 = 1545
        ctx.setFillColor(CGColor(red: 0.1, green: 0.1, blue: 0.1, alpha: 1))
        for row in stride(from: 10, to: 62, by: 22) {
            ctx.fill(CGRect(x: 1_795, y: 1_545 + row, width: 320, height: 11))
        }
        // Add vertical border at x = 1782 so X has a unique horizontal anchor even without drag hint
        ctx.fill(CGRect(x: 1_782, y: 1_548, width: 3, height: 60))

        let fullDisplay = try XCTUnwrap(ctx.makeImage())
        let template = try XCTUnwrap(fullDisplay.cropping(to: CGRect(x: 1_778, y: 543, width: 488, height: 72)))

        // Secondary left monitor AppKit frame: (-3840, 198, 3840, 2160) -> maxY = 2358
        let secondaryScreenFrame = CGRect(x: -3_840, y: 198, width: 3_840, height: 2_160)

        // 1. With drag hint (even slightly jittered by 4pt), must refine to exact 0px error:
        //    true AppKit rect = (-2062, 1743, 488, 72)
        let hint = ScreenshotSelectionHint(
            displayID: 3,
            dragAppKitRect: CGRect(x: -2_059, y: 1_740, width: 491, height: 74),
            releaseAppKitPoint: CGPoint(x: -1_574, y: 1_743),
            backingScaleFactor: 1.0
        )
        let hintedLocated = ScrollingRegionLocator.locateRegion(
            templateCGImage: template,
            templatePointSize: CGSize(width: 488, height: 72),
            in: fullDisplay,
            displayID: 3,
            screenFrame: secondaryScreenFrame,
            selectionHint: hint
        )
        XCTAssertTrue(hintedLocated.didMatchExactPixels)
        XCTAssertEqual(hintedLocated.displayLocalTopLeftRect.origin.x, 1_778, accuracy: 1)
        XCTAssertEqual(hintedLocated.displayLocalTopLeftRect.origin.y, 543, accuracy: 1)
        XCTAssertEqual(hintedLocated.appKitScreenRect.origin.x, -2_062, accuracy: 1)
        XCTAssertEqual(hintedLocated.appKitScreenRect.origin.y, 1_743, accuracy: 1)

        // 2. Even WITHOUT drag hint (e.g. initiated later from workbench), upgraded multi-scale locator must find (1778, 543)
        let unhintedLocated = ScrollingRegionLocator.locateRegion(
            templateCGImage: template,
            templatePointSize: CGSize(width: 488, height: 72),
            in: fullDisplay,
            displayID: 3,
            screenFrame: secondaryScreenFrame
        )
        XCTAssertTrue(unhintedLocated.didMatchExactPixels)
        XCTAssertEqual(unhintedLocated.displayLocalTopLeftRect.origin.x, 1_778, accuracy: 1)
        XCTAssertEqual(unhintedLocated.displayLocalTopLeftRect.origin.y, 543, accuracy: 1)
        XCTAssertEqual(unhintedLocated.appKitScreenRect.origin.x, -2_062, accuracy: 1)
        XCTAssertEqual(unhintedLocated.appKitScreenRect.origin.y, 1_743, accuracy: 1)
    }

    func testCoordinatorDirectScrollingAndWorkbenchCancelRestoreFlows() async throws {
        let initialPNG = try InteractiveScreenshotServiceTests.makeSamplePNGData(width: 200, height: 150)
        let longPNG = try InteractiveScreenshotServiceTests.makeSamplePNGData(width: 200, height: 900)
        let initialPayload = try XCTUnwrap(InteractiveScreenshotService.decodePayload(from: initialPNG))
        let longPayload = try XCTUnwrap(InteractiveScreenshotService.decodePayload(from: longPNG))

        let clipboard = SpyScrollClipboardBridge()
        let presenter = SpyWorkbenchPresenter()
        let hud = NoopHUDPresenter()
        let scrollController = StubScrollingCaptureController(resultPayload: longPayload)

        let coordinator = ScreenshotWorkbenchCoordinator(
            screenshotService: StaticScreenshotService(result: .captured(initialPayload)),
            screenRecordingPermissionService: GrantedScreenRecordingPermission(),
            clipboardBridge: clipboard,
            scrollingCaptureController: scrollController,
            presenter: presenter,
            hudPresenter: hud,
            openSettingsHandler: {}
        )

        // 1. Direct scrolling shortcut jumps straight to scrolling session and opens workbench with 900px long image
        let directOutcome = await coordinator.runForTesting(mode: .directScrolling)
        XCTAssertEqual(directOutcome, .presented(.directScrolling))
        XCTAssertEqual(presenter.presentedViewModel?.payload.pixelHeight, 900)
        XCTAssertTrue(clipboard.copiedImages.isEmpty)

        // 2. Starting from normal workbench -> clicking "Long Shot" -> cancelling restores the 150px single-frame workbench
        scrollController.resultPayload = nil
        _ = await coordinator.runForTesting(mode: .workbench)
        XCTAssertEqual(presenter.presentedViewModel?.payload.pixelHeight, 150)
        presenter.presentedViewModel?.startScrollingCapture()
        try? await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(presenter.presentedViewModel?.payload.pixelHeight, 150)
    }

    func testDirectScrollingShortcutDefaultsToControlShiftCommandS() {
        let suiteName = "com.peibin.MacPasteHistory.ScrollingShortcutTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            return XCTFail("Expected isolated UserDefaults")
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let config = UserDefaultsConfig(defaults: defaults)
        XCTAssertFalse(config.screenshotScrollingEnabled)
        XCTAssertEqual(
            config.screenshotScrollingShortcutConfiguration,
            ShortcutConfiguration(
                keyCode: UInt32(kVK_ANSI_S),
                modifiers: UInt32(controlKey | shiftKey | cmdKey)
            )
        )
    }

    func testStitcherHandlesHighVelocity87PercentFlicksAndOddPixelShiftsWithoutDroppingContent() throws {
        let width = 400
        let height = 520
        let stickyHeader = 48
        let stickyFooter = 42
        let scrollBandHeight = height - stickyHeader - stickyFooter // 430 px
        let stitcher = ScrollingImageStitcher()

        let frame0 = try Self.makeSyntheticViewportFrame(
            width: width,
            height: height,
            stickyHeader: stickyHeader,
            stickyFooter: stickyFooter,
            scrollOffset: 0,
            scrollbarProgress: 0.0
        )
        XCTAssertEqual(stitcher.appendFrame(frame0), .initialized(totalPixelHeight: height))

        // Odd-pixel extreme jumps (~86–87% of the 430px scrollable band per frame!)
        let cumulativeOffsets = [373, 744, 1_117]
        var previousOffset = 0
        for (idx, offset) in cumulativeOffsets.enumerated() {
            let nextFrame = try Self.makeSyntheticViewportFrame(
                width: width,
                height: height,
                stickyHeader: stickyHeader,
                stickyFooter: stickyFooter,
                scrollOffset: offset,
                scrollbarProgress: CGFloat(idx + 1) * 0.3
            )
            let outcome = stitcher.appendFrame(nextFrame)
            guard case let .appended(addedPixels, _) = outcome else {
                return XCTFail("Expected high-velocity odd shift at step \(idx) to append, got \(outcome)")
            }
            XCTAssertEqual(addedPixels, offset - previousOffset, accuracy: 2)
            previousOffset = offset
        }

        let stitched = try XCTUnwrap(stitcher.buildStitchedCGImage())
        let expectedHeight = stickyHeader + scrollBandHeight + 1_117 + stickyFooter
        XCTAssertEqual(stitched.height, expectedHeight, accuracy: 6)
    }

    func testStitcherStreamModeCoalescesMicroScrollsChainsFastJumpsAndFlushesTail() throws {
        let width = 360
        let height = 440
        let stickyHeader = 40
        let stickyFooter = 40
        let scrollBandHeight = height - stickyHeader - stickyFooter // 360 px (12% threshold = 43 px)
        let stitcher = ScrollingImageStitcher(minimumImmediateCommitRatio: 0.12)

        let f0 = try Self.makeSyntheticViewportFrame(
            width: width,
            height: height,
            stickyHeader: stickyHeader,
            stickyFooter: stickyFooter,
            scrollOffset: 0,
            scrollbarProgress: 0.0
        )
        _ = stitcher.appendFrame(f0)

        // Micro-scrolls (< 43px) are staged in pendingStep without creating dozens of tiny strip crops
        for microOffset in [14, 27, 36] {
            let microFrame = try Self.makeSyntheticViewportFrame(
                width: width,
                height: height,
                stickyHeader: stickyHeader,
                stickyFooter: stickyFooter,
                scrollOffset: microOffset,
                scrollbarProgress: 0.08
            )
            _ = stitcher.appendFrame(microFrame)
        }
        XCTAssertEqual(stitcher.acceptedFrameCount, 1)

        // Sudden huge flick to offset 345: 345px from f0 (95.8% > 90% direct limit),
        // but 309px (85.8%) from pending offset 36 -> must auto-promote pendingStep and chain seamlessly!
        let fastFlickFrame = try Self.makeSyntheticViewportFrame(
            width: width,
            height: height,
            stickyHeader: stickyHeader,
            stickyFooter: stickyFooter,
            scrollOffset: 345,
            scrollbarProgress: 0.65
        )
        let chainedOutcome = stitcher.appendFrame(fastFlickFrame)
        guard case .appended = chainedOutcome else {
            return XCTFail("Expected pending checkpoint promotion to bridge fast flick, got \(chainedOutcome)")
        }

        // Small trailing settle of +19px at bottom of page must be preserved in final stitched output
        let tailFrame = try Self.makeSyntheticViewportFrame(
            width: width,
            height: height,
            stickyHeader: stickyHeader,
            stickyFooter: stickyFooter,
            scrollOffset: 364,
            scrollbarProgress: 1.0
        )
        _ = stitcher.appendFrame(tailFrame)

        let finalImage = try XCTUnwrap(stitcher.buildStitchedCGImage())
        let expectedTotal = stickyHeader + scrollBandHeight + 364 + stickyFooter
        XCTAssertEqual(finalImage.height, expectedTotal, accuracy: 6)
    }

    func testStitcherDoesNotDropDownwardScrollOnSemiRepetitiveTableRows() throws {
        let width = 380
        let height = 400
        let stitcher = ScrollingImageStitcher()

        func makeTableFrame(scrollOffset: Int) throws -> CGImage {
            let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            guard let ctx = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else {
                throw InteractiveScreenshotError.invalidImageData
            }
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

            // Vertical sidebar / column dividers (constant across all rows)
            ctx.setFillColor(NSColor(srgbRed: 0.85, green: 0.86, blue: 0.88, alpha: 1.0).cgColor)
            ctx.fill(CGRect(x: 90, y: 0, width: 2, height: height))
            ctx.fill(CGRect(x: 260, y: 0, width: 2, height: height))

            for localY in 0..<height {
                let docY = scrollOffset + localY
                let cgY = height - 1 - localY
                let rowIdx = docY / 32
                let inRowY = docY % 32
                if inRowY == 31 {
                    ctx.setFillColor(NSColor(srgbRed: 0.90, green: 0.90, blue: 0.92, alpha: 1.0).cgColor)
                    ctx.fill(CGRect(x: 0, y: cgY, width: width, height: 1))
                } else if inRowY >= 10 && inRowY <= 18 {
                    let col1Len = 22 + ((rowIdx * 37) % 52)
                    let col2Len = 40 + ((rowIdx * 83) % 115)
                    ctx.setFillColor(NSColor(srgbRed: 0.18, green: 0.20, blue: 0.24, alpha: 1.0).cgColor)
                    ctx.fill(CGRect(x: 18, y: cgY, width: col1Len, height: 1))
                    ctx.fill(CGRect(x: 104, y: cgY, width: col2Len, height: 1))
                }
            }
            return try XCTUnwrap(ctx.makeImage())
        }

        _ = stitcher.appendFrame(try makeTableFrame(scrollOffset: 0))
        let step1 = stitcher.appendFrame(try makeTableFrame(scrollOffset: 215))
        guard case let .appended(added1, _) = step1 else {
            return XCTFail("Expected downward table scroll +215px to append, got \(step1)")
        }
        XCTAssertEqual(added1, 215, accuracy: 2)

        let step2 = stitcher.appendFrame(try makeTableFrame(scrollOffset: 510))
        guard case let .appended(added2, _) = step2 else {
            return XCTFail("Expected fast downward table scroll +295px to append, got \(step2)")
        }
        XCTAssertEqual(added2, 295, accuracy: 2)
    }

    func testAutoScrollerConvertsMultiMonitorAppKitPointToQuartzGlobalCoordinates() {
        // Primary display height = 1964; secondary left 4K monitor (-3840, 198, 3840, 2160) center = (-1920, 1278)
        let primaryPoint = SystemScrollingAutoScroller.quartzGlobalPoint(
            fromAppKitPoint: CGPoint(x: 1_000, y: 500),
            primaryScreenHeight: 1_964
        )
        XCTAssertEqual(primaryPoint, CGPoint(x: 1_000, y: 1_464))

        let secondaryPoint = SystemScrollingAutoScroller.quartzGlobalPoint(
            fromAppKitPoint: CGPoint(x: -1_920, y: 1_278),
            primaryScreenHeight: 1_964
        )
        XCTAssertEqual(secondaryPoint, CGPoint(x: -1_920, y: 686))

        // Full-screen viewport where HUD floats inside right edge: hovering HUD or leaving viewport must suspend wheel ticks
        let viewport = CGRect(x: 0, y: 0, width: 1_440, height: 900)
        let overlappingHUD = CGRect(x: 1_210, y: 500, width: 208, height: 372)
        XCTAssertTrue(
            SystemScrollingAutoScroller.shouldEmitAutoScrollTick(
                cursorAppKitPoint: CGPoint(x: 720, y: 450),
                viewportRect: viewport,
                hudRect: overlappingHUD
            )
        )
        XCTAssertFalse(
            SystemScrollingAutoScroller.shouldEmitAutoScrollTick(
                cursorAppKitPoint: CGPoint(x: 1_280, y: 600),
                viewportRect: viewport,
                hudRect: overlappingHUD
            )
        )
        XCTAssertFalse(
            SystemScrollingAutoScroller.shouldEmitAutoScrollTick(
                cursorAppKitPoint: CGPoint(x: -40, y: 450),
                viewportRect: viewport,
                hudRect: overlappingHUD
            )
        )

        // Initial cursor placement avoids overlapping HUD when viewport is narrow
        let narrowViewport = CGRect(x: 500, y: 300, width: 380, height: 400)
        let centerOverlappingHUD = CGRect(x: 620, y: 310, width: 208, height: 372)
        let safeStart = SystemScrollingAutoScroller.safeInitialCursorPoint(
            in: narrowViewport,
            avoidingHUDRect: centerOverlappingHUD
        )
        XCTAssertTrue(narrowViewport.contains(safeStart))
        XCTAssertFalse(centerOverlappingHUD.contains(safeStart))

        // Gesture phase cycling starts with .began, emits .changed, and closes with .ended every cycle
        XCTAssertEqual(SystemScrollingAutoScroller.phaseForTick(0), .began)
        XCTAssertEqual(SystemScrollingAutoScroller.phaseForTick(1), .changed)
        XCTAssertEqual(
            SystemScrollingAutoScroller.phaseForTick(SystemScrollingAutoScroller.ticksPerGestureCycle - 1),
            .ended
        )
        XCTAssertEqual(
            SystemScrollingAutoScroller.phaseForTick(SystemScrollingAutoScroller.ticksPerGestureCycle),
            .began
        )
    }

    func testSessionControllerStreams60FPSFramesAndCapturesFinalRestingTailOnFinish() async throws {
        guard let targetScreen = NSScreen.screens.first,
              let displayID = targetScreen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else {
            return
        }
        let width = 360
        let height = 400
        let stickyHeader = 40
        let stickyFooter = 40
        let scrollBandHeight = height - stickyHeader - stickyFooter // 320

        let frame0 = try Self.makeSyntheticViewportFrame(
            width: width,
            height: height,
            stickyHeader: stickyHeader,
            stickyFooter: stickyFooter,
            scrollOffset: 0,
            scrollbarProgress: 0.0
        )
        let streamFrames = try [240, 495, 755].map { offset in
            try Self.makeSyntheticViewportFrame(
                width: width,
                height: height,
                stickyHeader: stickyHeader,
                stickyFooter: stickyFooter,
                scrollOffset: offset,
                scrollbarProgress: 0.5
            )
        }
        let finalRestingFrame = try Self.makeSyntheticViewportFrame(
            width: width,
            height: height,
            stickyHeader: stickyHeader,
            stickyFooter: stickyFooter,
            scrollOffset: 820,
            scrollbarProgress: 1.0
        )

        let bitmap0 = NSBitmapImageRep(cgImage: frame0)
        let png0 = try XCTUnwrap(bitmap0.representation(using: .png, properties: [:]))
        let hint = ScreenshotSelectionHint(
            displayID: displayID,
            dragAppKitRect: CGRect(
                x: targetScreen.frame.minX + 40,
                y: targetScreen.frame.minY + 40,
                width: CGFloat(width),
                height: CGFloat(height)
            ),
            releaseAppKitPoint: CGPoint(x: targetScreen.frame.minX + 100, y: targetScreen.frame.minY + 100),
            backingScaleFactor: 1.0
        )
        let initialPayload = ScreenshotCapturePayload(
            pngData: png0,
            pixelWidth: width,
            pixelHeight: height,
            pointSize: CGSize(width: width, height: height),
            selectionHint: hint
        )

        let mockCapture = MockStreamingRegionCaptureService(
            fullDisplayImage: frame0,
            finalRegionFrame: finalRestingFrame
        )
        let controller = ScrollingCaptureSessionController(
            regionCaptureService: mockCapture,
            frontmostProvider: NoopFrontmostProvider(),
            autoScroller: MockAutoScroller()
        )

        let sessionTask = Task { @MainActor in
            await controller.runSession(initialPayload: initialPayload, originProcessID: nil)
        }

        // Wait until live stream handler is registered, then burst fast-scroll frames
        for _ in 0..<30 where mockCapture.currentFrameHandler == nil {
            try? await Task.sleep(for: .milliseconds(10))
        }
        let handler = try XCTUnwrap(mockCapture.currentFrameHandler)
        for frame in streamFrames {
            handler(frame)
        }
        try? await Task.sleep(for: .milliseconds(40))

        // Finish immediately: controller must drain worker AND append finalRestingFrame (offset 820)!
        controller.finishActiveSession()
        let sessionResult = await sessionTask.value
        let outputPayload = try XCTUnwrap(sessionResult)
        let expectedHeight = stickyHeader + scrollBandHeight + 820 + stickyFooter
        XCTAssertEqual(outputPayload.pixelHeight, expectedHeight, accuracy: 6)
        XCTAssertTrue(mockCapture.didStopStream)
    }

    func testDetachedPixelBufferConversionNeverExhausts8BufferPoolAcross24FramesAndPreservesBGRAColors() throws {
        let width = 320
        let height = 360
        let stickyHeader = 36
        let stickyFooter = 36
        let scrollBandHeight = height - stickyHeader - stickyFooter // 288

        let poolAttributes: [CFString: Any] = [
            kCVPixelBufferPoolMinimumBufferCountKey: 8
        ]
        let pixelBufferAttributes: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey: width,
            kCVPixelBufferHeightKey: height,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as [CFString: Any]
        ]
        var maybePool: CVPixelBufferPool?
        let poolStatus = CVPixelBufferPoolCreate(
            kCFAllocatorDefault,
            poolAttributes as CFDictionary,
            pixelBufferAttributes as CFDictionary,
            &maybePool
        )
        XCTAssertEqual(poolStatus, kCVReturnSuccess)
        let pool = try XCTUnwrap(maybePool)

        // Strict threshold = 8 matching SCStreamConfiguration.queueDepth = 8!
        // Before the fix, VTCreateCGImageFromCVPixelBuffer retained CVPixelBuffers inside middleStrips,
        // causing frame 9 to fail with kCVReturnWouldExceedAllocationThreshold (-6689) and freeze at 8 frames!
        let auxAttributes: [CFString: Any] = [
            kCVPixelBufferPoolAllocationThresholdKey: 8
        ]

        let stitcher = ScrollingImageStitcher(minimumImmediateCommitRatio: 0.12)
        let totalFrames = 24
        let stepPixels = 96

        for frameIndex in 0..<totalFrames {
            let sourceCGImage = try Self.makeSyntheticViewportFrame(
                width: width,
                height: height,
                stickyHeader: stickyHeader,
                stickyFooter: stickyFooter,
                scrollOffset: frameIndex * stepPixels,
                scrollbarProgress: CGFloat(frameIndex) / CGFloat(totalFrames)
            )

            var detachedFrame: CGImage?
            try autoreleasepool {
                var pixelBufferOut: CVPixelBuffer?
                let allocStatus = CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(
                    kCFAllocatorDefault,
                    pool,
                    auxAttributes as CFDictionary,
                    &pixelBufferOut
                )
                XCTAssertEqual(
                    allocStatus,
                    kCVReturnSuccess,
                    "8-buffer CVPixelBufferPool exhausted at frame \(frameIndex + 1)!"
                )
                let pixelBuffer = try XCTUnwrap(pixelBufferOut)

                CVPixelBufferLockBaseAddress(pixelBuffer, [])
                defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }
                let baseAddress = try XCTUnwrap(CVPixelBufferGetBaseAddress(pixelBuffer))
                let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
                let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
                let bgraBitmapInfo = CGBitmapInfo.byteOrder32Little.union(
                    CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue)
                )
                let ctx = try XCTUnwrap(
                    CGContext(
                        data: baseAddress,
                        width: width,
                        height: height,
                        bitsPerComponent: 8,
                        bytesPerRow: bytesPerRow,
                        space: colorSpace,
                        bitmapInfo: bgraBitmapInfo.rawValue
                    )
                )
                ctx.draw(sourceCGImage, in: CGRect(x: 0, y: 0, width: width, height: height))
                if frameIndex == 0 {
                    // Paint a known pure crimson marker in sticky header (top-left pixel) to verify BGRA -> RGB channel order
                    let ptr = baseAddress.assumingMemoryBound(to: UInt8.self)
                    ptr[0] = 30  // B
                    ptr[1] = 20  // G
                    ptr[2] = 235 // R
                    ptr[3] = 255 // A
                }

                detachedFrame = SystemScreenRegionCaptureService.makeDetachedCGImage(from: pixelBuffer)
            }

            let unwrappedDetached = try XCTUnwrap(detachedFrame)
            let outcome = stitcher.appendFrame(unwrappedDetached)
            if frameIndex == 0 {
                XCTAssertEqual(outcome, .initialized(totalPixelHeight: height))
            } else {
                guard case .appended = outcome else {
                    return XCTFail("Expected frame \(frameIndex + 1) to append past 8-frame barrier, got \(outcome)")
                }
            }
        }

        XCTAssertEqual(stitcher.acceptedFrameCount, totalFrames)
        let stitched = try XCTUnwrap(stitcher.buildStitchedCGImage())
        let expectedHeight = stickyHeader + scrollBandHeight + (totalFrames - 1) * stepPixels + stickyFooter
        XCTAssertEqual(stitched.height, expectedHeight, accuracy: 8)

        // Verify top-left crimson pixel did not swap Red and Blue channels
        var topLeftRGBA = [UInt8](repeating: 0, count: 4)
        let checkCtx = try XCTUnwrap(
            CGContext(
                data: &topLeftRGBA,
                width: 1,
                height: 1,
                bitsPerComponent: 8,
                bytesPerRow: 4,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        if let topLeftPixel = stitched.cropping(to: CGRect(x: 0, y: 0, width: 1, height: 1)) {
            checkCtx.draw(topLeftPixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            XCTAssertGreaterThan(topLeftRGBA[0], 210, "Red channel must stay high (no R/B channel swap)")
            XCTAssertLessThan(topLeftRGBA[2], 60, "Blue channel must stay low (no R/B channel swap)")
        }
    }

    // MARK: - Synthetic Document Frame Generator

    private static func makeSyntheticViewportFrame(
        width: Int,
        height: Int,
        stickyHeader: Int,
        stickyFooter: Int,
        scrollOffset: Int,
        scrollbarProgress: CGFloat
    ) throws -> CGImage {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw InteractiveScreenshotError.invalidImageData
        }

        // Fill background
        context.setFillColor(NSColor(srgbRed: 0.97, green: 0.97, blue: 0.98, alpha: 1.0).cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))

        // Draw deterministic rich horizontal cards in the scrollable middle band (top-down row index)
        let scrollBandHeight = height - stickyHeader - stickyFooter
        for localRow in 0..<scrollBandHeight {
            let docY = scrollOffset + localRow
            let cgY = height - 1 - (stickyHeader + localRow)
            // Distinct pseudo-random multi-column pattern per document row so every row has unique horizontal signature
            if docY % 28 < 18 {
                let cardIndex = docY / 28
                let r = CGFloat((cardIndex * 67 + 41) % 200) / 255.0
                let g = CGFloat((cardIndex * 113 + 89) % 200) / 255.0
                let b = CGFloat((cardIndex * 157 + 127) % 200) / 255.0
                let barStartX = 24 + ((cardIndex * 53) % 70)
                let barWidth = 110 + ((cardIndex * 97) % max(20, width - 190))
                context.setFillColor(NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0).cgColor)
                context.fill(CGRect(x: barStartX, y: cgY, width: barWidth, height: 1))

                let badgeX = width - 85 - ((cardIndex * 29) % 40)
                context.setFillColor(NSColor(srgbRed: 0.15, green: 0.2, blue: 0.3, alpha: 1.0).cgColor)
                context.fill(CGRect(x: badgeX, y: cgY, width: 36, height: 1))
            }
        }

        // Sticky Header at top (cgY: height - stickyHeader ..< height)
        if stickyHeader > 0 {
            context.setFillColor(NSColor(srgbRed: 0.14, green: 0.18, blue: 0.26, alpha: 1.0).cgColor)
            context.fill(CGRect(x: 0, y: height - stickyHeader, width: width, height: stickyHeader))
            context.setFillColor(NSColor.white.cgColor)
            context.fill(CGRect(x: 28, y: height - stickyHeader / 2 - 4, width: 120, height: 8))
        }

        // Sticky Footer at bottom (cgY: 0 ..< stickyFooter)
        if stickyFooter > 0 {
            context.setFillColor(NSColor(srgbRed: 0.90, green: 0.91, blue: 0.93, alpha: 1.0).cgColor)
            context.fill(CGRect(x: 0, y: 0, width: width, height: stickyFooter))
            context.setFillColor(NSColor.darkGray.cgColor)
            context.fill(CGRect(x: 32, y: stickyFooter / 2 - 4, width: 150, height: 8))
        }

        // Moving right-edge scrollbar thumb inside rightmost 12px
        let thumbHeight = 56
        let trackTravel = max(1, scrollBandHeight - thumbHeight)
        let thumbTopOffset = stickyHeader + Int(( CGFloat(trackTravel) * scrollbarProgress ).rounded())
        let thumbCGY = height - thumbTopOffset - thumbHeight
        context.setFillColor(NSColor.gray.withAlphaComponent(0.7).cgColor)
        context.fill(CGRect(x: width - 10, y: thumbCGY, width: 6, height: thumbHeight))

        guard let cgImage = context.makeImage() else {
            throw InteractiveScreenshotError.invalidImageData
        }
        return cgImage
    }
}

@MainActor
private final class StubScrollingCaptureController: ScrollingCaptureControlling {
    var resultPayload: ScreenshotCapturePayload?

    init(resultPayload: ScreenshotCapturePayload?) {
        self.resultPayload = resultPayload
    }

    func runSession(
        initialPayload: ScreenshotCapturePayload,
        originProcessID: pid_t?
    ) async -> ScreenshotCapturePayload? {
        resultPayload
    }

    func cancelActiveSession() {}
}

private struct StaticScreenshotService: InteractiveScreenshotServing {
    let result: InteractiveScreenshotResult
    func captureInteractiveSelection() async throws -> InteractiveScreenshotResult { result }
}

private final class GrantedScreenRecordingPermission: ScreenRecordingPermissionServing {
    var hasScreenRecordingPermission: Bool { true }
    func requestPermission() -> Bool { true }
    func openSystemSettings() {}
}

private final class SpyScrollClipboardBridge: ScreenshotClipboardWriting {
    private(set) var copiedImages: [Data] = []
    private(set) var copiedTexts: [String] = []
    func copyImageToClipboardAndHistory(_ pngData: Data) -> Bool {
        copiedImages.append(pngData)
        return true
    }
    func copyTextToClipboardAndHistory(_ text: String) -> Bool {
        copiedTexts.append(text)
        return true
    }
}

@MainActor
private final class SpyWorkbenchPresenter: ScreenshotWorkbenchPresenting {
    private(set) var presentedViewModel: ScreenshotWorkbenchViewModel?
    func present(viewModel: ScreenshotWorkbenchViewModel) {
        presentedViewModel = viewModel
    }
    func dismiss() {
        presentedViewModel = nil
    }
}

@MainActor
private final class NoopHUDPresenter: InlinePolishHUDPresenting {
    func showPolishing(onCancel: @escaping () -> Void) {}
    func showSucceeded(message: String) {}
    func showWarning(message: String, actionTitle: String?, onAction: (() -> Void)?) {}
    func showFailed(message: String) {}
    func dismiss() {}
}

@MainActor
private final class NoopFrontmostProvider: FrontmostProcessProviding {
    func frontmostProcessIdentifier() -> pid_t? { nil }
    func reactivateProcess(_ pid: pid_t) {}
}

private final class MockStreamingRegionCaptureService: ScreenRegionCapturing, @unchecked Sendable {
    private let lock = NSLock()
    private let fullDisplayImage: CGImage
    private let finalRegionFrame: CGImage
    private var storedHandler: (@Sendable (CGImage) -> Void)?
    private var stopped = false

    init(fullDisplayImage: CGImage, finalRegionFrame: CGImage) {
        self.fullDisplayImage = fullDisplayImage
        self.finalRegionFrame = finalRegionFrame
    }

    var currentFrameHandler: (@Sendable (CGImage) -> Void)? {
        lock.withLock { storedHandler }
    }

    var didStopStream: Bool {
        lock.withLock { stopped }
    }

    func captureFullDisplay(
        displayID: CGDirectDisplayID,
        backingScaleFactor: CGFloat,
        excludingWindowIDs: Set<CGWindowID>
    ) async throws -> CGImage {
        fullDisplayImage
    }

    func captureRegion(
        _ region: LocatedScreenRegion,
        excludingWindowIDs: Set<CGWindowID>
    ) async throws -> CGImage {
        finalRegionFrame
    }

    func startRegionStream(
        _ region: LocatedScreenRegion,
        excludingWindowIDs: Set<CGWindowID>,
        onFrame: @escaping @Sendable (CGImage) -> Void
    ) async throws -> any ScrollingFrameStreamSession {
        lock.withLock { storedHandler = onFrame }
        return ClosureStreamSession { [weak self] in
            self?.lock.withLock { self?.stopped = true }
        }
    }
}

private final class ClosureStreamSession: ScrollingFrameStreamSession, @unchecked Sendable {
    private let onStop: () -> Void
    init(onStop: @escaping () -> Void) { self.onStop = onStop }
    func stop() async { onStop() }
}

@MainActor
private final class MockAutoScroller: ScrollingAutoScrollDriving {
    var hasAccessibilityPermission: Bool = true
    func requestAccessibilityPermission() -> Bool { true }
    func prepareCursorInViewport(
        appKitViewportRect: CGRect,
        avoidingHUDRect: CGRect?,
        primaryScreenHeight: CGFloat
    ) {}
    func postDownwardPixelScroll(deltaPoints: Int32, phase: AutoScrollGesturePhase) -> Bool { true }
}
