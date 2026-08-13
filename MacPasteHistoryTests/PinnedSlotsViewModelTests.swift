import AppKit
import XCTest

@testable import MacPasteHistory

@MainActor
final class PinnedSlotsViewModelTests: XCTestCase {
    private var temporary: TemporaryDatabase!
    private var repository: PinnedSlotRepository!
    private var rootURL: URL!
    private var historyImagesURL: URL!
    private var historyThumbnailsURL: URL!
    private var slotAssetsURL: URL!
    private var viewModel: PinnedSlotsViewModel!

    override func setUpWithError() throws {
        temporary = try TemporaryDatabase()
        try MigrationManager(database: temporary.connection).migrate()
        repository = PinnedSlotRepository(database: temporary.connection)
        rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        historyImagesURL = rootURL.appendingPathComponent("history-images", isDirectory: true)
        historyThumbnailsURL = rootURL.appendingPathComponent("history-thumbnails", isDirectory: true)
        slotAssetsURL = rootURL.appendingPathComponent("PinnedSlots", isDirectory: true)
        let imageStorage = PinnedSlotImageStorage(
            rootDirectory: slotAssetsURL,
            sourcePolicy: PinnedSlotImageSourcePolicy(
                historyImagesDirectory: historyImagesURL,
                historyThumbnailsDirectory: historyThumbnailsURL
            )
        )
        viewModel = PinnedSlotsViewModel(
            repository: repository,
            imageAssignmentService: PinnedSlotImageAssignmentService(
                repository: repository,
                imageStorage: imageStorage
            ),
            requestFactory: PinnedSlotPasteRequestFactory(
                repository: repository,
                managedAssetsDirectory: slotAssetsURL.appendingPathComponent("assets", isDirectory: true)
            )
        )
    }

    override func tearDown() {
        viewModel = nil
        repository = nil
        temporary?.remove()
        temporary = nil
        if let rootURL {
            try? FileManager.default.removeItem(at: rootURL)
        }
        rootURL = nil
        historyImagesURL = nil
        historyThumbnailsURL = nil
        slotAssetsURL = nil
    }

    func testLoad_shouldPublishNineOrderedSlotsIncludingEmptyStates() async {
        await viewModel.load()

        XCTAssertEqual(viewModel.slots.map(\.number.rawValue), Array(1...9))
        XCTAssertTrue(viewModel.slots.allSatisfy { $0.snapshot == nil })
        XCTAssertNil(viewModel.feedback)
    }

    func testAssignHistoryText_shouldStoreIndependentSnapshotAndPublishTypedFeedback() async throws {
        let item = historyTextItem(id: 41, text: "history text")
        let number = try PinnedSlotNumber(validating: 2)

        await viewModel.assign(historyItem: item, to: number)

        XCTAssertEqual(
            try repository.fetchSlot(number)?.snapshot,
            .text("history text", sourceHistoryID: 41)
        )
        XCTAssertEqual(viewModel.feedback, .assigned(number))
        XCTAssertNil(viewModel.pendingReplacement)
    }

    func testAssignHistoryImage_shouldUseSlotOwnedImageAssignmentService() async throws {
        let stored = try makeStoredHistoryImage()
        let item = historyImageItem(id: 51, image: stored)
        let number = try PinnedSlotNumber(validating: 3)

        await viewModel.assign(historyItem: item, to: number)

        let slot = try XCTUnwrap(repository.fetchSlot(number))
        guard case let .image(snapshot)? = slot.snapshot else {
            XCTFail("Expected image snapshot")
            return
        }
        XCTAssertNotEqual(snapshot.fileURL.standardizedFileURL, stored.fileURL.standardizedFileURL)
        XCTAssertTrue(snapshot.fileURL.path.hasPrefix(slotAssetsURL.path + "/"))
        XCTAssertEqual(snapshot.sourceHistoryID, item.id)
        XCTAssertEqual(viewModel.feedback, .assigned(number))
    }

    func testAssignHistoryImage_whenImageExceedsSlotLimit_shouldExposeSpecificFailure() async throws {
        let stored = try makeStoredHistoryImage()
        let number = try PinnedSlotNumber(validating: 3)
        let constrainedStorage = PinnedSlotImageStorage(
            rootDirectory: slotAssetsURL,
            sourcePolicy: PinnedSlotImageSourcePolicy(
                historyImagesDirectory: historyImagesURL,
                historyThumbnailsDirectory: historyThumbnailsURL
            ),
            maxImageSizeInBytesProvider: { 0 }
        )
        let constrainedViewModel = PinnedSlotsViewModel(
            repository: repository,
            imageAssignmentService: PinnedSlotImageAssignmentService(
                repository: repository,
                imageStorage: constrainedStorage
            ),
            requestFactory: PinnedSlotPasteRequestFactory(
                repository: repository,
                managedAssetsDirectory: slotAssetsURL.appendingPathComponent("assets", isDirectory: true)
            )
        )

        await constrainedViewModel.assign(
            historyItem: historyImageItem(id: 52, image: stored),
            to: number
        )

        XCTAssertNotEqual(constrainedViewModel.feedback, .failed(.operationFailed))
        XCTAssertNil(try repository.fetchSlot(number))
    }

