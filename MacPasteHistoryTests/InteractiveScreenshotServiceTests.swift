import AppKit
import CoreImage
import XCTest
@testable import MacPasteHistory

final class InteractiveScreenshotServiceTests: XCTestCase {
    func testCaptureInteractiveSelectionDecodesPNGAndDeletesTemporaryFile() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("ScreenshotTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let samplePNG = try Self.makeSamplePNGData(width: 160, height: 90)
        let runner = StubScreenCaptureRunner { outputURL in
            try samplePNG.write(to: outputURL)
            return 0
        }

        let service = InteractiveScreenshotService(
            runner: runner,
            baseTemporaryDirectory: tempRoot
        )
        let result = try await service.captureInteractiveSelection()

        guard case .captured(let payload) = result else {
            return XCTFail("Expected .captured payload, got \(result)")
        }
        XCTAssertEqual(payload.pixelWidth, 160)
        XCTAssertEqual(payload.pixelHeight, 90)
        XCTAssertNotNil(payload.makeNSImage())
        if let capturedOutputURL = runner.lastOutputURL {
            XCTAssertFalse(
                FileManager.default.fileExists(atPath: capturedOutputURL.path),
                "Temporary screenshot file must be deleted immediately after decoding"
            )
        } else {
            XCTFail("Expected runner to receive outputURL")
        }
    }

