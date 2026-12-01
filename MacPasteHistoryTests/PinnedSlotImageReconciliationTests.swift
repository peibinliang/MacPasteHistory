import AppKit
import SQLite3
import XCTest

@testable import MacPasteHistory

final class PinnedSlotImageReconciliationTests: XCTestCase {
    private var temporaryDatabase: TemporaryDatabase!
    private var rootURL: URL!
    private var historyImagesURL: URL!
    private var historyThumbnailsURL: URL!
    private var slotRootURL: URL!
    private var repository: PinnedSlotRepository!
    private var storage: PinnedSlotImageStorage!
    private var now: Date!

    override func setUpWithError() throws {
        temporaryDatabase = try TemporaryDatabase()
        try MigrationManager(database: temporaryDatabase.connection).migrate()
        rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        historyImagesURL = rootURL.appendingPathComponent("history-images", isDirectory: true)
        historyThumbnailsURL = rootURL.appendingPathComponent("history-thumbnails", isDirectory: true)
        slotRootURL = rootURL.appendingPathComponent("PinnedSlots", isDirectory: true)
        repository = PinnedSlotRepository(database: temporaryDatabase.connection)
        storage = makeStorage()
        now = Date(timeIntervalSince1970: 2_100_000_000)
    }

    override func tearDown() {
        storage = nil
        repository = nil
        temporaryDatabase?.remove()
        temporaryDatabase = nil
        if let rootURL {
            try? FileManager.default.removeItem(at: rootURL)
        }
        rootURL = nil
        historyImagesURL = nil
        historyThumbnailsURL = nil
        slotRootURL = nil
        now = nil
    }

