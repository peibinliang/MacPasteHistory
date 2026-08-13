import SQLite3
import XCTest

@testable import MacPasteHistory

final class HistoryTagRepositoryTests: XCTestCase {
    private var temporary: TemporaryDatabase!
    private var historyRepository: ClipboardHistoryRepository!
    private var tagRepository: HistoryTagRepository!

    override func setUpWithError() throws {
        temporary = try TemporaryDatabase()
        try MigrationManager(database: temporary.connection).migrate()
        historyRepository = ClipboardHistoryRepository(database: temporary.connection)
        tagRepository = HistoryTagRepository(database: temporary.connection)
    }

    override func tearDown() {
        tagRepository = nil
        historyRepository = nil
        temporary?.remove()
        temporary = nil
    }

    func testCreateOrReuseTag_shouldUseOneUnicodeNormalizedIdentityAndPreserveFirstDisplayName() throws {
        let created = try tagRepository.createOrReuseTag(named: "\u{3000}Cafe\u{301}\u{00A0}")
        let reused = try tagRepository.createOrReuseTag(named: "ＣＡＦÉ")

        XCTAssertEqual(created.id, reused.id)
        XCTAssertEqual(created.name, "Café")
        XCTAssertEqual(created.normalizedKey, "café")
        XCTAssertEqual(reused, created)
        XCTAssertEqual(try tagRepository.fetchAllTags(), [created])
    }

    func testRenameAndDeleteTag_shouldNeverDeleteOrChangeAssociatedHistoryPayload() throws {
        let history = try historyRepository.saveText(
            "history payload must survive tag lifecycle",
            sourceApp: nil,
            sourceBundleID: nil
        )
        let tag = try tagRepository.createOrReuseTag(named: "Before")
        try tagRepository.attachTag(id: tag.id, toHistoryID: history.id)

        let renamed = try tagRepository.renameTag(id: tag.id, to: "  AfteR  ")

        XCTAssertEqual(renamed.id, tag.id)
        XCTAssertEqual(renamed.name, "AfteR")
        XCTAssertEqual(renamed.normalizedKey, "after")
        XCTAssertEqual(try tagRepository.fetchTags(forHistoryID: history.id), [renamed])
        XCTAssertEqual(try historyRepository.historyItem(id: history.id)?.textContent, history.textContent)

        try tagRepository.deleteTag(id: tag.id)

        XCTAssertTrue(try tagRepository.fetchAllTags().isEmpty)
        XCTAssertEqual(try scalarInt("SELECT COUNT(*) FROM history_tags;"), 0)
        XCTAssertEqual(try historyRepository.historyItem(id: history.id)?.textContent, history.textContent)
    }

    func testAttachAndDetachTag_shouldChangeOnlyAssociationAndRemainUnique() throws {
        let history = try historyRepository.saveText(
            "association payload",
            sourceApp: nil,
            sourceBundleID: nil
        )
        let tag = try tagRepository.createOrReuseTag(named: "Reusable")

        try tagRepository.attachTag(id: tag.id, toHistoryID: history.id)
        try tagRepository.attachTag(id: tag.id, toHistoryID: history.id)

        XCTAssertEqual(try tagRepository.fetchTags(forHistoryID: history.id), [tag])
        XCTAssertEqual(try scalarInt("SELECT COUNT(*) FROM history_tags;"), 1)
        XCTAssertEqual(try historyRepository.historyItem(id: history.id)?.textContent, history.textContent)

        try tagRepository.detachTag(id: tag.id, fromHistoryID: history.id)
        try tagRepository.detachTag(id: tag.id, fromHistoryID: history.id)

        XCTAssertTrue(try tagRepository.fetchTags(forHistoryID: history.id).isEmpty)
        XCTAssertEqual(try tagRepository.fetchAllTags(), [tag])
        XCTAssertEqual(try historyRepository.historyItem(id: history.id)?.textContent, history.textContent)
    }