    func testAssignCustomText_whenBlank_shouldRejectWithoutPendingReplacementOrSensitiveFeedback() async throws {
        let number = try PinnedSlotNumber(validating: 4)

        await viewModel.assignCustomText(" \n\t ", to: number)

        XCTAssertNil(try repository.fetchSlot(number))
        XCTAssertNil(viewModel.pendingReplacement)
        XCTAssertEqual(viewModel.feedback, .failed(.invalidCustomText))
    }

    func testAssignCustomText_whenValid_shouldNormalizeAndStoreSnapshot() async throws {
        let number = try PinnedSlotNumber(validating: 5)

        await viewModel.assignCustomText("  reusable text \n", to: number)

        XCTAssertEqual(try repository.fetchSlot(number)?.snapshot, .customText("reusable text"))
        XCTAssertEqual(viewModel.feedback, .assigned(number))
    }

    func testAssignOccupiedSlot_shouldPublishPendingConfirmationWithoutChangingExistingSnapshot() async throws {
        let number = try PinnedSlotNumber(validating: 6)
        let original = try repository.assign(.customText("original"), to: number, expecting: .empty)

        await viewModel.assignCustomText("replacement", to: number)

        XCTAssertEqual(try repository.fetchSlot(number), original)
        XCTAssertEqual(viewModel.pendingReplacement?.number, number)
        XCTAssertEqual(viewModel.pendingReplacement?.expectedRevision, original.revision)
        XCTAssertNil(viewModel.feedback)
    }

    func testCancelReplacement_shouldPreserveOriginalAndClearPendingState() async throws {
        let number = try PinnedSlotNumber(validating: 7)
        let original = try repository.assign(.customText("original"), to: number, expecting: .empty)
        await viewModel.assignCustomText("replacement", to: number)

        viewModel.cancelPendingReplacement()

        XCTAssertNil(viewModel.pendingReplacement)
        XCTAssertEqual(try repository.fetchSlot(number), original)
        XCTAssertEqual(viewModel.feedback, .replacementCancelled(number))
    }

    func testConfirmReplacement_shouldUseCapturedRevisionCASAndRefreshPublishedSlot() async throws {
        let number = try PinnedSlotNumber(validating: 8)
        let original = try repository.assign(.customText("original"), to: number, expecting: .empty)
        await viewModel.assignCustomText("replacement", to: number)

        await viewModel.confirmPendingReplacement()

        let replaced = try XCTUnwrap(repository.fetchSlot(number))
        XCTAssertEqual(replaced.snapshot, .customText("replacement"))
        XCTAssertEqual(replaced.revision, original.revision + 1)
        XCTAssertEqual(viewModel.slots.first { $0.number == number }, replaced)
        XCTAssertNil(viewModel.pendingReplacement)
        XCTAssertEqual(viewModel.feedback, .assigned(number))
    }

    func testConfirmHistoryTextReplacementOfImage_shouldDeleteSupersededSlotAssets() async throws {
        let number = try PinnedSlotNumber(validating: 8)
        await viewModel.assign(
            historyItem: historyImageItem(id: 801, image: try makeStoredHistoryImage()),
            to: number
        )
        let original = try XCTUnwrap(repository.fetchSlot(number))
        guard case let .image(image)? = original.snapshot else {
            return XCTFail("Expected original image snapshot")
        }
        await viewModel.assign(historyItem: historyTextItem(id: 802, text: "replacement"), to: number)

        await viewModel.confirmPendingReplacement()

        XCTAssertEqual(try repository.fetchSlot(number)?.snapshot, .text("replacement", sourceHistoryID: 802))
        XCTAssertFalse(FileManager.default.fileExists(atPath: image.fileURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: image.thumbnailURL.path))
    }

    func testConfirmCustomTextReplacementOfImage_shouldDeleteSupersededSlotAssets() async throws {
        let number = try PinnedSlotNumber(validating: 7)
        await viewModel.assign(
            historyItem: historyImageItem(id: 701, image: try makeStoredHistoryImage()),
            to: number
        )
        let original = try XCTUnwrap(repository.fetchSlot(number))
        guard case let .image(image)? = original.snapshot else {
            return XCTFail("Expected original image snapshot")
        }
        await viewModel.assignCustomText("replacement", to: number)

        await viewModel.confirmPendingReplacement()

        XCTAssertEqual(try repository.fetchSlot(number)?.snapshot, .customText("replacement"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: image.fileURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: image.thumbnailURL.path))
    }

