import SQLite3
import XCTest

@testable import MacPasteHistory

final class SmartCollectionRepositoryTests: XCTestCase {
    private var temporary: TemporaryDatabase!
    private var repository: SmartCollectionRepository!

    override func setUpWithError() throws {
        temporary = try TemporaryDatabase()
        try MigrationManager(database: temporary.connection).migrate()
        repository = SmartCollectionRepository(database: temporary.connection)
    }
    override func tearDown() {
        repository = nil
        temporary?.remove()
        temporary = nil
    }

    func testCreate_shouldNormalizeNameAndRejectEquivalentDuplicateWithoutChangingExistingCollections() throws {
        let created = try repository.create(
            name: "\u{3000}Cafe\u{301}\u{00A0}",
            query: "tag:\"Café\" app:Editor"
        )

        XCTAssertEqual(created.name, "Café")
        XCTAssertEqual(created.normalizedNameKey, "café")
        XCTAssertEqual(created.query, "tag:\"Café\" app:Editor")
        XCTAssertEqual(created.queryVersion, 1)
        XCTAssertEqual(created.sortOrder, 0)

        XCTAssertThrowsError(try repository.create(name: "ＣＡＦÉ", query: "type:text")) { error in
            XCTAssertEqual(error as? SmartCollectionRepositoryError, .duplicateName)
        }
        XCTAssertEqual(try repository.fetchCollections().map(\.id), [created.id])
    }

    func testCreate_shouldValidateNameAndQueryBoundsAndPreserveOriginalQueryText() throws {
        let query = " tag:\"Design System\"   fav:true "
        let created = try repository.create(name: "  Weekly Review  ", query: query)

        XCTAssertEqual(created.name, "Weekly Review")
        XCTAssertEqual(created.query, query)
        XCTAssertEqual(try repository.fetchCollection(id: created.id)?.query, query)

        XCTAssertThrowsError(try repository.create(name: " ", query: "type:text")) { error in
            XCTAssertEqual(error as? SmartCollectionRepositoryError, .invalidName)
        }
        XCTAssertThrowsError(try repository.create(name: String(repeating: "📌", count: 65), query: "type:text")) {
            XCTAssertEqual($0 as? SmartCollectionRepositoryError, .invalidName)
        }
        XCTAssertThrowsError(try repository.create(name: "Blank Query", query: "\n\t ")) {
            XCTAssertEqual($0 as? SmartCollectionRepositoryError, .invalidQuery)
        }
        XCTAssertThrowsError(try repository.create(name: "Oversized Query", query: String(repeating: "查", count: 513))) {
            XCTAssertEqual($0 as? SmartCollectionRepositoryError, .invalidQuery)
        }
    }

    func testCreate_whenParserReportsIssue_shouldRejectQueryWithoutPersisting() throws {
        XCTAssertThrowsError(try repository.create(name: "Invalid", query: "app:\"unterminated")) {
            XCTAssertEqual($0 as? SmartCollectionRepositoryError, .invalidQuery)
        }
        XCTAssertTrue(try repository.fetchCollections().isEmpty)
    }

    func testCreate_whenOneHundredCollectionsExist_shouldRejectNextCreateWithoutMutatingOrder() throws {
        for index in 0..<100 {
            _ = try repository.create(name: "Collection \(index)", query: "type:text")
        }
        let before = try repository.fetchCollections().map(\.sortOrder)

        XCTAssertThrowsError(try repository.create(name: "Overflow", query: "type:image")) { error in
            XCTAssertEqual(error as? SmartCollectionRepositoryError, .collectionLimitReached)
        }

        let after = try repository.fetchCollections()
        XCTAssertEqual(after.count, 100)
        XCTAssertEqual(after.map(\.sortOrder), before)
    }

    func testFetchCollection_whenStoredQueryVersionIsOne_shouldReturnDefinition() throws {
        try insertRawCollection(name: "Version One", key: "version one", query: "type:text", version: 1, order: 0)

        let fetched = try XCTUnwrap(repository.fetchCollections().first)

        XCTAssertEqual(fetched.name, "Version One")
        XCTAssertEqual(fetched.query, "type:text")
        XCTAssertEqual(fetched.queryVersion, 1)
    }

