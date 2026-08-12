import AppKit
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

        for directory in [slotRootURL, stagingURL, assetsURL, trashURL] {
            var isDirectory: ObjCBool = false
            XCTAssertTrue(FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory))
            XCTAssertTrue(isDirectory.boolValue)
            let attributes = try FileManager.default.attributesOfItem(atPath: directory.path)
            XCTAssertEqual(attributes[.posixPermissions] as? NSNumber, NSNumber(value: 0o700))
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
