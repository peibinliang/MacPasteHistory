import SQLite3
import XCTest
@testable import MacPasteHistory

final class FTSIndexLifecycleTests: XCTestCase {
    private var temporary: TemporaryDatabase!
    private var database: DatabaseConnection!
    private var repository: ClipboardHistoryRepository!

    override func setUpWithError() throws {
        try super.setUpWithError()
        temporary = try TemporaryDatabase()
        database = temporary.connection
        try MigrationManager(database: database).migrate()
        repository = ClipboardHistoryRepository(database: database)
    }

    override func tearDownWithError() throws {
        repository = nil
        database = nil
        temporary.remove()
        temporary = nil
        try super.tearDownWithError()
    }

    func testMigrationV7_shouldCreateExternalContentTableTriggersBackfillAndAdvanceVersionWithoutChangingJournal() throws {
        let item = try repository.saveText("preexisting searchable alpha", sourceApp: nil, sourceBundleID: nil)

        XCTAssertEqual(try appliedMigrationVersions(), [1, 2, 3, 4, 5, 6, 7])
        XCTAssertEqual(try journalMode(), "delete")
        XCTAssertTrue(try tableExists("clipboard_history_fts"))
        XCTAssertEqual(
            try Set(triggerNames(for: "clipboard_history")),
            [
                "clipboard_history_fts_ai",
                "clipboard_history_fts_ad",
                "clipboard_history_fts_au_searchable_text"
            ]
        )
        XCTAssertEqual(try matchedRowIDs(for: "preexisting"), [item.id])
    }

    func testHistoryMutations_shouldSynchronizeFTSInsideTheSameSQLiteTransaction() throws {
        let inserted = try repository.saveText("alpha original", sourceApp: nil, sourceBundleID: nil)
        XCTAssertEqual(try matchedRowIDs(for: "alpha"), [inserted.id])

        try database.execute(
            "UPDATE clipboard_history SET searchable_text = 'beta refreshed' WHERE id = \(inserted.id);"
        )
        XCTAssertEqual(try matchedRowIDs(for: "alpha"), [])
        XCTAssertEqual(try matchedRowIDs(for: "beta"), [inserted.id])

        let image = try repository.saveImage(
            StoredClipboardImage(
                fileURL: URL(fileURLWithPath: "/tmp/fts-lifecycle-original.png"),
                thumbnailURL: URL(fileURLWithPath: "/tmp/fts-lifecycle-thumbnail.png"),
                contentHash: "fts-lifecycle-image-hash",
                fileSize: 8,
                width: 2,
                height: 2,
                format: .png
            ),
            sourceApp: nil,
            sourceBundleID: nil
        )
        try repository.saveOCRResult(
            id: image.id,
            text: "invoice ocr searchable",
            detection: ContentDetectionResult(
                type: .plainText,
                confidence: 0.9,
                version: 1,
                detectedAt: Date(timeIntervalSince1970: 1_786_492_800)
            )
        )
        XCTAssertEqual(try matchedRowIDs(for: "invoice"), [image.id])

        let derived = try repository.saveDerivedText(DerivedClipboardRecordRequest(
            text: "derived summary searchable",
            sourceHistoryID: inserted.id,
            actionID: "test-action",
            actionSummary: "Test action",
            sourcePreview: "alpha original",
            sourceHash: "source-hash",
            detection: ContentDetectionResult(
                type: .plainText,
                confidence: 1,
                version: 1,
                detectedAt: Date(timeIntervalSince1970: 1_786_492_801)
            )
        ))
        XCTAssertEqual(try matchedRowIDs(for: "derived"), [derived.id])

        let beforeFavoriteUpdate = try ftsText(rowID: inserted.id)
        try repository.setFavorite(true, id: inserted.id)
        XCTAssertEqual(try ftsText(rowID: inserted.id), beforeFavoriteUpdate)

        try repository.deleteItem(id: image.id)
        XCTAssertEqual(try matchedRowIDs(for: "invoice"), [])
    }

    func testRetentionAndClearOperations_shouldRemoveOnlyDeletedHistoryFromFTS() throws {
        let expired = try repository.saveText("expired retention target", sourceApp: nil, sourceBundleID: nil)
        let retained = try repository.saveText("retained retention target", sourceApp: nil, sourceBundleID: nil)
        try database.execute(
            "UPDATE clipboard_history SET created_at = datetime('now', '-31 days') WHERE id = \(expired.id);"
        )

        try repository.deleteExpiredRecords(retentionDays: 30)

        XCTAssertEqual(try matchedRowIDs(for: "expired"), [])
        XCTAssertEqual(try matchedRowIDs(for: "retained"), [retained.id])

        try repository.clearAllHistory()

        XCTAssertEqual(try rowCount(in: "clipboard_history"), 0)
        XCTAssertEqual(try ftsRowCount(), 0)
    }