    func testAttachTag_shouldReturnOnlyAffectedHydratedHistorySnapshotAtCommittedRevision() throws {
        let affectedHistory = try historyRepository.saveText(
            "affected attach snapshot",
            sourceApp: "Fixture",
            sourceBundleID: "com.example.fixture"
        )
        let unrelatedHistory = try historyRepository.saveText(
            "unrelated attach snapshot",
            sourceApp: nil,
            sourceBundleID: nil
        )
        let tag = try tagRepository.createOrReuseTag(named: "Café")

        let affectedSnapshot: ClipboardHistoryItem = try tagRepository.attachTag(
            id: tag.id,
            toHistoryID: affectedHistory.id
        )

        XCTAssertEqual(affectedSnapshot.id, affectedHistory.id)
        XCTAssertEqual(affectedSnapshot.tags, [tag])
        XCTAssertEqual(affectedSnapshot.tagRevision, tagRepository.currentTagRevision)
        XCTAssertEqual(affectedSnapshot.textContent, affectedHistory.textContent)
        XCTAssertTrue(try tagRepository.fetchTags(forHistoryID: unrelatedHistory.id).isEmpty)
    }

    func testDetachTag_shouldReturnOnlyAffectedHydratedHistorySnapshotAtCommittedRevision() throws {
        let affectedHistory = try historyRepository.saveText(
            "affected detach snapshot",
            sourceApp: nil,
            sourceBundleID: nil
        )
        let retainedTag = try tagRepository.createOrReuseTag(named: "Retained")
        let removedTag = try tagRepository.createOrReuseTag(named: "Removed")
        try tagRepository.attachTag(id: retainedTag.id, toHistoryID: affectedHistory.id)
        try tagRepository.attachTag(id: removedTag.id, toHistoryID: affectedHistory.id)

        let affectedSnapshot: ClipboardHistoryItem = try tagRepository.detachTag(
            id: removedTag.id,
            fromHistoryID: affectedHistory.id
        )

        XCTAssertEqual(affectedSnapshot.id, affectedHistory.id)
        XCTAssertEqual(affectedSnapshot.tags, [retainedTag])
        XCTAssertEqual(affectedSnapshot.tagRevision, tagRepository.currentTagRevision)
        XCTAssertEqual(affectedSnapshot.textContent, affectedHistory.textContent)
    }

    func testAttachTag_whenHistoryAlreadyHasTwentyDistinctTags_shouldRejectOnlyNewAssociation() throws {
        let history = try historyRepository.saveText(
            "bounded association payload",
            sourceApp: nil,
            sourceBundleID: nil
        )
        var existing: [HistoryTag] = []
        for index in 1...20 {
            let tag = try tagRepository.createOrReuseTag(named: "Tag \(index)")
            try tagRepository.attachTag(id: tag.id, toHistoryID: history.id)
            existing.append(tag)
        }
        let unused = try tagRepository.createOrReuseTag(named: "Tag 21")

        XCTAssertThrowsError(try tagRepository.attachTag(id: unused.id, toHistoryID: history.id)) {
            XCTAssertEqual(
                $0 as? HistoryTagRepositoryError,
                .associationLimitExceeded(maximum: 20)
            )
            XCTAssertFalse(String(reflecting: $0).contains("bounded association payload"))
            XCTAssertFalse(String(reflecting: $0).contains("Tag 21"))
        }

        XCTAssertEqual(
            try tagRepository.fetchTags(forHistoryID: history.id).map(\.id).sorted(),
            existing.map(\.id).sorted()
        )
        XCTAssertTrue(try tagRepository.fetchAllTags().contains(unused))
    }

    func testDeletingHistory_shouldCascadeOnlyAssociationAndKeepReusableUnusedTag() throws {
        let history = try historyRepository.saveText(
            "history selected for deletion",
            sourceApp: nil,
            sourceBundleID: nil
        )
        let tag = try tagRepository.createOrReuseTag(named: "Keep reusable")
        try tagRepository.attachTag(id: tag.id, toHistoryID: history.id)

        try historyRepository.deleteItem(id: history.id)

        XCTAssertNil(try historyRepository.historyItem(id: history.id))
        XCTAssertEqual(try scalarInt("SELECT COUNT(*) FROM history_tags;"), 0)
        XCTAssertEqual(try tagRepository.fetchAllTags(), [tag])
    }

