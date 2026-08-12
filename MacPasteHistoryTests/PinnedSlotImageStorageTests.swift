import AppKit
import XCTest

@testable import MacPasteHistory

final class PinnedSlotImageStorageTests: XCTestCase {
    private var temporaryDatabase: TemporaryDatabase!
    private var rootURL: URL!
    private var historyImagesURL: URL!
    private var historyThumbnailsURL: URL!
    private var slotAssetsURL: URL!
    private var repository: PinnedSlotRepository!
    private var imageStorage: PinnedSlotImageStorage!
    private var assignmentService: PinnedSlotImageAssignmentService!

    override func setUpWithError() throws {
        temporaryDatabase = try TemporaryDatabase()
        try MigrationManager(database: temporaryDatabase.connection).migrate()
        rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        historyImagesURL = rootURL.appendingPathComponent("history-images", isDirectory: true)
        historyThumbnailsURL = rootURL.appendingPathComponent("history-thumbnails", isDirectory: true)
        slotAssetsURL = rootURL.appendingPathComponent("PinnedSlots", isDirectory: true)
        repository = PinnedSlotRepository(database: temporaryDatabase.connection)
        imageStorage = PinnedSlotImageStorage(
            rootDirectory: slotAssetsURL,
            sourcePolicy: PinnedSlotImageSourcePolicy(
                historyImagesDirectory: historyImagesURL,
                historyThumbnailsDirectory: historyThumbnailsURL
            )
        )
        assignmentService = PinnedSlotImageAssignmentService(
            repository: repository,
            imageStorage: imageStorage
        )
    }

    override func tearDown() {
        assignmentService = nil
        imageStorage = nil
        repository = nil
        temporaryDatabase?.remove()
        temporaryDatabase = nil
        if let rootURL {
            try? FileManager.default.removeItem(at: rootURL)
        }
        rootURL = nil
        historyImagesURL = nil
        historyThumbnailsURL = nil
        slotAssetsURL = nil
    }

    func testAssignHistoryImage_shouldCreateIndependentSlotOwnedCopiesWithMetadataThatSurviveReopen() throws {
        let source = try makeStoredHistoryImage(width: 31, height: 19)
        let number = try PinnedSlotNumber(validating: 2)

        let assigned = try assignmentService.assignHistoryImage(
            source,
            sourceHistoryID: 72,
            to: number,
            expecting: .empty
        )
        let snapshot = try imageSnapshot(from: assigned)

        XCTAssertNotEqual(snapshot.fileURL.standardizedFileURL, source.fileURL.standardizedFileURL)
        XCTAssertNotEqual(snapshot.thumbnailURL.standardizedFileURL, source.thumbnailURL.standardizedFileURL)
        XCTAssertTrue(snapshot.fileURL.path.hasPrefix(slotAssetsURL.path + "/"))
        XCTAssertTrue(snapshot.thumbnailURL.path.hasPrefix(slotAssetsURL.path + "/"))
        XCTAssertEqual(try Data(contentsOf: snapshot.fileURL), try Data(contentsOf: source.fileURL))
        XCTAssertEqual(snapshot.fileSize, source.fileSize)
        XCTAssertEqual(snapshot.width, 31)
        XCTAssertEqual(snapshot.height, 19)
        XCTAssertEqual(snapshot.format, .png)
        XCTAssertEqual(snapshot.sourceHistoryID, 72)

        try temporaryDatabase.connection.close()
        let reopenedConnection = try DatabaseConnection(databaseURL: temporaryDatabase.url)
        defer { try? reopenedConnection.close() }
        try MigrationManager(database: reopenedConnection).migrate()
        let reopenedRepository = PinnedSlotRepository(database: reopenedConnection)
        let reopened = try XCTUnwrap(reopenedRepository.fetchSlot(number))
        XCTAssertEqual(try imageSnapshot(from: reopened), snapshot)
    }