    func testConfirmReplacement_whenRevisionBecameStale_shouldPreserveCurrentAndExposeTypedFailure() async throws {
        let number = try PinnedSlotNumber(validating: 9)
        let original = try repository.assign(.customText("original"), to: number, expecting: .empty)
        await viewModel.assignCustomText("pending", to: number)
        let current = try repository.assign(
            .customText("newer"),
            to: number,
            expecting: .occupied(revision: original.revision)
        )

        await viewModel.confirmPendingReplacement()

        XCTAssertEqual(try repository.fetchSlot(number), current)
        XCTAssertNil(viewModel.pendingReplacement)
        XCTAssertEqual(viewModel.feedback, .failed(.staleReplacement(number)))
    }

    func testClear_shouldRemoveOnlySelectedSlotAndPublishTypedFeedback() async throws {
        let first = try PinnedSlotNumber(validating: 1)
        let second = try PinnedSlotNumber(validating: 2)
        _ = try repository.assign(.customText("first"), to: first, expecting: .empty)
        _ = try repository.assign(.customText("second"), to: second, expecting: .empty)
        await viewModel.load()

        await viewModel.clear(first)

        XCTAssertNil(try repository.fetchSlot(first))
        XCTAssertNotNil(try repository.fetchSlot(second))
        XCTAssertEqual(viewModel.feedback, .cleared(first))
    }

    func testPasteRequest_shouldRouteTextAndImageThroughFactoryWithoutRecordingUsage() async throws {
        let textNumber = try PinnedSlotNumber(validating: 1)
        await viewModel.assignCustomText("copy me", to: textNumber)
        let textRequest = try await viewModel.pasteRequest(for: textNumber)
        XCTAssertEqual(
            textRequest,
            PasteRequest(payload: .text("copy me"), source: .pinnedSlot(textNumber))
        )

        let stored = try makeStoredHistoryImage()
        let imageNumber = try PinnedSlotNumber(validating: 2)
        await viewModel.assign(historyItem: historyImageItem(id: 61, image: stored), to: imageNumber)
        let imageRequest = try await viewModel.pasteRequest(for: imageNumber)
        guard case .image(let imageData) = imageRequest.payload else {
            XCTFail("Expected image payload")
            return
        }
        XCTAssertFalse(imageData.isEmpty)
        XCTAssertEqual(imageRequest.source, .pinnedSlot(imageNumber))
        XCTAssertEqual(try repository.fetchSlot(textNumber)?.usage, .zero)
        XCTAssertEqual(try repository.fetchSlot(imageNumber)?.usage, .zero)
    }

    private func historyTextItem(id: Int64, text: String) -> ClipboardHistoryItem {
        ClipboardHistoryItem(
            id: id,
            contentType: .text,
            textContent: text,
            filePath: nil,
            thumbnailPath: nil,
            sourceApp: "Fixture App",
            sourceBundleID: "com.example.fixture",
            contentHash: "text-\(id)",
            textLength: text.count,
            fileSize: nil,
            imageWidth: nil,
            imageHeight: nil,
            imageFormat: nil,
            isFavorite: false,
            isSensitive: false,
            createdAt: .distantPast,
            updatedAt: .distantPast
        )
    }

    private func historyImageItem(id: Int64, image: StoredClipboardImage) -> ClipboardHistoryItem {
        ClipboardHistoryItem(
            id: id,
            contentType: .image,
            textContent: "",
            filePath: image.fileURL.path,
            thumbnailPath: image.thumbnailURL.path,
            sourceApp: "Fixture App",
            sourceBundleID: "com.example.fixture",
            contentHash: image.contentHash,
            textLength: 0,
            fileSize: image.fileSize,
            imageWidth: image.width,
            imageHeight: image.height,
            imageFormat: image.format,
            isFavorite: false,
            isSensitive: false,
            createdAt: .distantPast,
            updatedAt: .distantPast
        )
    }

    private func makeStoredHistoryImage() throws -> StoredClipboardImage {
        let image = NSImage(size: NSSize(width: 20, height: 12))
        image.lockFocus()
        NSColor.systemOrange.setFill()
        NSRect(x: 0, y: 0, width: 20, height: 12).fill()
        image.unlockFocus()
        guard let tiffData = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData),
              let pngData = bitmap.representation(using: .png, properties: [:]) else {
            throw PinnedSlotsViewModelTestError.imageEncodingFailed
        }
        return try ImageStorageService(
            imagesDirectory: historyImagesURL,
            thumbnailsDirectory: historyThumbnailsURL
        ).storeImage(ClipboardImageCandidate(pngData: pngData, width: 20, height: 12, format: .png))
    }
}

private enum PinnedSlotsViewModelTestError: Error {
    case imageEncodingFailed
}
