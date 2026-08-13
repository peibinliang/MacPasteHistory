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

    func testAssignSnapshot_whenExpectedRevisionIsStale_shouldPreserveImageRowAndAssets() throws {
        let number = try PinnedSlotNumber(validating: 7)
        let original = try assignmentService.assignHistoryImage(
            try makeStoredHistoryImage(width: 13, height: 13),
            sourceHistoryID: 113,
            to: number,
            expecting: .empty
        )
        let image = try imageSnapshot(from: original)

        XCTAssertThrowsError(try assignmentService.assignSnapshot(
            .customText("replacement"),
            to: number,
            expecting: .occupied(revision: original.revision + 1)
        )) { error in
            XCTAssertEqual(error as? PinnedSlotRepositoryError, .staleExpectedState(number))
        }

        XCTAssertEqual(try repository.fetchSlot(number), original)
        XCTAssertTrue(FileManager.default.fileExists(atPath: image.fileURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: image.thumbnailURL.path))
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

    func testPromote_whenManagedRootBecomesNonDirectory_shouldPreserveBoundaryAndReject() throws {
        let staged = try imageStorage.stageCopy(
            of: makeStoredHistoryImage(width: 17, height: 12),
            sourceHistoryID: 122
        )
        try FileManager.default.removeItem(at: slotAssetsURL)
        let sentinel = Data("replacement boundary".utf8)
        try sentinel.write(to: slotAssetsURL)

        XCTAssertThrowsError(try imageStorage.promote(staged)) { error in
            XCTAssertEqual(error as? PinnedSlotImageStorageError, .invalidManagedPath)
        }
        XCTAssertEqual(try Data(contentsOf: slotAssetsURL), sentinel)
    }

    func testDiscardStagedImage_shouldRemoveOnlyItsOwnedStagingDirectory() throws {
        let staged = try imageStorage.stageCopy(
            of: makeStoredHistoryImage(width: 15, height: 10),
            sourceHistoryID: 123
        )

        imageStorage.discard(staged)

        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.directoryURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: slotAssetsURL.path))
    }

    func testPrepareDirectories_whenRootIsFileOrSymlink_shouldRejectWithoutTouchingBoundaryTargets() throws {
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        let regularFileRoot = rootURL.appendingPathComponent("blocked-root")
        let sentinel = Data("preserve boundary".utf8)
        try sentinel.write(to: regularFileRoot)
        let fileRootStorage = makeImageStorage(rootDirectory: regularFileRoot)

        XCTAssertThrowsError(try fileRootStorage.prepareDirectories()) { error in
            XCTAssertEqual(error as? PinnedSlotImageStorageError, .invalidManagedPath)
        }
        XCTAssertEqual(try Data(contentsOf: regularFileRoot), sentinel)

        let externalRoot = rootURL.appendingPathComponent("external-root", isDirectory: true)
        let externalSentinel = externalRoot.appendingPathComponent("keep.txt")
        try FileManager.default.createDirectory(at: externalRoot, withIntermediateDirectories: true)
        try sentinel.write(to: externalSentinel)
        let symlinkRoot = rootURL.appendingPathComponent("linked-root", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: symlinkRoot, withDestinationURL: externalRoot)

        XCTAssertThrowsError(try makeImageStorage(rootDirectory: symlinkRoot).prepareDirectories()) { error in
            XCTAssertEqual(error as? PinnedSlotImageStorageError, .invalidManagedPath)
        }
        XCTAssertEqual(try Data(contentsOf: externalSentinel), sentinel)
        XCTAssertFalse(FileManager.default.fileExists(atPath: externalRoot.appendingPathComponent("assets").path))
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

    func testClear_whenSameSlotIsReplacedAfterQuarantine_shouldNotDeleteReplacementOrOrphanAssets() throws {
        let number = try PinnedSlotNumber(validating: 3)
        let original = try assignmentService.assignHistoryImage(
            try makeStoredHistoryImage(width: 14, height: 9),
            sourceHistoryID: 1331,
            to: number,
            expecting: .empty
        )
        let originalSnapshot = try imageSnapshot(from: original)
        let replacementSource = try makeStoredHistoryImage(width: 23, height: 17)
        var replacement: PinnedSlot?
        let interleavingFileManager = QuarantineInterleavingFileManager(
            assetsDirectory: slotAssetsURL.appendingPathComponent("assets", isDirectory: true),
            trashDirectory: slotAssetsURL.appendingPathComponent("trash", isDirectory: true)
        ) { [assignmentService] in
            replacement = try assignmentService?.assignHistoryImage(
                replacementSource,
                sourceHistoryID: 1332,
                to: number,
                expecting: .occupied(revision: original.revision)
            )
        }
        let clearService = PinnedSlotImageAssignmentService(
            repository: repository,
            imageStorage: makeImageStorage(fileManager: interleavingFileManager)
        )

        XCTAssertThrowsError(try clearService.clear(number)) { error in
            XCTAssertEqual(error as? PinnedSlotRepositoryError, .staleExpectedState(number))
        }

        let committedReplacement = try XCTUnwrap(replacement)
        let replacementSnapshot = try imageSnapshot(from: committedReplacement)
        XCTAssertEqual(try repository.fetchSlot(number), committedReplacement)
        XCTAssertTrue(FileManager.default.fileExists(atPath: replacementSnapshot.fileURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: replacementSnapshot.thumbnailURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: originalSnapshot.fileURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: originalSnapshot.thumbnailURL.path))
        XCTAssertEqual(try managedRegularFiles(), [
            replacementSnapshot.fileURL.standardizedFileURL.path,
            replacementSnapshot.thumbnailURL.standardizedFileURL.path,
        ])
    }

    func testClear_whenDatabaseDeleteAndQuarantineRestoreFail_shouldReportRollbackFailure() throws {
        let number = try PinnedSlotNumber(validating: 8)
        let assigned = try assignmentService.assignHistoryImage(
            try makeStoredHistoryImage(width: 14, height: 10),
            sourceHistoryID: 134,
            to: number,
            expecting: .empty
        )
        let snapshot = try imageSnapshot(from: assigned)
        try temporaryDatabase.connection.execute(
            """
            CREATE TRIGGER reject_pinned_slot_delete_and_restore
            BEFORE DELETE ON pinned_slots
            BEGIN
                SELECT RAISE(ABORT, 'fixture database delete failure');
            END;
            """
        )
        let faultingStorage = makeImageStorage(
            fileManager: RestoreFailingFileManager(trashDirectory: slotAssetsURL.appendingPathComponent("trash"))
        )
        let faultingService = PinnedSlotImageAssignmentService(
            repository: repository,
            imageStorage: faultingStorage
        )

        XCTAssertThrowsError(try faultingService.clear(number)) { error in
            XCTAssertEqual(error as? PinnedSlotImageStorageError, .rollbackFailed)
        }
        XCTAssertEqual(try repository.fetchSlot(number), assigned)
        XCTAssertFalse(FileManager.default.fileExists(atPath: snapshot.fileURL.path))
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: slotAssetsURL.appendingPathComponent("trash")
                .appendingPathComponent(snapshot.fileURL.deletingLastPathComponent().lastPathComponent).path
        ))
    }

    func testClearAll_whenDatabaseDeleteFails_shouldRestoreEveryQuarantinedAsset() throws {
        let first = try assignmentService.assignHistoryImage(
            try makeStoredHistoryImage(width: 13, height: 9),
            sourceHistoryID: 135,
            to: try PinnedSlotNumber(validating: 1),
            expecting: .empty
        )
        let second = try assignmentService.assignHistoryImage(
            try makeStoredHistoryImage(width: 14, height: 9),
            sourceHistoryID: 136,
            to: try PinnedSlotNumber(validating: 2),
            expecting: .empty
        )
        try installRejectPinnedSlotDeleteTrigger(named: "reject_clear_all_delete")

        XCTAssertThrowsError(try assignmentService.clearAll())

        XCTAssertEqual(try repository.fetchSlot(first.number), first)
        XCTAssertEqual(try repository.fetchSlot(second.number), second)
        for slot in [first, second] {
            let snapshot = try imageSnapshot(from: slot)
            XCTAssertTrue(FileManager.default.fileExists(atPath: snapshot.fileURL.path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: snapshot.thumbnailURL.path))
        }
    }

    func testClearAll_whenSlotIsAssignedAfterQuarantine_shouldPreserveConcurrentAssignment() throws {
        let originalNumber = try PinnedSlotNumber(validating: 1)
        let assignedNumber = try PinnedSlotNumber(validating: 2)
        let original = try assignmentService.assignHistoryImage(
            try makeStoredHistoryImage(width: 13, height: 9),
            sourceHistoryID: 1351,
            to: originalNumber,
            expecting: .empty
        )
        let originalSnapshot = try imageSnapshot(from: original)
        let concurrentSource = try makeStoredHistoryImage(width: 25, height: 18)
        var concurrentAssignment: PinnedSlot?
        let interleavingFileManager = QuarantineInterleavingFileManager(
            assetsDirectory: slotAssetsURL.appendingPathComponent("assets", isDirectory: true),
            trashDirectory: slotAssetsURL.appendingPathComponent("trash", isDirectory: true)
        ) { [assignmentService] in
            concurrentAssignment = try assignmentService?.assignHistoryImage(
                concurrentSource,
                sourceHistoryID: 1352,
                to: assignedNumber,
                expecting: .empty
            )
        }
        let clearService = PinnedSlotImageAssignmentService(
            repository: repository,
            imageStorage: makeImageStorage(fileManager: interleavingFileManager)
        )

        XCTAssertThrowsError(try clearService.clearAll()) { error in
            XCTAssertEqual(error as? PinnedSlotRepositoryError, .staleExpectedState(assignedNumber))
        }

        let committedAssignment = try XCTUnwrap(concurrentAssignment)
        let concurrentSnapshot = try imageSnapshot(from: committedAssignment)
        XCTAssertEqual(try repository.fetchSlot(assignedNumber), committedAssignment)
        XCTAssertTrue(FileManager.default.fileExists(atPath: concurrentSnapshot.fileURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: concurrentSnapshot.thumbnailURL.path))
        XCTAssertEqual(try repository.fetchSlot(originalNumber), original)
        XCTAssertTrue(FileManager.default.fileExists(atPath: originalSnapshot.fileURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: originalSnapshot.thumbnailURL.path))
    }

    func testClearAll_whenDatabaseDeleteAndRestoreFail_shouldReportRollbackFailure() throws {
        let assigned = try assignmentService.assignHistoryImage(
            try makeStoredHistoryImage(width: 15, height: 9),
            sourceHistoryID: 137,
            to: try PinnedSlotNumber(validating: 3),
            expecting: .empty
        )
        try installRejectPinnedSlotDeleteTrigger(named: "reject_clear_all_delete_and_restore")
        let faultingService = PinnedSlotImageAssignmentService(
            repository: repository,
            imageStorage: makeImageStorage(
                fileManager: RestoreFailingFileManager(
                    trashDirectory: slotAssetsURL.appendingPathComponent("trash")
                )
            )
        )

        XCTAssertThrowsError(try faultingService.clearAll()) { error in
            XCTAssertEqual(error as? PinnedSlotImageStorageError, .rollbackFailed)
        }
        XCTAssertEqual(try repository.fetchSlot(assigned.number), assigned)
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

    func testStageCopy_whenSourceVanishesAfterValidation_shouldStageValidatedBytes() throws {
        let source = try makeStoredHistoryImage(width: 19, height: 12)
        let validatedOriginal = try Data(contentsOf: source.fileURL)
        imageStorage = makeImageStorage(afterSourceValidation: {
            try FileManager.default.removeItem(at: source.fileURL)
            try FileManager.default.removeItem(at: source.thumbnailURL)
        })

        let staged = try imageStorage.stageCopy(of: source, sourceHistoryID: 146)

        XCTAssertEqual(try Data(contentsOf: staged.fileURL), validatedOriginal)
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.fileURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.thumbnailURL.path))
    }

    func testQuarantineRestoreAndDiscard_shouldMoveOnlyTheOwnedAssetDirectory() throws {
        let assigned = try assignmentService.assignHistoryImage(
            try makeStoredHistoryImage(width: 16, height: 11),
            sourceHistoryID: 147,
            to: try PinnedSlotNumber(validating: 9),
            expecting: .empty
        )
        let snapshot = try imageSnapshot(from: assigned)

        let firstQuarantine = try imageStorage.quarantine(snapshot)
        try imageStorage.restore(firstQuarantine)
        XCTAssertTrue(FileManager.default.fileExists(atPath: snapshot.fileURL.path))

        let secondQuarantine = try imageStorage.quarantine(snapshot)
        imageStorage.discard(secondQuarantine)
        XCTAssertFalse(FileManager.default.fileExists(atPath: secondQuarantine.quarantinedDirectoryURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: snapshot.fileURL.path))
    }

    func testRestore_whenQuarantinePathsEscapeManagedRoots_shouldRejectWithoutMovingExternalData() throws {
        let externalDirectory = rootURL.appendingPathComponent("external-quarantine", isDirectory: true)
        let sentinelURL = externalDirectory.appendingPathComponent("keep.txt")
        let sentinel = Data("preserve external data".utf8)
        try FileManager.default.createDirectory(at: externalDirectory, withIntermediateDirectories: true)
        try sentinel.write(to: sentinelURL)
        let forged = QuarantinedPinnedSlotImage(
            originalDirectoryURL: slotAssetsURL.appendingPathComponent("assets/forged", isDirectory: true),
            quarantinedDirectoryURL: externalDirectory
        )

        XCTAssertThrowsError(try imageStorage.restore(forged)) { error in
            XCTAssertEqual(error as? PinnedSlotImageStorageError, .invalidManagedPath)
        }
        XCTAssertEqual(try Data(contentsOf: sentinelURL), sentinel)
    }

    private func makeStoredHistoryImage(width: Int, height: Int) throws -> StoredClipboardImage {
        let candidate = try makeCandidate(width: width, height: height)
        return try ImageStorageService(
            imagesDirectory: historyImagesURL,
            thumbnailsDirectory: historyThumbnailsURL
        ).storeImage(candidate)
    }

    private func makeImageStorage(
        rootDirectory: URL? = nil,
        afterSourceValidation: @escaping () throws -> Void = {},
        fileManager: FileManager = .default
    ) -> PinnedSlotImageStorage {
        PinnedSlotImageStorage(
            rootDirectory: rootDirectory ?? slotAssetsURL,
            sourcePolicy: PinnedSlotImageSourcePolicy(
                historyImagesDirectory: historyImagesURL,
                historyThumbnailsDirectory: historyThumbnailsURL
            ),
            afterSourceValidation: afterSourceValidation,
            fileManager: fileManager
        )
    }

    private func installRejectPinnedSlotDeleteTrigger(named name: String) throws {
        try temporaryDatabase.connection.execute(
            """
            CREATE TRIGGER \(name)
            BEFORE DELETE ON pinned_slots
            BEGIN
                SELECT RAISE(ABORT, 'fixture database delete failure');
            END;
            """
        )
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

private final class RestoreFailingFileManager: FileManager, @unchecked Sendable {
    private let trashDirectory: URL

    init(trashDirectory: URL) {
        self.trashDirectory = trashDirectory.standardizedFileURL
        super.init()
    }

    override func moveItem(at sourceURL: URL, to destinationURL: URL) throws {
        if sourceURL.standardizedFileURL.deletingLastPathComponent() == trashDirectory {
            throw CocoaError(.fileWriteUnknown)
        }
        try super.moveItem(at: sourceURL, to: destinationURL)
    }
}

private final class QuarantineInterleavingFileManager: FileManager, @unchecked Sendable {
    private let assetsDirectory: URL
    private let trashDirectory: URL
    private let afterQuarantine: () throws -> Void
    private var didInterleave = false

    init(
        assetsDirectory: URL,
        trashDirectory: URL,
        afterQuarantine: @escaping () throws -> Void
    ) {
        self.assetsDirectory = assetsDirectory.standardizedFileURL
        self.trashDirectory = trashDirectory.standardizedFileURL
        self.afterQuarantine = afterQuarantine
        super.init()
    }

    override func moveItem(at sourceURL: URL, to destinationURL: URL) throws {
        try super.moveItem(at: sourceURL, to: destinationURL)
        guard didInterleave == false,
              sourceURL.standardizedFileURL.deletingLastPathComponent() == assetsDirectory,
              destinationURL.standardizedFileURL.deletingLastPathComponent() == trashDirectory else {
            return
        }
        didInterleave = true
        try afterQuarantine()
    }
}
