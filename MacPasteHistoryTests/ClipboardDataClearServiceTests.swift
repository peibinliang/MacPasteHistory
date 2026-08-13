import AppKit
import SQLite3
import XCTest
@testable import MacPasteHistory

final class ClipboardDataClearServiceTests: XCTestCase {
    private var databaseURL: URL!
    private var database: DatabaseConnection!
    private var repository: ClipboardHistoryRepository!
    private var imageRootURL: URL!
    private var imagesURL: URL!
    private var thumbnailsURL: URL!
    private var imageStorageService: ImageStorageService!
    private var pinnedRootURL: URL!
    private var pinnedRepository: PinnedSlotRepository!
    private var pinnedImageStorage: PinnedSlotImageStorage!
    private var tagRepository: HistoryTagRepository!
    private var collectionRepository: SmartCollectionRepository!

    override func setUpWithError() throws {
        try super.setUpWithError()
        databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("sqlite")
        database = try DatabaseConnection(databaseURL: databaseURL)
        try MigrationManager(database: database).migrate()
        repository = ClipboardHistoryRepository(database: database)
        imageRootURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        imagesURL = imageRootURL.appendingPathComponent("images", isDirectory: true)
        thumbnailsURL = imageRootURL.appendingPathComponent("thumbnails", isDirectory: true)
        imageStorageService = ImageStorageService(imagesDirectory: imagesURL, thumbnailsDirectory: thumbnailsURL)
        pinnedRootURL = imageRootURL.appendingPathComponent("PinnedSlots", isDirectory: true)
        pinnedRepository = PinnedSlotRepository(database: database)
        pinnedImageStorage = PinnedSlotImageStorage(
            rootDirectory: pinnedRootURL,
            sourcePolicy: PinnedSlotImageSourcePolicy(
                historyImagesDirectory: imagesURL,
                historyThumbnailsDirectory: thumbnailsURL
            )
        )
        tagRepository = HistoryTagRepository(database: database)
        collectionRepository = SmartCollectionRepository(database: database)
    }

    override func tearDownWithError() throws {
        collectionRepository = nil
        tagRepository = nil
        pinnedImageStorage = nil
        pinnedRepository = nil
        pinnedRootURL = nil
        imageStorageService = nil
        try? FileManager.default.removeItem(at: imageRootURL)
        imageRootURL = nil
        thumbnailsURL = nil
        imagesURL = nil
        repository = nil
        try database?.close()
        database = nil
        if let databaseURL {
            try? FileManager.default.removeItem(at: databaseURL)
        }
        databaseURL = nil
        try super.tearDownWithError()
    }

