import SQLite3
import XCTest

@testable import MacPasteHistory

final class MigrationManagerV5Tests: XCTestCase {
    func testMigrate_whenDatabaseIsNew_shouldCreatePinnedSlotsSchema() throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }

        try MigrationManager(database: temporary.connection).migrate()

        XCTAssertTrue(try tableExists("pinned_slots", in: temporary.connection))
        XCTAssertEqual(try versionRowCount(5, in: temporary.connection), 1)
        XCTAssertTrue(requiredColumns.isSubset(of: try columnNames(
            in: "pinned_slots",
            database: temporary.connection
        )))
    }

    func testMigrate_whenVersion4DatabaseExists_shouldUpgradeWithoutChangingExistingHistory() throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        try createVersion4Database(on: temporary.connection)
        try temporary.connection.execute(
            """
            INSERT INTO clipboard_history (
                content_type, text_content, content_hash, text_length,
                searchable_text, first_captured_at, last_captured_at
            ) VALUES (
                'text', 'existing value', 'v5-upgrade-history', 14,
                'existing value', CURRENT_TIMESTAMP, CURRENT_TIMESTAMP
            );
            """
        )

        try MigrationManager(database: temporary.connection).migrate()

        XCTAssertEqual(try versionRowCount(5, in: temporary.connection), 1)
        XCTAssertEqual(try scalarInt(
            "SELECT COUNT(*) FROM clipboard_history WHERE content_hash = 'v5-upgrade-history';",
            database: temporary.connection
        ), 1)
    }

    func testPinnedSlotsSchema_shouldRejectSlotNumbersOutsideOneThroughNine() throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        try MigrationManager(database: temporary.connection).migrate()

        XCTAssertThrowsError(try insertMinimalSlot(number: 0, database: temporary.connection))
        XCTAssertThrowsError(try insertMinimalSlot(number: 10, database: temporary.connection))
        XCTAssertNoThrow(try insertMinimalSlot(number: 1, database: temporary.connection))
        XCTAssertNoThrow(try insertMinimalSlot(number: 9, database: temporary.connection))
    }

    func testMigrate_whenVersion5Fails_shouldRollbackSchemaAndVersionRow() throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        try createVersion4Database(on: temporary.connection)
        try temporary.connection.execute(
            "CREATE VIEW pinned_slots AS SELECT 1 AS incompatible_schema;"
        )

        XCTAssertThrowsError(try MigrationManager(database: temporary.connection).migrate())

        XCTAssertEqual(try versionRowCount(5, in: temporary.connection), 0)
        XCTAssertEqual(try objectType(named: "pinned_slots", database: temporary.connection), "view")
    }

    func testMigrate_whenDatabaseReopens_shouldPreservePinnedSlotRowsAndSingleVersionRecord() throws {
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("sqlite")
        defer { removeDatabaseFiles(at: databaseURL) }

        var firstConnection: DatabaseConnection? = try DatabaseConnection(databaseURL: databaseURL)
        guard let firstConnection else {
            XCTFail("Expected first database connection")
            return
        }
        try MigrationManager(database: firstConnection).migrate()
        try insertMinimalSlot(number: 4, database: firstConnection)
        try firstConnection.close()

        let reopened = try DatabaseConnection(databaseURL: databaseURL)
        defer { try? reopened.close() }
        try MigrationManager(database: reopened).migrate()

        XCTAssertEqual(try scalarInt(
            "SELECT COUNT(*) FROM pinned_slots WHERE slot_number = 4;",
            database: reopened
        ), 1)
        XCTAssertEqual(try versionRowCount(5, in: reopened), 1)
    }

    private func createVersion4Database(on database: DatabaseConnection) throws {
        try MigrationManager(database: database).migrate()
        if try tableExists("pinned_slots", in: database) {
            try database.execute("DROP TABLE pinned_slots;")
        }
        try database.execute("DELETE FROM schema_migrations WHERE version = 5;")
    }

    private func insertMinimalSlot(number: Int, database: DatabaseConnection) throws {
        let statement = try database.prepare(
            """
            INSERT INTO pinned_slots (slot_number, snapshot_kind, text_content)
            VALUES (?, 'customText', 'fixture');
            """
        )
        defer { sqlite3_finalize(statement) }
        guard sqlite3_bind_int(statement, 1, Int32(number)) == SQLITE_OK else {
            throw DatabaseError.bindFailed(database.lastErrorMessage)
        }
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw DatabaseError.stepFailed(database.lastErrorMessage)
        }
    }

    private func tableExists(_ name: String, in database: DatabaseConnection) throws -> Bool {
        try objectType(named: name, database: database) == "table"
    }

    private func objectType(named name: String, database: DatabaseConnection) throws -> String? {
        let statement = try database.prepare(
            "SELECT type FROM sqlite_master WHERE name = ? LIMIT 1;"
        )
        defer { sqlite3_finalize(statement) }
        guard sqlite3_bind_text(statement, 1, name, -1, SQLITE_TRANSIENT) == SQLITE_OK else {
            throw DatabaseError.bindFailed(database.lastErrorMessage)
        }
        guard sqlite3_step(statement) == SQLITE_ROW,
              let value = sqlite3_column_text(statement, 0) else {
            return nil
        }
        return String(cString: value)
    }

    private func columnNames(in table: String, database: DatabaseConnection) throws -> Set<String> {
        let statement = try database.prepare("PRAGMA table_info(\(table));")
        defer { sqlite3_finalize(statement) }
        var names: Set<String> = []
        while sqlite3_step(statement) == SQLITE_ROW {
            if let value = sqlite3_column_text(statement, 1) {
                names.insert(String(cString: value))
            }
        }
        return names
    }

    private func versionRowCount(_ version: Int32, in database: DatabaseConnection) throws -> Int {
        let statement = try database.prepare(
            "SELECT COUNT(*) FROM schema_migrations WHERE version = ?;"
        )
        defer { sqlite3_finalize(statement) }
        guard sqlite3_bind_int(statement, 1, version) == SQLITE_OK,
              sqlite3_step(statement) == SQLITE_ROW else {
            throw DatabaseError.stepFailed(database.lastErrorMessage)
        }
        return Int(sqlite3_column_int(statement, 0))
    }

    private func scalarInt(_ sql: String, database: DatabaseConnection) throws -> Int {
        let statement = try database.prepare(sql)
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else {
            throw DatabaseError.stepFailed(database.lastErrorMessage)
        }
        return Int(sqlite3_column_int64(statement, 0))
    }

    private func removeDatabaseFiles(at url: URL) {
        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.removeItem(at: URL(fileURLWithPath: url.path + "-shm"))
        try? FileManager.default.removeItem(at: URL(fileURLWithPath: url.path + "-wal"))
    }

    private var requiredColumns: Set<String> {
        [
            "slot_number", "snapshot_kind", "text_content", "source_kind", "source_history_id",
            "file_path", "thumbnail_path", "image_format", "file_size", "image_width", "image_height",
            "revision", "reuse_copy_count", "paste_count", "last_reuse_copied_at", "last_pasted_at",
            "created_at", "updated_at"
        ]
    }
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