    func testFetchCollection_whenStoredQueryVersionIsFuture_shouldRejectWithoutRewritingDefinition() throws {
        try insertRawCollection(name: "Future", key: "future", query: "type:text", version: 2, order: 0)

        XCTAssertThrowsError(try repository.fetchCollection(id: 1)) { error in
            XCTAssertEqual(error as? SmartCollectionRepositoryError, .unsupportedQueryVersion(2))
        }

        XCTAssertEqual(try scalarString("SELECT name FROM smart_collections WHERE id = 1;"), "Future")
        XCTAssertEqual(try scalarInt("SELECT query_version FROM smart_collections WHERE id = 1;"), 2)
    }

    func testCRUD_shouldCreateReadUpdateAndDeleteOnlyCollectionDefinitions() throws {
        let created = try repository.create(name: "Screenshots", query: "type:image")

        XCTAssertEqual(try repository.fetchCollection(id: created.id), created)

        let updated = try repository.update(id: created.id, name: "Screenshots Today", query: "type:image after:2026-08-01")
        XCTAssertEqual(updated.id, created.id)
        XCTAssertEqual(updated.name, "Screenshots Today")
        XCTAssertEqual(updated.normalizedNameKey, "screenshots today")
        XCTAssertEqual(updated.query, "type:image after:2026-08-01")
        XCTAssertEqual(updated.queryVersion, 1)
        XCTAssertEqual(updated.sortOrder, created.sortOrder)
        XCTAssertGreaterThanOrEqual(updated.updatedAt.timeIntervalSince1970, created.updatedAt.timeIntervalSince1970)

        try repository.delete(id: created.id)

        XCTAssertNil(try repository.fetchCollection(id: created.id))
        XCTAssertTrue(try repository.fetchCollections().isEmpty)
    }

    func testReorder_shouldPersistDeterministicContiguousOrderAcrossRelaunch() throws {
        let first = try repository.create(name: "First", query: "type:text")
        let second = try repository.create(name: "Second", query: "type:image")
        let third = try repository.create(name: "Third", query: "fav:true")

        try repository.reorder(ids: [third.id, first.id, second.id])

        let reordered = try repository.fetchCollections()
        XCTAssertEqual(reordered.map(\.id), [third.id, first.id, second.id])
        XCTAssertEqual(reordered.map(\.sortOrder), [0, 1, 2])

        try temporary.connection.close()
        let reopenedConnection = try DatabaseConnection(databaseURL: temporary.url)
        defer { try? reopenedConnection.close() }
        let reopenedRepository = SmartCollectionRepository(database: reopenedConnection)

        let persisted = try reopenedRepository.fetchCollections()
        XCTAssertEqual(persisted.map(\.id), [third.id, first.id, second.id])
        XCTAssertEqual(persisted.map(\.sortOrder), [0, 1, 2])
    }

    func testDelete_shouldCompactSortOrderWithoutChangingRemainingDefinitions() throws {
        let first = try repository.create(name: "First", query: "type:text")
        let second = try repository.create(name: "Second", query: "type:image")
        let third = try repository.create(name: "Third", query: "fav:true")

        try repository.delete(id: second.id)

        let remaining = try repository.fetchCollections()
        XCTAssertEqual(remaining.map(\.id), [first.id, third.id])
        XCTAssertEqual(remaining.map(\.sortOrder), [0, 1])
        XCTAssertEqual(remaining.map(\.query), [first.query, third.query])
    }

    func testDeleteCollection_shouldNotDeleteHistoryTagsOrHistoryPayloads() throws {
        let historyID = try insertHistoryText("collection source")
        try insertRawTag(id: 1, name: "Keep", key: "keep")
        try insertHistoryTag(historyID: historyID, tagID: 1)
        let collection = try repository.create(name: "Tagged", query: "tag:Keep")

        try repository.delete(id: collection.id)

        XCTAssertEqual(try scalarInt("SELECT COUNT(*) FROM smart_collections;"), 0)
        XCTAssertEqual(try scalarInt("SELECT COUNT(*) FROM tags WHERE id = 1;"), 1)
        XCTAssertEqual(try scalarInt("SELECT COUNT(*) FROM history_tags WHERE history_id = ?;", binding: historyID), 1)
        XCTAssertEqual(try scalarInt("SELECT COUNT(*) FROM clipboard_history WHERE id = ?;", binding: historyID), 1)
    }