    func testRollbackAndNullEmptySearchableText_shouldLeaveFTSCoverageConsistent() throws {
        let committed = try repository.saveText("committed stable text", sourceApp: nil, sourceBundleID: nil)

        XCTAssertThrowsError(try database.inTransaction {
            try database.execute(
                """
                INSERT INTO clipboard_history (
                    content_type, text_content, content_hash, text_length, searchable_text,
                    first_captured_at, last_captured_at, capture_count
                )
                VALUES ('text', 'rolled back secret payload', 'fts-rollback-hash', 26,
                        'rolled back secret payload', CURRENT_TIMESTAMP, CURRENT_TIMESTAMP, 1);
                """
            )
            throw FixtureRollbackError.abort
        })

        XCTAssertEqual(try matchedRowIDs(for: "rolled"), [])
        XCTAssertEqual(try matchedRowIDs(for: "committed"), [committed.id])

        try database.execute("UPDATE clipboard_history SET searchable_text = '' WHERE id = \(committed.id);")
        XCTAssertEqual(try matchedRowIDs(for: "committed"), [])
        XCTAssertEqual(try coverageMismatches(), [])

        try database.execute("UPDATE clipboard_history SET searchable_text = NULL WHERE id = \(committed.id);")
        XCTAssertEqual(try matchedRowIDs(for: "committed"), [])
        XCTAssertEqual(try coverageMismatches(), [])
    }

    private func appliedMigrationVersions() throws -> [Int] {
        let statement = try database.prepare("SELECT version FROM schema_migrations ORDER BY version ASC;")
        defer { sqlite3_finalize(statement) }
        var versions: [Int] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            versions.append(Int(sqlite3_column_int(statement, 0)))
        }
        return versions
    }

    private func journalMode() throws -> String {
        let statement = try database.prepare("PRAGMA journal_mode;")
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else {
            throw DatabaseError.stepFailed(database.lastErrorMessage)
        }
        return String(cString: sqlite3_column_text(statement, 0)).lowercased()
    }

    private func tableExists(_ tableName: String) throws -> Bool {
        let statement = try database.prepare(
            "SELECT 1 FROM sqlite_master WHERE type IN ('table', 'virtual table') AND name = ? LIMIT 1;"
        )
        defer { sqlite3_finalize(statement) }
        try bindTestText(tableName, to: statement, index: 1)
        return sqlite3_step(statement) == SQLITE_ROW
    }

    private func triggerNames(for tableName: String) throws -> [String] {
        let statement = try database.prepare(
            "SELECT name FROM sqlite_master WHERE type = 'trigger' AND tbl_name = ? ORDER BY name ASC;"
        )
        defer { sqlite3_finalize(statement) }
        try bindTestText(tableName, to: statement, index: 1)
        var names: [String] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            names.append(String(cString: sqlite3_column_text(statement, 0)))
        }
        return names
    }

    private func matchedRowIDs(for literal: String) throws -> [Int64] {
        let statement = try database.prepare(
            "SELECT rowid FROM clipboard_history_fts WHERE searchable_text MATCH ? ORDER BY rowid ASC;"
        )
        defer { sqlite3_finalize(statement) }
        try bindTestText("\"\(literal)\"", to: statement, index: 1)
        var ids: [Int64] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            ids.append(sqlite3_column_int64(statement, 0))
        }
        return ids
    }

    private func ftsText(rowID: Int64) throws -> String? {
        let statement = try database.prepare(
            "SELECT searchable_text FROM clipboard_history_fts WHERE rowid = ? LIMIT 1;"
        )
        defer { sqlite3_finalize(statement) }
        try bindTestInt64(rowID, to: statement, index: 1)
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        guard sqlite3_column_type(statement, 0) != SQLITE_NULL else { return nil }
        return String(cString: sqlite3_column_text(statement, 0))
    }

    private func rowCount(in tableName: String) throws -> Int {
        let statement = try database.prepare("SELECT COUNT(*) FROM \(tableName);")
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else {
            throw DatabaseError.stepFailed(database.lastErrorMessage)
        }
        return Int(sqlite3_column_int(statement, 0))
    }

    private func ftsRowCount() throws -> Int {
        try rowCount(in: "clipboard_history_fts")
    }

    private func coverageMismatches() throws -> [Int64] {
        let statement = try database.prepare(
            """
            SELECT id FROM clipboard_history
            WHERE COALESCE(searchable_text, '') = ''
              AND id IN (SELECT rowid FROM clipboard_history_fts)
            ORDER BY id ASC;
            """
        )
        defer { sqlite3_finalize(statement) }
        var ids: [Int64] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            ids.append(sqlite3_column_int64(statement, 0))
        }
        return ids
    }
}

private enum FixtureRollbackError: Error {
    case abort
}

private func bindTestText(_ value: String, to statement: OpaquePointer?, index: Int32) throws {
    guard sqlite3_bind_text(statement, index, value, -1, SQLITE_TRANSIENT) == SQLITE_OK else {
        throw DatabaseError.bindFailed("Failed to bind test text")
    }
}

private func bindTestInt64(_ value: Int64, to statement: OpaquePointer?, index: Int32) throws {
    guard sqlite3_bind_int64(statement, index, value) == SQLITE_OK else {
        throw DatabaseError.bindFailed("Failed to bind test integer")
    }
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