    func testClearAllData_shouldDeleteDatabaseRecordsAndImageFiles() throws {
        let textItem = try repository.saveText("clear all text", sourceApp: nil, sourceBundleID: nil)
        let imageItem = try saveImageRecord()
        let tag = try tagRepository.createOrReuseTag(named: "Clear Me")
        try tagRepository.attachTag(id: tag.id, toHistoryID: textItem.id)
        _ = try collectionRepository.create(name: "Clear Collection", query: "fav:true")
        let filePath = try XCTUnwrap(imageItem.filePath)
        let thumbnailPath = try XCTUnwrap(imageItem.thumbnailPath)
        let service = ClipboardDataClearService(
            repository: repository,
            imageStorageService: imageStorageService,
            aiTokenUsageRepository: AITokenUsageRepository(database: database)
        )

        let usageRepository = AITokenUsageRepository(database: database)
        try usageRepository.insert(AITokenUsageRecord(
            requestID: "clear-usage",
            provider: "deepseek",
            modelIdentifier: "deepseek-v4-flash",
            inputTokens: 4,
            outputTokens: 2,
            totalTokens: 6,
            cachedInputTokens: nil,
            createdAt: Date()
        ))
        let usageChange = expectation(forNotification: .aiTokenUsageDidChange, object: nil)

        try service.clearAllData()
        wait(for: [usageChange], timeout: 1)

        XCTAssertTrue(try repository.fetchHistory(query: HistoryQuery()).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: filePath))
        XCTAssertFalse(FileManager.default.fileExists(atPath: thumbnailPath))
        XCTAssertTrue((try FileManager.default.contentsOfDirectory(atPath: imagesURL.path)).isEmpty)
        XCTAssertTrue((try FileManager.default.contentsOfDirectory(atPath: thumbnailsURL.path)).isEmpty)
        XCTAssertEqual(try usageRepository.summary(), .zero)
        XCTAssertEqual(try rowCount(in: "history_tags"), 0)
        XCTAssertEqual(try rowCount(in: "tags"), 0)
        XCTAssertEqual(try rowCount(in: "smart_collections"), 0)
    }

    func testClearAllData_whenOrganizationDeletionFails_shouldRollbackOrganizationAndHistoryButContinueFileCleanup() throws {
        let imageItem = try saveImageRecord()
        let filePath = try XCTUnwrap(imageItem.filePath)
        let thumbnailPath = try XCTUnwrap(imageItem.thumbnailPath)
        let tag = try tagRepository.createOrReuseTag(named: "Rollback")
        try tagRepository.attachTag(id: tag.id, toHistoryID: imageItem.id)
        _ = try collectionRepository.create(name: "Rollback Collection", query: "fav:true")
        try database.execute(
            """
            CREATE TRIGGER reject_tag_clear_for_atomicity_test
            BEFORE DELETE ON tags
            BEGIN
                SELECT RAISE(ABORT, 'fixture organization clear failure');
            END;
            """
        )
        let service = ClipboardDataClearService(
            repository: repository,
            imageStorageService: imageStorageService
        )

        XCTAssertThrowsError(try service.clearAllData())

        XCTAssertEqual(try rowCount(in: "clipboard_history"), 1)
        XCTAssertEqual(try rowCount(in: "history_tags"), 1)
        XCTAssertEqual(try rowCount(in: "tags"), 1)
        XCTAssertEqual(try rowCount(in: "smart_collections"), 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: filePath))
        XCTAssertFalse(FileManager.default.fileExists(atPath: thumbnailPath))
    }

    func testClearAllData_whenTokenDeletionFails_shouldStillDeleteImageFiles() throws {
        let imageItem = try saveImageRecord()
        let filePath = try XCTUnwrap(imageItem.filePath)
        let thumbnailPath = try XCTUnwrap(imageItem.thumbnailPath)
        let service = ClipboardDataClearService(
            repository: repository,
            imageStorageService: imageStorageService,
            aiTokenUsageRepository: FailingAITokenUsageDeleter()
        )
        let usageChange = expectation(forNotification: .aiTokenUsageDidChange, object: nil)
        usageChange.isInverted = true

        XCTAssertThrowsError(try service.clearAllData())
        wait(for: [usageChange], timeout: 0.1)

        XCTAssertFalse(FileManager.default.fileExists(atPath: filePath))
        XCTAssertFalse(FileManager.default.fileExists(atPath: thumbnailPath))
    }

    func testClearAllData_shouldDeletePinnedRowsAndAllProvenManagedSlotFiles() throws {
        let textNumber = try PinnedSlotNumber(validating: 1)
        _ = try pinnedRepository.assign(.customText("clear pinned text"), to: textNumber, expecting: .empty)
        let imageNumber = try PinnedSlotNumber(validating: 2)
        let imageSlot = try assignPinnedImage(from: saveImageRecord(), to: imageNumber)
        let imageSnapshot = try pinnedImageSnapshot(from: imageSlot)
        try pinnedImageStorage.prepareDirectories()
        let stagedResidue = try makeManagedResidue(in: "staging")
        let assetResidue = try makeManagedResidue(in: "assets")
        let trashResidue = try makeManagedResidue(in: "trash")
        let service = makeClearService()

        try service.clearAllData()

        XCTAssertTrue(try pinnedRepository.fetchSlots().allSatisfy { $0.snapshot == nil })
        for url in [imageSnapshot.fileURL, imageSnapshot.thumbnailURL, stagedResidue, assetResidue, trashResidue] {
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        }
        for name in ["assets", "staging", "trash"] {
            let directory = pinnedRootURL.appendingPathComponent(name, isDirectory: true)
            if FileManager.default.fileExists(atPath: directory.path) {
                XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
            }
        }
    }

    func testClearAllData_whenPinnedDeletionFails_shouldContinueOtherDeletionAndReturnFailure() throws {
        let historyItem = try saveImageRecord()
        let historyFile = try XCTUnwrap(historyItem.filePath)
        let historyThumbnail = try XCTUnwrap(historyItem.thumbnailPath)
        let number = try PinnedSlotNumber(validating: 3)
        _ = try pinnedRepository.assign(
            .customText("must remain after injected failure"),
            to: number,
            expecting: .empty
        )
        let service = ClipboardDataClearService(
            repository: repository,
            imageStorageService: imageStorageService,
            aiTokenUsageRepository: nil,
            pinnedSlotDataDeleter: FailingPinnedSlotDataDeleter()
        )

        XCTAssertThrowsError(try service.clearAllData()) { error in
            XCTAssertEqual(error as? FailingPinnedSlotDataDeletionError, .failed)
        }

        XCTAssertTrue(try repository.fetchHistory(query: HistoryQuery()).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: historyFile))
        XCTAssertFalse(FileManager.default.fileExists(atPath: historyThumbnail))
        XCTAssertNotNil(try pinnedRepository.fetchSlot(number))
    }

    func testClearAllData_whenHistoryDeletionFails_shouldStillClearPinnedRowsAndAssets() throws {
        let historyItem = try saveImageRecord()
        let number = try PinnedSlotNumber(validating: 6)
        let slot = try assignPinnedImage(from: historyItem, to: number)
        let snapshot = try pinnedImageSnapshot(from: slot)
        try database.execute(
            """
            CREATE TRIGGER reject_history_clear_for_pinned_clear_test
            BEFORE DELETE ON clipboard_history
            BEGIN
                SELECT RAISE(ABORT, 'fixture history clear failure');
            END;
            """
        )

        XCTAssertThrowsError(try makeClearService().clearAllData())

        XCTAssertNotNil(try repository.fetchHistory(query: HistoryQuery()).first { $0.id == historyItem.id })
        XCTAssertNil(try pinnedRepository.fetchSlot(number))
        XCTAssertFalse(FileManager.default.fileExists(atPath: snapshot.fileURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: snapshot.thumbnailURL.path))
    }

    func testClearAllData_whenPinnedDatabaseDeleteFails_shouldRestorePinnedRowsAndAssets() throws {
        let historyItem = try saveImageRecord()
        let number = try PinnedSlotNumber(validating: 7)
        let slot = try assignPinnedImage(from: historyItem, to: number)
        let snapshot = try pinnedImageSnapshot(from: slot)
        let originalData = try Data(contentsOf: snapshot.fileURL)
        let thumbnailData = try Data(contentsOf: snapshot.thumbnailURL)
        try database.execute(
            """
            CREATE TRIGGER reject_pinned_clear_for_atomicity_test
            BEFORE DELETE ON pinned_slots
            BEGIN
                SELECT RAISE(ABORT, 'fixture pinned clear failure');
            END;
            """
        )

        XCTAssertThrowsError(try makeClearService().clearAllData())

        XCTAssertEqual(try pinnedRepository.fetchSlot(number), slot)
        XCTAssertEqual(try Data(contentsOf: snapshot.fileURL), originalData)
        XCTAssertEqual(try Data(contentsOf: snapshot.thumbnailURL), thumbnailData)
    }

    func testClearAllData_whenManagedDirectoryContainsSymlink_shouldNeverFollowOrDeleteExternalData() throws {
        _ = try pinnedRepository.assign(
            .customText("clear row despite unsafe residue"),
            to: try PinnedSlotNumber(validating: 4),
            expecting: .empty
        )
        try pinnedImageStorage.prepareDirectories()
        let provenResidue = try makeManagedResidue(in: "assets")
        let externalDirectory = imageRootURL.appendingPathComponent("external", isDirectory: true)
        try FileManager.default.createDirectory(at: externalDirectory, withIntermediateDirectories: true)
        let externalFile = externalDirectory.appendingPathComponent("must-survive")
        try Data("external".utf8).write(to: externalFile)
        let symlink = pinnedRootURL
            .appendingPathComponent("assets", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: externalDirectory)

        XCTAssertThrowsError(try makeClearService().clearAllData())

        XCTAssertTrue(try pinnedRepository.fetchSlots().allSatisfy { $0.snapshot == nil })
        XCTAssertFalse(FileManager.default.fileExists(atPath: provenResidue.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: symlink.path))
        XCTAssertEqual(try Data(contentsOf: externalFile), Data("external".utf8))
    }

    func testHistoryRetentionCleanup_shouldNotDeletePinnedRowsOrSlotOwnedImageAssets() throws {
        let historyItem = try saveImageRecord()
        let number = try PinnedSlotNumber(validating: 5)
        let slot = try assignPinnedImage(from: historyItem, to: number)
        let snapshot = try pinnedImageSnapshot(from: slot)
        let originalData = try Data(contentsOf: snapshot.fileURL)
        try database.execute(
            """
            UPDATE clipboard_history
            SET created_at = datetime('now', '-31 days'),
                updated_at = datetime('now', '-31 days')
            WHERE id = \(historyItem.id);
            """
        )
        let suiteName = "PinnedSlotHistoryCleanup-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        DataCleanupService(
            repository: repository,
            imageStorageService: imageStorageService,
            settings: UserDefaultsConfig(defaults: defaults)
        ).performStartupCleanup()

        XCTAssertFalse(try repository.fetchHistory(query: HistoryQuery()).contains { $0.id == historyItem.id })
        XCTAssertEqual(try pinnedRepository.fetchSlot(number), slot)
        XCTAssertEqual(try Data(contentsOf: snapshot.fileURL), originalData)
        XCTAssertTrue(FileManager.default.fileExists(atPath: snapshot.thumbnailURL.path))
    }

    private func saveImageRecord() throws -> ClipboardHistoryItem {
        let candidate = ClipboardImageCandidate(pngData: try makePNGData(), width: 8, height: 8, format: .png)
        let storedImage = try imageStorageService.storeImage(candidate)
        return try repository.saveImage(storedImage, sourceApp: nil, sourceBundleID: nil)
    }

    private func makeClearService() -> ClipboardDataClearService {
        ClipboardDataClearService(
            repository: repository,
            imageStorageService: imageStorageService,
            aiTokenUsageRepository: nil,
            pinnedSlotDataDeleter: PinnedSlotDataClearService(
                repository: pinnedRepository,
                imageStorage: pinnedImageStorage
            )
        )
    }

    private func assignPinnedImage(
        from historyItem: ClipboardHistoryItem,
        to number: PinnedSlotNumber
    ) throws -> PinnedSlot {
        let stored = StoredClipboardImage(
            fileURL: URL(fileURLWithPath: try XCTUnwrap(historyItem.filePath)),
            thumbnailURL: URL(fileURLWithPath: try XCTUnwrap(historyItem.thumbnailPath)),
            contentHash: historyItem.contentHash,
            fileSize: try XCTUnwrap(historyItem.fileSize),
            width: try XCTUnwrap(historyItem.imageWidth),
            height: try XCTUnwrap(historyItem.imageHeight),
            format: try XCTUnwrap(historyItem.imageFormat)
        )
        return try PinnedSlotImageAssignmentService(
            repository: pinnedRepository,
            imageStorage: pinnedImageStorage
        ).assignHistoryImage(
            stored,
            sourceHistoryID: historyItem.id,
            to: number,
            expecting: .empty
        )
    }

    private func pinnedImageSnapshot(from slot: PinnedSlot) throws -> PinnedSlotImageSnapshot {
        guard case let .image(snapshot)? = slot.snapshot else {
            throw PinnedSlotClearTestError.missingImageSnapshot
        }
        return snapshot
    }

    private func makeManagedResidue(in directoryName: String) throws -> URL {
        let directory = pinnedRootURL
            .appendingPathComponent(directoryName, isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("residue")
        try Data("managed".utf8).write(to: file)
        return file
    }

    private func makePNGData() throws -> Data {
        let image = NSImage(size: NSSize(width: 8, height: 8))
        image.lockFocus()
        NSColor.systemTeal.setFill()
        NSRect(x: 0, y: 0, width: 8, height: 8).fill()
        image.unlockFocus()

        guard let tiffData = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData),
              let pngData = bitmap.representation(using: .png, properties: [:]) else {
            throw TestImageEncodingError.encodingFailed
        }
        return pngData
    }

    private func rowCount(in table: String) throws -> Int {
        let statement = try database.prepare("SELECT COUNT(*) FROM \(table);")
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else {
            throw DatabaseError.stepFailed(database.lastErrorMessage)
        }
        return Int(sqlite3_column_int64(statement, 0))
    }
}

private enum TestImageEncodingError: Error {
    case encodingFailed
}

private enum PinnedSlotClearTestError: Error {
    case missingImageSnapshot
}

private struct FailingAITokenUsageDeleter: AITokenUsageDeleting {
    func deleteAll() throws {
        throw FailingAITokenUsageDeletionError.failed
    }
}

private enum FailingAITokenUsageDeletionError: Error {
    case failed
}

private struct FailingPinnedSlotDataDeleter: PinnedSlotDataDeleting {
    func deleteAll() throws {
        throw FailingPinnedSlotDataDeletionError.failed
    }
}

private enum FailingPinnedSlotDataDeletionError: Error {
    case failed
}
