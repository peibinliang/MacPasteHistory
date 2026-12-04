import AppKit
import XCTest
@testable import MacPasteHistory

@MainActor
final class ScreenshotPhase2Tests: XCTestCase {
    func testAnnotationDocumentUndoRedoAndClearInvariants() {
        var doc = ScreenshotAnnotationDocument()
        XCTAssertFalse(doc.canUndo)
        XCTAssertFalse(doc.canRedo)
        XCTAssertFalse(doc.hasAnnotations)
        XCTAssertFalse(doc.hasMosaicAnnotations)

        let rectItem = ScreenshotAnnotationItem(
            kind: .rectangle(
                rect: NormalizedImageRect(
                    from: NormalizedImagePoint(x: 0.1, y: 0.1),
                    to: NormalizedImagePoint(x: 0.6, y: 0.5)
                ),
                color: .red,
                strokeSize: .medium
            )
        )
        let mosaicItem = ScreenshotAnnotationItem(
            kind: .mosaic(
                points: [
                    NormalizedImagePoint(x: 0.2, y: 0.5),
                    NormalizedImagePoint(x: 0.8, y: 0.5)
                ],
                strokeSize: .large
            )
        )

        doc.append(rectItem)
        doc.append(mosaicItem)
        XCTAssertEqual(doc.items.count, 2)
        XCTAssertTrue(doc.canUndo)
        XCTAssertTrue(doc.hasMosaicAnnotations)

        _ = doc.undo()
        XCTAssertEqual(doc.items.count, 1)
        XCTAssertTrue(doc.canRedo)
        XCTAssertFalse(doc.hasMosaicAnnotations)

        _ = doc.redo()
        XCTAssertEqual(doc.items.count, 2)
        XCTAssertTrue(doc.hasMosaicAnnotations)

        doc.clearAll()
        XCTAssertTrue(doc.items.isEmpty)
        XCTAssertFalse(doc.canUndo)
        XCTAssertFalse(doc.canRedo)
    }

    func testRendererPreservesRetinaPixelDimensionsAcrossVectorAndTextAnnotations() throws {
        let basePNG = try InteractiveScreenshotServiceTests.makeSamplePNGData(width: 400, height: 220)
        let retinaPayload = ScreenshotCapturePayload(
            pngData: basePNG,
            pixelWidth: 400,
            pixelHeight: 220,
            pointSize: CGSize(width: 200, height: 110)
        )
        let annotations: [ScreenshotAnnotationItem] = [
            ScreenshotAnnotationItem(
                kind: .rectangle(
                    rect: NormalizedImageRect(
                        from: NormalizedImagePoint(x: 0.1, y: 0.15),
                        to: NormalizedImagePoint(x: 0.85, y: 0.8)
                    ),
                    color: .red,
                    strokeSize: .medium
                )
            ),
            ScreenshotAnnotationItem(
                kind: .arrow(
                    start: NormalizedImagePoint(x: 0.15, y: 0.85),
                    end: NormalizedImagePoint(x: 0.65, y: 0.3),
                    color: .yellow,
                    strokeSize: .large
                )
            ),
            ScreenshotAnnotationItem(
                kind: .text(
                    anchor: NormalizedImagePoint(x: 0.2, y: 0.35),
                    content: "Check here",
                    color: .white,
                    strokeSize: .medium
                )
            )
        ]

        let renderedPNG = try XCTUnwrap(
            ScreenshotImageRenderer.renderPNGData(basePayload: retinaPayload, annotations: annotations)
        )
        XCTAssertNotEqual(renderedPNG, basePNG)

        let decodedRendered = try XCTUnwrap(InteractiveScreenshotService.decodePayload(from: renderedPNG))
        XCTAssertEqual(decodedRendered.pixelWidth, 400)
        XCTAssertEqual(decodedRendered.pixelHeight, 220)
    }

    func testMosaicRedactionObliteratesReadableTextBeforeVisionOCR() async throws {
        let secretToken = "SECRET9988"
        let textPNG = try Self.makeSecretBannerPNG(text: secretToken)
        let payload = ScreenshotCapturePayload(
            pngData: textPNG,
            pixelWidth: 800,
            pixelHeight: 220,
            pointSize: CGSize(width: 800, height: 220)
        )

        let baselineOCR = try await OCRService().recognizeText(in: payload.pngData)
        XCTAssertTrue(baselineOCR.text.uppercased().contains("SECRET"))

        let heavyMosaic = [
            ScreenshotAnnotationItem(
                kind: .mosaic(
                    points: [
                        NormalizedImagePoint(x: 0.05, y: 0.40),
                        NormalizedImagePoint(x: 0.95, y: 0.40),
                        NormalizedImagePoint(x: 0.95, y: 0.62),
                        NormalizedImagePoint(x: 0.05, y: 0.62)
                    ],
                    strokeSize: .large
                )
            )
        ]

        let mosaicPNG = try XCTUnwrap(
            ScreenshotImageRenderer.renderMosaicOnlyPNGData(
                basePayload: payload,
                annotations: heavyMosaic
            )
        )

        if let postMosaicOCR = try? await OCRService().recognizeText(in: mosaicPNG) {
            XCTAssertFalse(
                postMosaicOCR.text.uppercased().contains(secretToken),
                "Mosaic-redacted screenshot must not expose original secret token to OCR"
            )
        }
    }

