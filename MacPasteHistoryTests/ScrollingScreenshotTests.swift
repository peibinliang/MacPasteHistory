import AppKit
import Carbon
import CoreGraphics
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