    func testRepositoryErrors_shouldBeTypedAndNeverContainUserPayload() throws {
        let secretTagInput = "private-tag\u{0000}do-not-log"
        XCTAssertThrowsError(try tagRepository.createOrReuseTag(named: secretTagInput)) {
            XCTAssertEqual($0 as? UnicodeIdentityValidationError, .containsControlCharacter)
            XCTAssertFalse(String(reflecting: $0).contains("private-tag"))
            XCTAssertFalse(String(reflecting: $0).contains("do-not-log"))
        }

        let existingTag = try tagRepository.createOrReuseTag(named: "Existing")
        XCTAssertThrowsError(try tagRepository.attachTag(id: existingTag.id, toHistoryID: Int64.max)) {
            XCTAssertEqual($0 as? HistoryTagRepositoryError, .historyNotFound)
            XCTAssertFalse(String(reflecting: $0).contains(String(Int64.max)))
        }
        let history = try historyRepository.saveText(
            "payload-free missing tag fixture",
            sourceApp: nil,
            sourceBundleID: nil
        )
        XCTAssertThrowsError(try tagRepository.attachTag(id: Int64.max, toHistoryID: history.id)) {
            XCTAssertEqual($0 as? HistoryTagRepositoryError, .tagNotFound)
            XCTAssertFalse(String(reflecting: $0).contains(String(Int64.max)))
            XCTAssertFalse(String(reflecting: $0).contains("payload-free missing tag fixture"))
        }
    }

    func testConcurrentEquivalentCreateAndDuplicateAttach_shouldConvergeAcrossIndependentConnections() async throws {
        let history = try historyRepository.saveText(
            "concurrency payload",
            sourceApp: nil,
            sourceBundleID: nil
        )
        let historyID = history.id
        let createGate = TwoPartyTagRepositoryGate()
        let databaseURL = temporary.url
        let createdIDs = try await withThrowingTaskGroup(of: Int64.self) { group in
            for input in [" Cafe\u{301} ", "ＣＡＦÉ"] {
                group.addTask {
                    await createGate.wait()
                    let connection = try DatabaseConnection(databaseURL: databaseURL)
                    defer { try? connection.close() }
                    return try HistoryTagRepository(database: connection)
                        .createOrReuseTag(named: input).id
                }
            }
            return try await group.reduce(into: []) { $0.append($1) }
        }

        XCTAssertEqual(Set(createdIDs).count, 1)
        XCTAssertEqual(try scalarInt("SELECT COUNT(*) FROM tags;"), 1)

        let tagID = try XCTUnwrap(createdIDs.first)
        let attachGate = TwoPartyTagRepositoryGate()
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<2 {
                group.addTask {
                    await attachGate.wait()
                    let connection = try DatabaseConnection(databaseURL: databaseURL)
                    defer { try? connection.close() }
                    try HistoryTagRepository(database: connection)
                        .attachTag(id: tagID, toHistoryID: historyID)
                }
            }
            try await group.waitForAll()
        }

        XCTAssertEqual(try scalarInt("SELECT COUNT(*) FROM history_tags;"), 1)
        XCTAssertEqual(try tagRepository.fetchTags(forHistoryID: historyID).map(\.id), [tagID])
    }

    private func scalarInt(_ sql: String) throws -> Int {
        let statement = try temporary.connection.prepare(sql)
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else {
            throw DatabaseError.stepFailed(temporary.connection.lastErrorMessage)
        }
        return Int(sqlite3_column_int64(statement, 0))
    }
}

private actor TwoPartyTagRepositoryGate {
    private var continuations: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        await withCheckedContinuation { continuation in
            continuations.append(continuation)
            guard continuations.count == 2 else { return }
            let ready = continuations
            continuations.removeAll()
            for continuation in ready {
                continuation.resume()
            }
        }
    }
}
