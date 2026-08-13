import SQLite3
import XCTest

@testable import MacPasteHistory

final class MigrationManagerV7Tests: XCTestCase {
    func testMigrate_whenDatabaseIsNew_shouldCreateExactExternalContentSchemaAndKeepDeleteJournal() throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }

        try MigrationManager(database: temporary.connection).migrate()

        XCTAssertEqual(try migrationCount(version: 7, database: temporary.connection), 1)
        XCTAssertEqual(try scalarInt("PRAGMA user_version;", database: temporary.connection), 7)
        XCTAssertEqual(try scalarText("PRAGMA journal_mode;", database: temporary.connection), "delete")
        XCTAssertEqual(
            normalizeSQL(try objectSQL(named: "clipboard_history_fts", database: temporary.connection)),
            normalizeSQL(
                """
                CREATE VIRTUAL TABLE clipboard_history_fts USING fts5(
                    searchable_text,
                    content='clipboard_history',
                    content_rowid='id',
                    tokenize='trigram'
                )
                """
            )
        )
        XCTAssertEqual(
            try triggerNames(database: temporary.connection),
            [
                "clipboard_history_fts_ad",
                "clipboard_history_fts_ai",
                "clipboard_history_fts_au_searchable_text"
            ]
        )
    }

    func testMigrate_whenVersion6DatabaseExists_shouldBackfillEveryExistingSearchableRow() throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        try createVersion6Baseline(database: temporary.connection)
        try insertHistory(id: 701, text: "alpha historical payload", database: temporary.connection)
        try insertHistory(id: 702, text: "beta historical payload", database: temporary.connection)

        try MigrationManager(database: temporary.connection).migrate()

        XCTAssertEqual(try matchedRowIDs("historical", database: temporary.connection), [701, 702])
        XCTAssertEqual(try scalarInt("SELECT COUNT(*) FROM clipboard_history;", database: temporary.connection), 2)
        XCTAssertEqual(try migrationCount(version: 7, database: temporary.connection), 1)
        XCTAssertEqual(try scalarInt("PRAGMA user_version;", database: temporary.connection), 7)
    }

    func testV7Triggers_shouldSynchronizeInsertDeleteAndSearchableTextUpdateUsingExternalContentProtocol() throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        try MigrationManager(database: temporary.connection).migrate()

        let triggerSQL = try triggerDefinitions(database: temporary.connection)
        XCTAssertEqual(Set(triggerSQL.keys), [
            "clipboard_history_fts_ai",
            "clipboard_history_fts_ad",
            "clipboard_history_fts_au_searchable_text"
        ])
        XCTAssertTrue(try XCTUnwrap(triggerSQL["clipboard_history_fts_ai"]).contains("AFTER INSERT"))
        XCTAssertTrue(try XCTUnwrap(triggerSQL["clipboard_history_fts_ad"]).contains("'delete'"))
        let updateTrigger = try XCTUnwrap(triggerSQL["clipboard_history_fts_au_searchable_text"])
        XCTAssertTrue(updateTrigger.contains("UPDATE OF searchable_text"))
        XCTAssertTrue(updateTrigger.contains("'delete'"))

        try insertHistory(id: 711, text: "inserted needle", database: temporary.connection)
        XCTAssertEqual(try matchedRowIDs("needle", database: temporary.connection), [711])

        try temporary.connection.execute(
            "UPDATE clipboard_history SET searchable_text = 'updated marker' WHERE id = 711;"
        )
        XCTAssertEqual(try matchedRowIDs("needle", database: temporary.connection), [])
        XCTAssertEqual(try matchedRowIDs("marker", database: temporary.connection), [711])

        try temporary.connection.execute("DELETE FROM clipboard_history WHERE id = 711;")
        XCTAssertEqual(try matchedRowIDs("marker", database: temporary.connection), [])
    }

    func testMigrate_whenV7DDLConflicts_shouldRollbackAndPreserveV6HistoryThenRetryCleanly() throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        try createVersion6Baseline(database: temporary.connection)
        try insertHistory(id: 721, text: "rollback survivor", database: temporary.connection)
        try temporary.connection.execute(
            "CREATE VIEW clipboard_history_fts AS SELECT 1 AS incompatible_schema;"
        )

        XCTAssertThrowsError(try MigrationManager(database: temporary.connection).migrate())

        XCTAssertEqual(try objectType(named: "clipboard_history_fts", database: temporary.connection), "view")
        XCTAssertEqual(try triggerNames(database: temporary.connection), [])
        XCTAssertEqual(try migrationCount(version: 7, database: temporary.connection), 0)
        XCTAssertEqual(try scalarInt("PRAGMA user_version;", database: temporary.connection), 6)
        XCTAssertEqual(
            try scalarText("SELECT searchable_text FROM clipboard_history WHERE id = 721;", database: temporary.connection),
            "rollback survivor"
        )

        try temporary.connection.execute("DROP VIEW clipboard_history_fts;")
        try MigrationManager(database: temporary.connection).migrate()

        XCTAssertEqual(try matchedRowIDs("survivor", database: temporary.connection), [721])
        XCTAssertEqual(try migrationCount(version: 7, database: temporary.connection), 1)
        XCTAssertEqual(try scalarInt("PRAGMA user_version;", database: temporary.connection), 7)
    }

    func testMigrate_whenFTS5TrigramIsUnavailable_shouldPreserveV6HistoryAndRemainRetryable() throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        try createVersion6Baseline(database: temporary.connection)
        try insertHistory(id: 731, text: "capability survivor", database: temporary.connection)
        let unsupportedCapabilities = FTS5Capabilities(
            supportsFTS5: true,
            supportsTrigramTokenizer: false
        )
        let unsupportedMigrator = MigrationManager(
            database: temporary.connection,
            capabilityProbe: { unsupportedCapabilities }
        )

        let unavailableCapability = try unsupportedMigrator.migrate()
        XCTAssertEqual(unavailableCapability, .unavailable)

        XCTAssertNil(try objectType(named: "clipboard_history_fts", database: temporary.connection))
        XCTAssertEqual(try triggerNames(database: temporary.connection), [])
        XCTAssertEqual(try migrationCount(version: 7, database: temporary.connection), 0)
        XCTAssertEqual(try scalarInt("PRAGMA user_version;", database: temporary.connection), 6)
        XCTAssertEqual(
            try scalarText(
                "SELECT searchable_text FROM clipboard_history WHERE id = 731;",
                database: temporary.connection
            ),
            "capability survivor"
        )
        let repository = ClipboardHistoryRepository(database: temporary.connection)
        let captured = try repository.saveText(
            "capture remains available without trigram",
            sourceApp: nil,
            sourceBundleID: nil
        )
        XCTAssertEqual(
            try repository.fetchHistory(query: HistoryQuery(limit: 10)).first?.id,
            captured.id
        )

        let availableCapability = try MigrationManager(database: temporary.connection).migrate()

        XCTAssertEqual(availableCapability, .available)
        XCTAssertEqual(try matchedRowIDs("survivor", database: temporary.connection), [731])
        XCTAssertEqual(try migrationCount(version: 7, database: temporary.connection), 1)
        XCTAssertEqual(try scalarInt("PRAGMA user_version;", database: temporary.connection), 7)
    }

    func testDatabaseInitializer_whenSearchV2IsUnavailable_shouldExposeCapabilityAndKeepConnection() throws {
        let supportURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: supportURL) }
        let applicationSupportService = ApplicationSupportService(
            applicationSupportOverrideURL: supportURL
        )
        try applicationSupportService.createRequiredDirectories()
        let initializer = DatabaseInitializer(
            applicationSupportService: applicationSupportService,
            logger: Logger(category: "SearchV2CapabilityFallbackTests"),
            capabilityProbe: {
                FTS5Capabilities(supportsFTS5: true, supportsTrigramTokenizer: false)
            }
        )

        try initializer.initializeDatabase()

        XCTAssertEqual(initializer.searchV2Capability, .unavailable)
        XCTAssertNotNil(initializer.currentDatabase())
    }

    func testMigrate_whenV7IsRecordedButRuntimeCapabilityIsUnavailable_shouldReportUnavailable() throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        XCTAssertEqual(try MigrationManager(database: temporary.connection).migrate(), .available)
        let unsupportedMigrator = MigrationManager(
            database: temporary.connection,
            capabilityProbe: {
                FTS5Capabilities(supportsFTS5: true, supportsTrigramTokenizer: false)
            }
        )

        let capability = try unsupportedMigrator.migrate()

        XCTAssertEqual(capability, .unavailable)
        XCTAssertEqual(try migrationCount(version: 7, database: temporary.connection), 1)
        XCTAssertEqual(try scalarInt("PRAGMA user_version;", database: temporary.connection), 7)
    }

    func testMigrate_whenV7IsRecordedButInstalledSchemaIsStale_shouldReportUnavailable() throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        XCTAssertEqual(try MigrationManager(database: temporary.connection).migrate(), .available)
        try temporary.connection.execute("DROP TRIGGER clipboard_history_fts_au_searchable_text;")

        let capability = try MigrationManager(database: temporary.connection).migrate()

        XCTAssertEqual(capability, .unavailable)
        XCTAssertEqual(try migrationCount(version: 7, database: temporary.connection), 1)
        XCTAssertEqual(try scalarInt("PRAGMA user_version;", database: temporary.connection), 7)
    }

    func testMigrate_whenRebuiltIndexIsMissingBaseRow_shouldRollbackV7AndRetryWithoutLosingV6History() throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        try createVersion6Baseline(database: temporary.connection)
        try insertHistory(id: 741, text: "missing coverage survivor", database: temporary.connection)
        let faultyMigrator = MigrationManager(
            database: temporary.connection,
            migrationHooks: FTS5MigrationHooks(afterRebuildBeforeVerification: {
                try temporary.connection.execute(
                    """
                    INSERT INTO clipboard_history_fts(
                        clipboard_history_fts, rowid, searchable_text
                    ) VALUES ('delete', 741, 'missing coverage survivor');
                    """
                )
            })
        )

        XCTAssertThrowsError(try faultyMigrator.migrate()) { error in
            XCTAssertEqual(error as? MigrationError, .searchV2CoverageMismatch)
        }

        try assertV7Rollback(
            preservedHistoryID: 741,
            preservedText: "missing coverage survivor",
            database: temporary.connection
        )

        try MigrationManager(database: temporary.connection).migrate()

        XCTAssertEqual(try matchedRowIDs("survivor", database: temporary.connection), [741])
        XCTAssertEqual(try migrationCount(version: 7, database: temporary.connection), 1)
        XCTAssertEqual(try scalarInt("PRAGMA user_version;", database: temporary.connection), 7)
    }

    func testMigrate_whenRebuiltIndexContainsExtraRow_shouldRollbackV7AndRetryWithoutLosingV6History() throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        try createVersion6Baseline(database: temporary.connection)
        try insertHistory(id: 751, text: "extra coverage survivor", database: temporary.connection)
        let faultyMigrator = MigrationManager(
            database: temporary.connection,
            migrationHooks: FTS5MigrationHooks(afterRebuildBeforeVerification: {
                try temporary.connection.execute(
                    """
                    INSERT INTO clipboard_history_fts(rowid, searchable_text)
                    VALUES (999751, 'extra coverage orphan');
                    """
                )
            })
        )

        XCTAssertThrowsError(try faultyMigrator.migrate()) { error in
            XCTAssertEqual(error as? MigrationError, .searchV2CoverageMismatch)
        }

        try assertV7Rollback(
            preservedHistoryID: 751,
            preservedText: "extra coverage survivor",
            database: temporary.connection
        )

        try MigrationManager(database: temporary.connection).migrate()

        XCTAssertEqual(try matchedRowIDs("survivor", database: temporary.connection), [751])
        XCTAssertEqual(try migrationCount(version: 7, database: temporary.connection), 1)
        XCTAssertEqual(try scalarInt("PRAGMA user_version;", database: temporary.connection), 7)
    }

    func testMigrate_whenCoverageVerificationThrows_shouldRollbackV7AndRetryWithoutLosingV6History() throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        try createVersion6Baseline(database: temporary.connection)
        try insertHistory(id: 761, text: "verification fault survivor", database: temporary.connection)
        let faultyMigrator = MigrationManager(
            database: temporary.connection,
            migrationHooks: FTS5MigrationHooks(afterRebuildBeforeVerification: {
                throw InjectedCoverageVerificationError()
            })
        )

        XCTAssertThrowsError(try faultyMigrator.migrate()) { error in
            XCTAssertTrue(error is InjectedCoverageVerificationError)
        }

        try assertV7Rollback(
            preservedHistoryID: 761,
            preservedText: "verification fault survivor",
            database: temporary.connection
        )

        try MigrationManager(database: temporary.connection).migrate()

        XCTAssertEqual(try matchedRowIDs("survivor", database: temporary.connection), [761])
        XCTAssertEqual(try migrationCount(version: 7, database: temporary.connection), 1)
        XCTAssertEqual(try scalarInt("PRAGMA user_version;", database: temporary.connection), 7)
    }

    private func createVersion6Baseline(database: DatabaseConnection) throws {
        try MigrationManager(database: database).migrate()
        for trigger in try triggerNames(database: database) {
            try database.execute("DROP TRIGGER \(trigger);")
        }
        if try objectType(named: "clipboard_history_fts", database: database) == "table" {
            try database.execute("DROP TABLE clipboard_history_fts;")
        }
        try database.execute("DELETE FROM schema_migrations WHERE version = 7;")
        try database.execute("PRAGMA user_version = 6;")
    }

    private func insertHistory(id: Int, text: String, database: DatabaseConnection) throws {
        let statement = try database.prepare(
            """
            INSERT INTO clipboard_history (
                id, content_type, text_content, content_hash, text_length,
                searchable_text, first_captured_at, last_captured_at
            ) VALUES (?, 'text', ?, ?, ?, ?, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP);
            """
        )
        defer { sqlite3_finalize(statement) }
        XCTAssertEqual(sqlite3_bind_int64(statement, 1, Int64(id)), SQLITE_OK)
        XCTAssertEqual(sqlite3_bind_text(statement, 2, text, -1, SQLITE_TRANSIENT), SQLITE_OK)
        XCTAssertEqual(sqlite3_bind_text(statement, 3, "v7-\(id)", -1, SQLITE_TRANSIENT), SQLITE_OK)
        XCTAssertEqual(sqlite3_bind_int(statement, 4, Int32(text.count)), SQLITE_OK)
        XCTAssertEqual(sqlite3_bind_text(statement, 5, text, -1, SQLITE_TRANSIENT), SQLITE_OK)
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw DatabaseError.stepFailed(database.lastErrorMessage)
        }
    }

    private func assertV7Rollback(
        preservedHistoryID: Int,
        preservedText: String,
        database: DatabaseConnection,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        XCTAssertNil(
            try objectType(named: "clipboard_history_fts", database: database),
            file: file,
            line: line
        )
        XCTAssertEqual(
            try strings(
                "SELECT name FROM sqlite_master WHERE name LIKE 'clipboard_history_fts%' ORDER BY name;",
                database: database
            ),
            [],
            file: file,
            line: line
        )
        XCTAssertEqual(try triggerNames(database: database), [], file: file, line: line)
        XCTAssertEqual(try migrationCount(version: 7, database: database), 0, file: file, line: line)
        XCTAssertEqual(try scalarInt("PRAGMA user_version;", database: database), 6, file: file, line: line)
        XCTAssertEqual(
            try scalarText(
                "SELECT searchable_text FROM clipboard_history WHERE id = \(preservedHistoryID);",
                database: database
            ),
            preservedText,
            file: file,
            line: line
        )
    }

    private func matchedRowIDs(_ term: String, database: DatabaseConnection) throws -> [Int64] {
        let statement = try database.prepare(
            "SELECT rowid FROM clipboard_history_fts WHERE clipboard_history_fts MATCH ? ORDER BY rowid;"
        )
        defer { sqlite3_finalize(statement) }
        guard sqlite3_bind_text(statement, 1, term, -1, SQLITE_TRANSIENT) == SQLITE_OK else {
            throw DatabaseError.bindFailed(database.lastErrorMessage)
        }
        var ids: [Int64] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW:
                ids.append(sqlite3_column_int64(statement, 0))
            case SQLITE_DONE:
                return ids
            default:
                throw DatabaseError.stepFailed(database.lastErrorMessage)
            }
        }
    }

    private func migrationCount(version: Int, database: DatabaseConnection) throws -> Int {
        try scalarInt(
            "SELECT COUNT(*) FROM schema_migrations WHERE version = \(version);",
            database: database
        )
    }

    private func triggerNames(database: DatabaseConnection) throws -> [String] {
        try strings(
            "SELECT name FROM sqlite_master WHERE type = 'trigger' AND name LIKE 'clipboard_history_fts_%' ORDER BY name;",
            database: database
        )
    }

    private func triggerDefinitions(database: DatabaseConnection) throws -> [String: String] {
        let statement = try database.prepare(
            "SELECT name, sql FROM sqlite_master WHERE type = 'trigger' AND name LIKE 'clipboard_history_fts_%';"
        )
        defer { sqlite3_finalize(statement) }
        var definitions: [String: String] = [:]
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let nameValue = sqlite3_column_text(statement, 0),
                  let sqlValue = sqlite3_column_text(statement, 1) else {
                throw DatabaseError.invalidInput("Missing trigger metadata")
            }
            definitions[String(cString: nameValue)] = String(cString: sqlValue)
        }
        return definitions
    }

    private func objectSQL(named name: String, database: DatabaseConnection) throws -> String {
        try scalarText(
            "SELECT sql FROM sqlite_master WHERE name = '\(name)' LIMIT 1;",
            database: database
        )
    }

    private func objectType(named name: String, database: DatabaseConnection) throws -> String? {
        let statement = try database.prepare(
            "SELECT type FROM sqlite_master WHERE name = ? LIMIT 1;"
        )
        defer { sqlite3_finalize(statement) }
        guard sqlite3_bind_text(statement, 1, name, -1, SQLITE_TRANSIENT) == SQLITE_OK else {
            throw DatabaseError.bindFailed(database.lastErrorMessage)
        }
        switch sqlite3_step(statement) {
        case SQLITE_ROW:
            return sqlite3_column_text(statement, 0).map { String(cString: $0) }
        case SQLITE_DONE:
            return nil
        default:
            throw DatabaseError.stepFailed(database.lastErrorMessage)
        }
    }

    private func scalarInt(_ sql: String, database: DatabaseConnection) throws -> Int {
        let statement = try database.prepare(sql)
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else {
            throw DatabaseError.stepFailed(database.lastErrorMessage)
        }
        return Int(sqlite3_column_int64(statement, 0))
    }

    private func scalarText(_ sql: String, database: DatabaseConnection) throws -> String {
        let statement = try database.prepare(sql)
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW,
              let value = sqlite3_column_text(statement, 0) else {
            throw DatabaseError.stepFailed(database.lastErrorMessage)
        }
        return String(cString: value)
    }

    private func strings(_ sql: String, database: DatabaseConnection) throws -> [String] {
        let statement = try database.prepare(sql)
        defer { sqlite3_finalize(statement) }
        var values: [String] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            if let value = sqlite3_column_text(statement, 0) {
                values.append(String(cString: value))
            }
        }
        return values
    }

    private func normalizeSQL(_ sql: String) -> String {
        sql.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

private struct InjectedCoverageVerificationError: Error {}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