    func testCaptureInteractiveSelectionTreatsMissingFileWithStatusZeroOrOneAsCancelled() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("ScreenshotCancelTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        for status in [Int32(0), Int32(1)] {
            let runner = StubScreenCaptureRunner { _ in status }
            let service = InteractiveScreenshotService(runner: runner, baseTemporaryDirectory: tempRoot)
            let result = try await service.captureInteractiveSelection()
            XCTAssertEqual(result, .cancelled)
        }
    }

    func testCaptureInteractiveSelectionThrowsOnCorruptPNGAndCleansUpTempFile() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("ScreenshotCorruptTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let runner = StubScreenCaptureRunner { outputURL in
            try Data("corrupt".utf8).write(to: outputURL)
            return 0
        }
        let service = InteractiveScreenshotService(runner: runner, baseTemporaryDirectory: tempRoot)

        do {
            _ = try await service.captureInteractiveSelection()
            XCTFail("Expected invalidImageData error")
        } catch let error as InteractiveScreenshotError {
            XCTAssertEqual(error, .invalidImageData)
        }
        if let capturedOutputURL = runner.lastOutputURL {
            XCTAssertFalse(FileManager.default.fileExists(atPath: capturedOutputURL.path))
        }
    }

    func testScreenRecordingPermissionServiceForwardsCheckAndOpensPrivacyPane() {
        let opener = RecordingURLOpener()
        let checker = StubScreenRecordingChecker(preflight: false, requestResult: true)
        let service = ScreenRecordingPermissionService(
            permissionChecker: checker,
            settingsOpener: opener
        )

        XCTAssertFalse(service.hasScreenRecordingPermission)
        XCTAssertTrue(service.requestPermission())
        service.openSystemSettings()
        XCTAssertEqual(opener.openedURLs, [ScreenRecordingPermissionService.systemSettingsURL].compactMap { $0 })
    }

    func testBarcodeDetectionRecognizesQRCodeAndFiltersUnsafeURLSchemes() async throws {
        let qrPNG = try Self.makeQRCodePNGData(payload: "https://github.com/peibinliang/MacPasteHistory")
        let barcodes = await BarcodeDetectionService().detectBarcodes(in: qrPNG)

        XCTAssertEqual(barcodes.map(\.payload), ["https://github.com/peibinliang/MacPasteHistory"])
        XCTAssertEqual(
            barcodes.first?.openableWebURL,
            URL(string: "https://github.com/peibinliang/MacPasteHistory")
        )

        let unsafeJS = DetectedBarcode(payload: "javascript:alert(1)", symbology: "VNBarcodeSymbologyQR")
        let unsafeFile = DetectedBarcode(payload: "file:///etc/passwd", symbology: "VNBarcodeSymbologyQR")
        let plainText = DetectedBarcode(payload: "INV-2026-0091", symbology: "VNBarcodeSymbologyQR")
        XCTAssertNil(unsafeJS.openableWebURL)
        XCTAssertNil(unsafeFile.openableWebURL)
        XCTAssertNil(plainText.openableWebURL)
    }

    func testOCRServiceRecognizesInMemoryPNGDataDirectly() async throws {
        let textPNG = try Self.makeRenderedTextPNG("MACPASTE 2026")
        let result = try await OCRService().recognizeText(in: textPNG)
        XCTAssertTrue(result.text.uppercased().contains("MACPASTE"))
    }

    func testCursorSelectionSamplerRecordsDragRectAndHonors1xExternalDisplayBackingScale() throws {
        var sampler = CursorSelectionSampler()
        sampler.recordSample(point: CGPoint(x: -2_062, y: 1_815), isPrimaryButtonPressed: false)
        sampler.recordSample(point: CGPoint(x: -2_062, y: 1_815), isPrimaryButtonPressed: true)
        sampler.recordSample(point: CGPoint(x: -1_800, y: 1_780), isPrimaryButtonPressed: true)
        sampler.recordSample(point: CGPoint(x: -1_574, y: 1_743), isPrimaryButtonPressed: false)

        let hint = try XCTUnwrap(sampler.buildHint { point in
            XCTAssertEqual(point.x, -1_574, accuracy: 0.5)
            XCTAssertEqual(point.y, 1_743, accuracy: 0.5)
            return (displayID: 3, backingScaleFactor: 1.0)
        })
        XCTAssertEqual(hint.displayID, 3)
        XCTAssertEqual(hint.backingScaleFactor, 1.0)
        let dragRect = try XCTUnwrap(hint.dragAppKitRect)
        XCTAssertEqual(dragRect.origin.x, -2_062, accuracy: 0.5)
        XCTAssertEqual(dragRect.origin.y, 1_743, accuracy: 0.5)
        XCTAssertEqual(dragRect.width, 488, accuracy: 0.5)
        XCTAssertEqual(dragRect.height, 72, accuracy: 0.5)

        // Even if PNG carries high physical DPI (e.g., 144 DPI on a 28-inch 4K 1x display),
        // decodePayload must prioritize the screen's real 1.0 backingScaleFactor.
        let hiDPIPNG = try Self.makeHighDPI1xPNGData(width: 488, height: 72)
        let decoded = try XCTUnwrap(InteractiveScreenshotService.decodePayload(from: hiDPIPNG, selectionHint: hint))
        XCTAssertEqual(decoded.pointSize.width, 488, accuracy: 0.5)
        XCTAssertEqual(decoded.pointSize.height, 72, accuracy: 0.5)
    }

    private static func makeHighDPI1xPNGData(width: Int, height: Int) throws -> Data {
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
        // Setting size smaller than pixelsWide simulates 144 DPI metadata inside PNG
        rep.size = NSSize(width: width / 2, height: height / 2)
        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            throw InteractiveScreenshotError.invalidImageData
        }
        return pngData
    }

    static func makeSamplePNGData(width: Int, height: Int) throws -> Data {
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
        NSColor.systemBlue.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        NSGraphicsContext.restoreGraphicsState()

        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            throw InteractiveScreenshotError.invalidImageData
        }
        return pngData
    }

    private static func makeQRCodePNGData(payload: String) throws -> Data {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else {
            throw InteractiveScreenshotError.invalidImageData
        }
        filter.setValue(Data(payload.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let outputImage = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)) else {
            throw InteractiveScreenshotError.invalidImageData
        }
        let rep = NSCIImageRep(ciImage: outputImage)
        let nsImage = NSImage(size: rep.size)
        nsImage.addRepresentation(rep)
        guard let tiffData = nsImage.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData),
              let pngData = bitmap.representation(using: .png, properties: [:]) else {
            throw InteractiveScreenshotError.invalidImageData
        }
        return pngData
    }

    private static func makeRenderedTextPNG(_ text: String) throws -> Data {
        let size = NSSize(width: 900, height: 240)
        let image = NSImage(size: size)
        image.lockFocus()
        NSColor.white.setFill()
        NSRect(origin: .zero, size: size).fill()
        text.draw(
            at: NSPoint(x: 60, y: 70),
            withAttributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 84, weight: .bold),
                .foregroundColor: NSColor.black
            ]
        )
        image.unlockFocus()
        guard let tiffData = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData),
              let pngData = bitmap.representation(using: .png, properties: [:]) else {
            throw InteractiveScreenshotError.invalidImageData
        }
        return pngData
    }
}

private final class StubScreenCaptureRunner: ScreenCaptureProcessRunning, @unchecked Sendable {
    private(set) var lastOutputURL: URL?
    private let handler: @Sendable (URL) throws -> Int32

    init(handler: @escaping @Sendable (URL) throws -> Int32) {
        self.handler = handler
    }

    func runInteractiveCapture(outputURL: URL) async throws -> Int32 {
        lastOutputURL = outputURL
        return try handler(outputURL)
    }
}

private struct StubScreenRecordingChecker: ScreenRecordingPermissionChecking {
    let preflight: Bool
    let requestResult: Bool

    func preflightAccess() -> Bool { preflight }
    func requestAccess() -> Bool { requestResult }
}

private final class RecordingURLOpener: AccessibilitySettingsOpening {
    private(set) var openedURLs: [URL] = []
    func open(_ url: URL) {
        openedURLs.append(url)
    }
}