    private func insertRawCollection(
        name: String,
        key: String,
        query: String,
        version: Int,
        order: Int
    ) throws {
        let statement = try temporary.connection.prepare(
            """
            INSERT INTO smart_collections (
                name, normalized_name_key, query, query_version, sort_order, created_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, '2026-08-12T00:00:00Z', '2026-08-12T00:00:00Z');
            """
        )
        defer { sqlite3_finalize(statement) }
        try bindText(name, to: statement, index: 1)
        try bindText(key, to: statement, index: 2)
        try bindText(query, to: statement, index: 3)
        try bindInt(version, to: statement, index: 4)
        try bindInt(order, to: statement, index: 5)
        try stepDone(statement)
    }

    private func insertRawTag(id: Int64, name: String, key: String) throws {
        let statement = try temporary.connection.prepare(
            """
            INSERT INTO tags (id, name, normalized_key, created_at, updated_at)
            VALUES (?, ?, ?, '2026-08-12T00:00:00Z', '2026-08-12T00:00:00Z');
            """
        )
        defer { sqlite3_finalize(statement) }
        try bindInt64(id, to: statement, index: 1)
        try bindText(name, to: statement, index: 2)
        try bindText(key, to: statement, index: 3)
        try stepDone(statement)
    }

    private func insertHistoryTag(historyID: Int64, tagID: Int64) throws {
        let statement = try temporary.connection.prepare(
            """
            INSERT INTO history_tags (history_id, tag_id, created_at)
            VALUES (?, ?, '2026-08-12T00:00:00Z');
            """
        )
        defer { sqlite3_finalize(statement) }
        try bindInt64(historyID, to: statement, index: 1)
        try bindInt64(tagID, to: statement, index: 2)
        try stepDone(statement)
    }

    private func insertHistoryText(_ text: String) throws -> Int64 {
        let item = try ClipboardHistoryRepository(database: temporary.connection).saveText(
            text,
            sourceApp: "Fixture",
            sourceBundleID: "com.example.fixture"
        )
        return item.id
    }

    private func scalarInt(_ sql: String, binding: Int64? = nil) throws -> Int {
        let statement = try temporary.connection.prepare(sql)
        defer { sqlite3_finalize(statement) }
        if let binding {
            try bindInt64(binding, to: statement, index: 1)
        }
        guard sqlite3_step(statement) == SQLITE_ROW else {
            throw DatabaseError.stepFailed(temporary.connection.lastErrorMessage)
        }
        return Int(sqlite3_column_int64(statement, 0))
    }

    private func scalarString(_ sql: String) throws -> String? {
        let statement = try temporary.connection.prepare(sql)
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW,
              let value = sqlite3_column_text(statement, 0) else {
            return nil
        }
        return String(cString: value)
    }

    private func bindText(_ value: String, to statement: OpaquePointer?, index: Int32) throws {
        guard sqlite3_bind_text(statement, index, value, -1, SQLITE_TRANSIENT) == SQLITE_OK else {
            throw DatabaseError.bindFailed(temporary.connection.lastErrorMessage)
        }
    }

    private func bindInt(_ value: Int, to statement: OpaquePointer?, index: Int32) throws {
        guard sqlite3_bind_int64(statement, index, sqlite3_int64(value)) == SQLITE_OK else {
            throw DatabaseError.bindFailed(temporary.connection.lastErrorMessage)
        }
    }

    private func bindInt64(_ value: Int64, to statement: OpaquePointer?, index: Int32) throws {
        guard sqlite3_bind_int64(statement, index, sqlite3_int64(value)) == SQLITE_OK else {
            throw DatabaseError.bindFailed(temporary.connection.lastErrorMessage)
        }
    }

    private func stepDone(_ statement: OpaquePointer?) throws {
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw DatabaseError.stepFailed(temporary.connection.lastErrorMessage)
        }
    }
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