    func testAssignedImage_whenHistoryFilesAreDeleted_shouldRemainReadable() throws {
        let source = try makeStoredHistoryImage(width: 24, height: 16)
        let sourceData = try Data(contentsOf: source.fileURL)
        let assigned = try assignmentService.assignHistoryImage(
            source,
            sourceHistoryID: 81,
            to: try PinnedSlotNumber(validating: 4),
            expecting: .empty
        )
        let snapshot = try imageSnapshot(from: assigned)

        try FileManager.default.removeItem(at: historyImagesURL)
        try FileManager.default.removeItem(at: historyThumbnailsURL)

        XCTAssertEqual(try Data(contentsOf: snapshot.fileURL), sourceData)
        XCTAssertTrue(FileManager.default.fileExists(atPath: snapshot.thumbnailURL.path))
    }

    func testAssignImage_whenOccupiedSlotIsNotAuthorized_shouldNotCreateAnyNewAsset() throws {
        let number = try PinnedSlotNumber(validating: 5)
        let original = try assignmentService.assignHistoryImage(
            try makeStoredHistoryImage(width: 18, height: 18),
            sourceHistoryID: 91,
            to: number,
            expecting: .empty
        )
        let originalSnapshot = try imageSnapshot(from: original)
        let filesBefore = try managedRegularFiles()

        XCTAssertThrowsError(try assignmentService.assignHistoryImage(
            try makeStoredHistoryImage(width: 20, height: 20),
            sourceHistoryID: 92,
            to: number,
            expecting: .empty
        ))

        XCTAssertEqual(try repository.fetchSlot(number), original)
        XCTAssertEqual(try managedRegularFiles(), filesBefore)
        XCTAssertTrue(FileManager.default.fileExists(atPath: originalSnapshot.fileURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: originalSnapshot.thumbnailURL.path))
    }

    func testReplaceImage_whenCommitSucceeds_shouldDeleteSupersededAssetsOnlyAfterRowChanges() throws {
        let number = try PinnedSlotNumber(validating: 6)
        let original = try assignmentService.assignHistoryImage(
            try makeStoredHistoryImage(width: 12, height: 12),
            sourceHistoryID: 101,
            to: number,
            expecting: .empty
        )
        let oldSnapshot = try imageSnapshot(from: original)

        let replacement = try assignmentService.assignHistoryImage(
            try makeStoredHistoryImage(width: 28, height: 17),
            sourceHistoryID: 102,
            to: number,
            expecting: .occupied(revision: original.revision)
        )
        let newSnapshot = try imageSnapshot(from: replacement)

        XCTAssertFalse(FileManager.default.fileExists(atPath: oldSnapshot.fileURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: oldSnapshot.thumbnailURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: newSnapshot.fileURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: newSnapshot.thumbnailURL.path))
        XCTAssertEqual(try repository.fetchSlot(number), replacement)
    }

    func testReplaceImage_whenDatabaseWriteFails_shouldPreserveOldRowAndAssetsAndRemoveStagedFiles() throws {
        let number = try PinnedSlotNumber(validating: 7)
        let original = try assignmentService.assignHistoryImage(
            try makeStoredHistoryImage(width: 13, height: 13),
            sourceHistoryID: 111,
            to: number,
            expecting: .empty
        )
        let oldSnapshot = try imageSnapshot(from: original)
        let filesBefore = try managedRegularFiles()
        try temporaryDatabase.connection.execute(
            """
            CREATE TRIGGER reject_pinned_slot_update
            BEFORE UPDATE ON pinned_slots
            BEGIN
                SELECT RAISE(ABORT, 'fixture database write failure');
            END;
            """
        )

        XCTAssertThrowsError(try assignmentService.assignHistoryImage(
            try makeStoredHistoryImage(width: 30, height: 21),
            sourceHistoryID: 112,
            to: number,
            expecting: .occupied(revision: original.revision)
        ))

        XCTAssertEqual(try repository.fetchSlot(number), original)
        XCTAssertEqual(try managedRegularFiles(), filesBefore)
        XCTAssertTrue(FileManager.default.fileExists(atPath: oldSnapshot.fileURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: oldSnapshot.thumbnailURL.path))
        XCTAssertTrue(try stagingDirectoryIsEmptyOrAbsent())
    }