    func testPrepareDirectories_shouldCreateRootStagingAssetsAndTrashWithOwnerOnlyPermissions() throws {
        try storage.prepareDirectories()

        let directories = [
            try XCTUnwrap(slotRootURL), stagingURL, assetsURL, trashURL
        ]
        for directory in directories {
            var isDirectory: ObjCBool = false
            XCTAssertTrue(FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory))
            XCTAssertTrue(isDirectory.boolValue)
            let attributes = try FileManager.default.attributesOfItem(atPath: directory.path)
            XCTAssertEqual(
                attributes[FileAttributeKey.posixPermissions] as? NSNumber,
                NSNumber(value: 0o700)
            )
        }
    }

    func testStageCopy_whenImageExceedsInjectedLimit_shouldRejectWithoutCreatingManagedFiles() throws {
        let source = try makeStoredHistoryImage(width: 24, height: 24)
        storage = makeStorage(maxImageSizeInBytesProvider: { source.fileSize - 1 })

        XCTAssertThrowsError(try storage.stageCopy(of: source, sourceHistoryID: 21)) { error in
            XCTAssertEqual(error as? PinnedSlotImageStorageError, .imageTooLarge)
        }
        XCTAssertTrue(try managedRegularFiles().isEmpty)
    }

    func testStorageUsage_shouldCountOnlyPromotedOriginalAndThumbnailBytes() throws {
        let source = try makeStoredHistoryImage(width: 18, height: 12)
        let stagedToPromote = try storage.stageCopy(of: source, sourceHistoryID: 31)
        let promoted = try storage.promote(stagedToPromote)
        let stagedOnly = try storage.stageCopy(of: source, sourceHistoryID: 32)
        let quarantined = try storage.quarantine(promoted)
        let promotedAgain = try storage.promote(try storage.stageCopy(of: source, sourceHistoryID: 33))

        let usage = try storage.storageUsage()

        XCTAssertEqual(usage.originalBytes, try fileSize(at: promotedAgain.fileURL))
        XCTAssertEqual(usage.thumbnailBytes, try fileSize(at: promotedAgain.thumbnailURL))
        XCTAssertEqual(usage.totalBytes, usage.originalBytes + usage.thumbnailBytes)
        XCTAssertTrue(FileManager.default.fileExists(atPath: stagedOnly.fileURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: quarantined.quarantinedDirectoryURL.path))
    }

    func testReconcile_shouldDeleteOnlyStaleUnreferencedCanonicalDirectChildAssetDirectory() throws {
        let referenced = try assignImageSlot(number: 1, sourceHistoryID: 41)
        let referencedDirectory = try imageSnapshot(from: referenced).fileURL.deletingLastPathComponent()
        let staleOrphan = try makeAssetDirectory(name: UUID().uuidString, age: 49 * 60 * 60)
        let recentOrphan = try makeAssetDirectory(name: UUID().uuidString, age: 23 * 60 * 60)
        let nestedUncertain = try makeAssetDirectory(name: "nested/\(UUID().uuidString)", age: 49 * 60 * 60)
        try setModificationDate(now.addingTimeInterval(-49 * 60 * 60), for: referencedDirectory)

        let report = reconciliationService().reconcile()

        XCTAssertEqual(report.deletedOrphanAssetDirectoryCount, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: staleOrphan.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: referencedDirectory.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: recentOrphan.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: nestedUncertain.path))
    }

    func testReconcile_whenAssetsContainSymlinkOrEscapingPath_shouldRetainAndReportUncertainOwnership() throws {
        try FileManager.default.createDirectory(at: assetsURL, withIntermediateDirectories: true)
        let outsideDirectory = rootURL.appendingPathComponent("outside", isDirectory: true)
        try FileManager.default.createDirectory(at: outsideDirectory, withIntermediateDirectories: true)
        let outsideFile = outsideDirectory.appendingPathComponent("keep.png")
        try validPNGData().write(to: outsideFile)
        let linkedAsset = assetsURL.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createSymbolicLink(at: linkedAsset, withDestinationURL: outsideDirectory)
        try setModificationDate(now.addingTimeInterval(-49 * 60 * 60), for: linkedAsset)

        let report = reconciliationService().reconcile()

        XCTAssertTrue(report.issues.contains { $0.kind == .uncertainOwnership })
        XCTAssertTrue(FileManager.default.fileExists(atPath: linkedAsset.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outsideFile.path))
    }

    func testReconcile_shouldDeleteOnlyStaleOwnedStagingAndTrashDirectoriesAndRemainIdempotent() throws {
        let staleStaging = try makeWorkDirectory(root: stagingURL, name: UUID().uuidString, age: 25 * 60 * 60)
        let recentStaging = try makeWorkDirectory(root: stagingURL, name: UUID().uuidString, age: 23 * 60 * 60)
        let staleTrash = try makeWorkDirectory(root: trashURL, name: UUID().uuidString, age: 25 * 60 * 60)

        let first = reconciliationService().reconcile()
        let second = reconciliationService().reconcile()

        XCTAssertEqual(first.deletedStaleWorkDirectoryCount, 2)
        XCTAssertEqual(second.deletedStaleWorkDirectoryCount, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: staleStaging.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: staleTrash.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: recentStaging.path))
    }

    func testReconcile_whenReferencedAssetIsMissing_shouldReportStructuredIssueAndRetainDatabaseRow() throws {
        let slot = try assignImageSlot(number: 2, sourceHistoryID: 51)
        let snapshot = try imageSnapshot(from: slot)
        try FileManager.default.removeItem(at: snapshot.fileURL)

        let report = reconciliationService().reconcile()

        XCTAssertTrue(report.issues.contains {
            $0.kind == .missingOriginal && $0.slotNumber == slot.number && $0.safeDetails == nil
        })
        XCTAssertEqual(try repository.fetchSlot(slot.number), slot)
        XCTAssertTrue(FileManager.default.fileExists(atPath: snapshot.thumbnailURL.path))
    }

    func testReconcile_whenReferencedAssetIsCorrupted_shouldReportStructuredIssueAndRetainDatabaseRow() throws {
        let slot = try assignImageSlot(number: 3, sourceHistoryID: 61)
        let snapshot = try imageSnapshot(from: slot)
        try Data("not an image".utf8).write(to: snapshot.fileURL, options: .atomic)

        let report = reconciliationService().reconcile()

        XCTAssertTrue(report.issues.contains {
            $0.kind == .corruptedOriginal && $0.slotNumber == slot.number && $0.safeDetails == nil
        })
        XCTAssertEqual(try repository.fetchSlot(slot.number), slot)
        XCTAssertTrue(FileManager.default.fileExists(atPath: snapshot.fileURL.path))
    }

    func testAssignTextSlot_shouldNotCreatePinnedSlotAssetDirectories() throws {
        _ = try repository.assign(
            .customText("no files required"),
            to: try PinnedSlotNumber(validating: 4),
            expecting: .empty
        )

        let usage = try storage.storageUsage()

        XCTAssertEqual(usage, .zero)
        XCTAssertFalse(FileManager.default.fileExists(atPath: assetsURL.path))
    }

    func testReconcile_whenReferencedPathsAreOutsideDirectAssetOwnership_shouldOnlyReportUncertainOwnership() throws {
        try FileManager.default.createDirectory(at: assetsURL, withIntermediateDirectories: true)
        let outsideDirectory = rootURL.appendingPathComponent("external-valid", isDirectory: true)
        try FileManager.default.createDirectory(at: outsideDirectory, withIntermediateDirectories: true)
        let outsideOriginal = outsideDirectory.appendingPathComponent("original.png")
        let outsideThumbnail = outsideDirectory.appendingPathComponent("thumbnail.png")
        let outsideData = try validPNGData()
        try outsideData.write(to: outsideOriginal)
        try outsideData.write(to: outsideThumbnail)

        let nestedDirectory = assetsURL
            .appendingPathComponent("nested", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: nestedDirectory, withIntermediateDirectories: true)
        let nestedOriginal = nestedDirectory.appendingPathComponent("original.png")
        let nestedThumbnail = nestedDirectory.appendingPathComponent("thumbnail.png")
        try outsideData.write(to: nestedOriginal)
        try outsideData.write(to: nestedThumbnail)

        let symlinkDestination = rootURL.appendingPathComponent("symlink-target", isDirectory: true)
        try FileManager.default.createDirectory(at: symlinkDestination, withIntermediateDirectories: true)
        let symlinkOriginal = symlinkDestination.appendingPathComponent("original.png")
        let symlinkThumbnail = symlinkDestination.appendingPathComponent("thumbnail.png")
        try outsideData.write(to: symlinkOriginal)
        try outsideData.write(to: symlinkThumbnail)
        let symlinkDirectory = assetsURL.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createSymbolicLink(at: symlinkDirectory, withDestinationURL: symlinkDestination)

        try insertImageSlot(number: 5, original: outsideOriginal, thumbnail: outsideThumbnail)
        try insertImageSlot(number: 6, original: nestedOriginal, thumbnail: nestedThumbnail)
        try insertImageSlot(
            number: 7,
            original: symlinkDirectory.appendingPathComponent("original.png"),
            thumbnail: symlinkDirectory.appendingPathComponent("thumbnail.png")
        )

        let report = reconciliationService().reconcile()

        for rawNumber in 5...7 {
            let number = try PinnedSlotNumber(validating: rawNumber)
            XCTAssertTrue(report.issues.contains {
                $0.kind == .uncertainOwnership && $0.slotNumber == number && $0.safeDetails == nil
            })
            XCTAssertFalse(report.issues.contains {
                [.missingOriginal, .missingThumbnail, .corruptedOriginal, .corruptedThumbnail]
                    .contains($0.kind) && $0.slotNumber == number
            })
            XCTAssertNotNil(try repository.fetchSlot(number))
        }
        XCTAssertEqual(try Data(contentsOf: outsideOriginal), outsideData)
        XCTAssertEqual(try Data(contentsOf: symlinkOriginal), outsideData)
    }

    func testReconcile_whenReferencedAssetIsQuarantined_shouldPreserveItAndDeleteOtherStaleTrash() throws {
        let slot = try assignImageSlot(number: 8, sourceHistoryID: 71)
        let snapshot = try imageSnapshot(from: slot)
        let identifier = snapshot.fileURL.deletingLastPathComponent().lastPathComponent
        try FileManager.default.createDirectory(at: trashURL, withIntermediateDirectories: true)
        let recoverableTrash = trashURL.appendingPathComponent(identifier, isDirectory: true)
        try FileManager.default.moveItem(
            at: snapshot.fileURL.deletingLastPathComponent(),
            to: recoverableTrash
        )
        try setModificationDate(now.addingTimeInterval(-49 * 60 * 60), for: recoverableTrash)
        let unrelatedTrash = try makeWorkDirectory(
            root: trashURL,
            name: UUID().uuidString,
            age: 49 * 60 * 60
        )

        let report = reconciliationService().reconcile()

        XCTAssertTrue(report.issues.contains {
            $0.kind == .recoverableQuarantine && $0.slotNumber == slot.number && $0.safeDetails == nil
        })
        XCTAssertTrue(FileManager.default.fileExists(atPath: recoverableTrash.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: unrelatedTrash.path))
        XCTAssertEqual(try repository.fetchSlot(slot.number), slot)
    }

    func testStorageUsage_whenAssetsRootIsSymlink_shouldNotEnumerateExternalDirectory() throws {
        let outsideDirectory = rootURL.appendingPathComponent("external-assets", isDirectory: true)
        let outsideAsset = outsideDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: outsideAsset, withIntermediateDirectories: true)
        let outsideOriginal = outsideAsset.appendingPathComponent("original.png")
        let outsideThumbnail = outsideAsset.appendingPathComponent("thumbnail.png")
        try validPNGData().write(to: outsideOriginal)
        try validPNGData().write(to: outsideThumbnail)
        try FileManager.default.createDirectory(at: slotRootURL, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: assetsURL, withDestinationURL: outsideDirectory)

        XCTAssertThrowsError(try storage.storageUsage()) { error in
            XCTAssertEqual(error as? PinnedSlotImageStorageError, .invalidManagedPath)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: outsideOriginal.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outsideThumbnail.path))
    }

    private func makeStorage(
        maxImageSizeInBytesProvider: @escaping () -> Int = { DefaultSettings.maxImageSizeInBytes }
    ) -> PinnedSlotImageStorage {
        PinnedSlotImageStorage(
            rootDirectory: slotRootURL,
            sourcePolicy: PinnedSlotImageSourcePolicy(
                historyImagesDirectory: historyImagesURL,
                historyThumbnailsDirectory: historyThumbnailsURL
            ),
            maxImageSizeInBytesProvider: maxImageSizeInBytesProvider
        )
    }

    private func reconciliationService() -> PinnedSlotImageReconciliationService {
        PinnedSlotImageReconciliationService(
            repository: repository,
            rootDirectory: slotRootURL,
            minimumSafeAge: 24 * 60 * 60,
            now: { self.now }
        )
    }

    private func assignImageSlot(number: Int, sourceHistoryID: Int64) throws -> PinnedSlot {
        try PinnedSlotImageAssignmentService(repository: repository, imageStorage: storage).assignHistoryImage(
            try makeStoredHistoryImage(width: 20, height: 14),
            sourceHistoryID: sourceHistoryID,
            to: try PinnedSlotNumber(validating: number),
            expecting: .empty
        )
    }

    private func makeStoredHistoryImage(width: Int, height: Int) throws -> StoredClipboardImage {
        try ImageStorageService(
            imagesDirectory: historyImagesURL,
            thumbnailsDirectory: historyThumbnailsURL
        ).storeImage(try makeCandidate(width: width, height: height))
    }

    private func makeCandidate(width: Int, height: Int) throws -> ClipboardImageCandidate {
        let image = NSImage(size: NSSize(width: width, height: height))
        image.lockFocus()
        NSColor.systemIndigo.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        image.unlockFocus()
        guard let tiffData = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData),
              let pngData = bitmap.representation(using: .png, properties: [:]) else {
            throw PinnedSlotImageReconciliationTestError.encodingFailed
        }
        return ClipboardImageCandidate(pngData: pngData, width: width, height: height, format: .png)
    }

    private func validPNGData() throws -> Data {
        try makeCandidate(width: 12, height: 8).pngData
    }

    private func imageSnapshot(from slot: PinnedSlot) throws -> PinnedSlotImageSnapshot {
        guard case let .image(snapshot)? = slot.snapshot else {
            throw PinnedSlotImageReconciliationTestError.missingImageSnapshot
        }
        return snapshot
    }

    private func makeAssetDirectory(name: String, age: TimeInterval) throws -> URL {
        let directory = assetsURL.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try validPNGData().write(to: directory.appendingPathComponent("original.png"))
        try validPNGData().write(to: directory.appendingPathComponent("thumbnail.png"))
        try setModificationDate(now.addingTimeInterval(-age), for: directory)
        return directory
    }

    private func makeWorkDirectory(root: URL, name: String, age: TimeInterval) throws -> URL {
        let directory = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("owned work".utf8).write(to: directory.appendingPathComponent("marker"))
        try setModificationDate(now.addingTimeInterval(-age), for: directory)
        return directory
    }

    private func managedRegularFiles() throws -> [URL] {
        guard FileManager.default.fileExists(atPath: slotRootURL.path),
              let enumerator = FileManager.default.enumerator(
                at: slotRootURL,
                includingPropertiesForKeys: [.isRegularFileKey]
              ) else {
            return []
        }
        return try enumerator.compactMap { item -> URL? in
            guard let url = item as? URL,
                  try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                return nil
            }
            return url
        }
    }

    private func fileSize(at url: URL) throws -> Int {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes[.size] as? NSNumber)?.intValue ?? 0
    }

    private func setModificationDate(_ date: Date, for url: URL) throws {
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    }

    private func insertImageSlot(number: Int, original: URL, thumbnail: URL) throws {
        let statement = try temporaryDatabase.connection.prepare(
            """
            INSERT INTO pinned_slots (
                slot_number, snapshot_kind, source_kind, file_path, thumbnail_path,
                image_format, file_size, image_width, image_height
            ) VALUES (?, 'image', 'history', ?, ?, 'png', ?, 12, 8);
            """
        )
        defer { sqlite3_finalize(statement) }
        guard sqlite3_bind_int(statement, 1, Int32(number)) == SQLITE_OK,
              sqlite3_bind_text(statement, 2, original.path, -1, SQLITE_TRANSIENT) == SQLITE_OK,
              sqlite3_bind_text(statement, 3, thumbnail.path, -1, SQLITE_TRANSIENT) == SQLITE_OK,
              sqlite3_bind_int64(statement, 4, sqlite3_int64(try fileSize(at: original))) == SQLITE_OK else {
            throw DatabaseError.bindFailed(temporaryDatabase.connection.lastErrorMessage)
        }
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw DatabaseError.stepFailed(temporaryDatabase.connection.lastErrorMessage)
        }
    }

    private var stagingURL: URL {
        slotRootURL.appendingPathComponent("staging", isDirectory: true)
    }

    private var assetsURL: URL {
        slotRootURL.appendingPathComponent("assets", isDirectory: true)
    }

    private var trashURL: URL {
        slotRootURL.appendingPathComponent("trash", isDirectory: true)
    }
}

private enum PinnedSlotImageReconciliationTestError: Error {
    case encodingFailed
    case missingImageSnapshot
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