    func testAddingMosaicInvalidatesPreviouslyExtractedTextAndPinsAnnotatedImageWithoutClipboardPollution() async throws {
        let basePNG = try InteractiveScreenshotServiceTests.makeSamplePNGData(width: 240, height: 140)
        let payload = try XCTUnwrap(InteractiveScreenshotService.decodePayload(from: basePNG))
        let clipboard = SpyClipboardBridge()
        let pinner = PinnedScreenshotManager(
            clipboardBridge: clipboard,
            presentWindowsOnScreen: false
        )

        let viewModel = ScreenshotWorkbenchViewModel(
            payload: payload,
            originProcessID: 55,
            launchMode: .workbench,
            ocrService: StaticOCRService(text: "Before mosaic"),
            barcodeService: EmptyBarcodeService(),
            clipboardBridge: clipboard,
            pinner: pinner
        )

        await viewModel.performExtractText(autoCopyIfConfigured: false)
        XCTAssertEqual(viewModel.recognizedText, "Before mosaic")

        // Drawing a non-mosaic rectangle keeps recognized text intact
        viewModel.addAnnotation(
            .rectangle(
                rect: NormalizedImageRect(
                    from: NormalizedImagePoint(x: 0.1, y: 0.1),
                    to: NormalizedImagePoint(x: 0.5, y: 0.5)
                ),
                color: .red,
                strokeSize: .medium
            )
        )
        XCTAssertEqual(viewModel.recognizedText, "Before mosaic")

        // Drawing a mosaic stroke invalidates pre-redaction text so unmasked secrets aren't sent to AI
        viewModel.addAnnotation(
            .mosaic(
                points: [
                    NormalizedImagePoint(x: 0.2, y: 0.5),
                    NormalizedImagePoint(x: 0.8, y: 0.5)
                ],
                strokeSize: .large
            )
        )
        XCTAssertEqual(viewModel.recognizedText, "")
        XCTAssertEqual(viewModel.ocrPhase, .idle)

        // Pinning exports the annotated image without writing to clipboard
        XCTAssertTrue(viewModel.pinImage())
        XCTAssertEqual(pinner.activePinCount, 1)
        XCTAssertTrue(clipboard.copiedImages.isEmpty)
        XCTAssertTrue(clipboard.copiedTexts.isEmpty)

        // Pinning a second screenshot supports multi-pin desktop comparison
        let secondPinID = try XCTUnwrap(
            pinner.pinScreenshot(pngData: basePNG, pointSize: CGSize(width: 240, height: 140))
        )
        XCTAssertEqual(pinner.activePinCount, 2)

        pinner.closePinnedScreenshot(id: secondPinID)
        XCTAssertEqual(pinner.activePinCount, 1)

        pinner.closeAllPinnedScreenshots()
        XCTAssertEqual(pinner.activePinCount, 0)
    }

    private static func makeSecretBannerPNG(text: String) throws -> Data {
        let width = 800
        let height = 220
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            throw InteractiveScreenshotError.invalidImageData
        }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        text.draw(
            at: NSPoint(x: 80, y: 72),
            withAttributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 72, weight: .bold),
                .foregroundColor: NSColor.black
            ]
        )
        NSGraphicsContext.restoreGraphicsState()

        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            throw InteractiveScreenshotError.invalidImageData
        }
        return pngData
    }
}

private final class SpyClipboardBridge: ScreenshotClipboardWriting {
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

private struct StaticOCRService: OCRServicing {
    let text: String
    func recognizeText(in imageURL: URL) async throws -> OCRResult {
        OCRResult(text: text, observationsCount: 1, languages: ["en-US"])
    }
    func recognizeText(in imageData: Data) async throws -> OCRResult {
        OCRResult(text: text, observationsCount: 1, languages: ["en-US"])
    }
}

private struct EmptyBarcodeService: BarcodeDetecting {
    func detectBarcodes(in imageData: Data) async -> [DetectedBarcode] { [] }
}