    func testPromote_whenFinalAssetDestinationCannotBeCreated_shouldCleanStagedFiles() throws {
        let source = try makeStoredHistoryImage(width: 17, height: 11)
        let staged = try imageStorage.stageCopy(of: source, sourceHistoryID: 121)
        let blockingURL = slotAssetsURL
            .appendingPathComponent("assets", isDirectory: true)
            .appendingPathComponent(staged.identifier.uuidString, isDirectory: false)
        try Data("not a directory".utf8).write(to: blockingURL, options: .atomic)

        XCTAssertThrowsError(try imageStorage.promote(staged))

        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.fileURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.thumbnailURL.path))
        XCTAssertTrue(try stagingDirectoryIsEmptyOrAbsent())
    }

    func testClearAndClearAll_shouldRemoveOnlyCorrespondingSlotOwnedAssets() throws {
        let firstNumber = try PinnedSlotNumber(validating: 1)
        let secondNumber = try PinnedSlotNumber(validating: 9)
        let first = try assignmentService.assignHistoryImage(
            try makeStoredHistoryImage(width: 10, height: 10),
            sourceHistoryID: 131,
            to: firstNumber,
            expecting: .empty
        )
        let second = try assignmentService.assignHistoryImage(
            try makeStoredHistoryImage(width: 11, height: 11),
            sourceHistoryID: 132,
            to: secondNumber,
            expecting: .empty
        )
        let firstSnapshot = try imageSnapshot(from: first)
        let secondSnapshot = try imageSnapshot(from: second)

        try assignmentService.clear(firstNumber)

        XCTAssertFalse(FileManager.default.fileExists(atPath: firstSnapshot.fileURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: firstSnapshot.thumbnailURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: secondSnapshot.fileURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: secondSnapshot.thumbnailURL.path))

        try assignmentService.clearAll()

        XCTAssertNil(try repository.fetchSlot(secondNumber))
        XCTAssertFalse(FileManager.default.fileExists(atPath: secondSnapshot.fileURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: secondSnapshot.thumbnailURL.path))
    }

    func testClear_whenDatabaseDeleteFails_shouldRestoreRowAndQuarantinedAssets() throws {
        let number = try PinnedSlotNumber(validating: 3)
        let assigned = try assignmentService.assignHistoryImage(
            try makeStoredHistoryImage(width: 14, height: 9),
            sourceHistoryID: 133,
            to: number,
            expecting: .empty
        )
        let snapshot = try imageSnapshot(from: assigned)
        try temporaryDatabase.connection.execute(
            """
            CREATE TRIGGER reject_pinned_slot_delete
            BEFORE DELETE ON pinned_slots
            BEGIN
                SELECT RAISE(ABORT, 'fixture database delete failure');
            END;
            """
        )

        XCTAssertThrowsError(try assignmentService.clear(number))

        XCTAssertEqual(try repository.fetchSlot(number), assigned)
        XCTAssertTrue(FileManager.default.fileExists(atPath: snapshot.fileURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: snapshot.thumbnailURL.path))
    }

    func testStageCopy_whenSourceEscapesDeclaredHistoryRootsOrIsNotRegularFile_shouldRejectWithoutAssets() throws {
        let source = try makeStoredHistoryImage(width: 15, height: 15)
        let outsideURL = rootURL.appendingPathComponent("outside.png")
        try Data(contentsOf: source.fileURL).write(to: outsideURL, options: .atomic)
        let escaped = StoredClipboardImage(
            fileURL: outsideURL,
            thumbnailURL: source.thumbnailURL,
            contentHash: source.contentHash,
            fileSize: source.fileSize,
            width: source.width,
            height: source.height,
            format: source.format
        )
        XCTAssertThrowsError(try imageStorage.stageCopy(
            of: escaped,
            sourceHistoryID: 141
        ))

        try FileManager.default.removeItem(at: source.fileURL)
        try FileManager.default.createDirectory(at: source.fileURL, withIntermediateDirectories: true)
        XCTAssertThrowsError(try imageStorage.stageCopy(
            of: source,
            sourceHistoryID: 142
        ))

        let symlinkURL = historyImagesURL.appendingPathComponent("escaped-link.png")
        try FileManager.default.removeItem(at: source.fileURL)
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: outsideURL)
        let symlinkSource = StoredClipboardImage(
            fileURL: symlinkURL,
            thumbnailURL: source.thumbnailURL,
            contentHash: source.contentHash,
            fileSize: try Data(contentsOf: outsideURL).count,
            width: source.width,
            height: source.height,
            format: source.format
        )
        XCTAssertThrowsError(try imageStorage.stageCopy(
            of: symlinkSource,
            sourceHistoryID: 143
        ))
        XCTAssertTrue(try managedRegularFiles().isEmpty)
    }

    func testStageCopy_whenDeclaredSizeDoesNotMatchSource_shouldRejectWithoutAssets() throws {
        let source = try makeStoredHistoryImage(width: 16, height: 12)
        let mismatched = StoredClipboardImage(
            fileURL: source.fileURL,
            thumbnailURL: source.thumbnailURL,
            contentHash: source.contentHash,
            fileSize: source.fileSize + 1,
            width: source.width,
            height: source.height,
            format: source.format
        )

        XCTAssertThrowsError(try imageStorage.stageCopy(of: mismatched, sourceHistoryID: 144))
        XCTAssertTrue(try managedRegularFiles().isEmpty)
    }

    func testStageCopy_whenSourceChangesAfterValidation_shouldStageOnlyTheValidatedBytes() throws {
        let source = try makeStoredHistoryImage(width: 22, height: 13)
        let validatedOriginal = try Data(contentsOf: source.fileURL)
        let invalidReplacement = Data("replacement after validation".utf8)
        imageStorage = PinnedSlotImageStorage(
            rootDirectory: slotAssetsURL,
            sourcePolicy: PinnedSlotImageSourcePolicy(
                historyImagesDirectory: historyImagesURL,
                historyThumbnailsDirectory: historyThumbnailsURL
            ),
            afterSourceValidation: {
                try invalidReplacement.write(to: source.fileURL, options: .atomic)
            }
        )

        let staged = try imageStorage.stageCopy(of: source, sourceHistoryID: 145)

        XCTAssertEqual(try Data(contentsOf: staged.fileURL), validatedOriginal)
        XCTAssertNotEqual(try Data(contentsOf: staged.fileURL), invalidReplacement)
    }

    private func makeStoredHistoryImage(width: Int, height: Int) throws -> StoredClipboardImage {
        let candidate = try makeCandidate(width: width, height: height)
        return try ImageStorageService(
            imagesDirectory: historyImagesURL,
            thumbnailsDirectory: historyThumbnailsURL
        ).storeImage(candidate)
    }

    private func makeCandidate(width: Int, height: Int) throws -> ClipboardImageCandidate {
        let image = NSImage(size: NSSize(width: width, height: height))
        image.lockFocus()
        NSColor.systemTeal.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        image.unlockFocus()
        guard let tiffData = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData),
              let pngData = bitmap.representation(using: .png, properties: [:]) else {
            throw PinnedSlotImageStorageTestError.encodingFailed
        }
        return ClipboardImageCandidate(pngData: pngData, width: width, height: height, format: .png)
    }

    private func imageSnapshot(from slot: PinnedSlot) throws -> PinnedSlotImageSnapshot {
        guard case let .image(snapshot)? = slot.snapshot else {
            throw PinnedSlotImageStorageTestError.missingImageSnapshot
        }
        return snapshot
    }

    private func managedRegularFiles() throws -> Set<String> {
        guard FileManager.default.fileExists(atPath: slotAssetsURL.path) else {
            return []
        }
        let keys: Set<URLResourceKey> = [.isRegularFileKey]
        guard let enumerator = FileManager.default.enumerator(
            at: slotAssetsURL,
            includingPropertiesForKeys: Array(keys)
        ) else {
            return []
        }
        var paths: Set<String> = []
        for case let url as URL in enumerator {
            if try url.resourceValues(forKeys: keys).isRegularFile == true {
                paths.insert(url.standardizedFileURL.path)
            }
        }
        return paths
    }

    private func stagingDirectoryIsEmptyOrAbsent() throws -> Bool {
        let stagingURL = slotAssetsURL.appendingPathComponent("staging", isDirectory: true)
        guard FileManager.default.fileExists(atPath: stagingURL.path) else {
            return true
        }
        return try FileManager.default.contentsOfDirectory(atPath: stagingURL.path).isEmpty
    }
}

private enum PinnedSlotImageStorageTestError: Error {
    case encodingFailed
    case missingImageSnapshot
}
