import SQLite3
import XCTest

@testable import MacPasteHistory

final class MigrationManagerV6Tests: XCTestCase {
    func testMigrate_whenDatabaseIsNew_shouldCreateExactV6OrganizationSchema() throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }

        try MigrationManager(database: temporary.connection).migrate()

        XCTAssertEqual(try versionRowCount(6, in: temporary.connection), 1)
        XCTAssertEqual(try columnNames(in: "tags", database: temporary.connection), tagColumns)
        XCTAssertEqual(try columnNames(in: "history_tags", database: temporary.connection), historyTagColumns)
        XCTAssertEqual(
            try columnNames(in: "smart_collections", database: temporary.connection),
            smartCollectionColumns
        )
        XCTAssertTrue(try hasCoveringIndex(
            table: "history_tags",
            columns: ["tag_id", "history_id"],
            database: temporary.connection
        ))
        XCTAssertTrue(try hasCoveringIndex(
            table: "history_tags",
            columns: ["history_id", "tag_id"],
            database: temporary.connection
        ))
        XCTAssertTrue(try hasUniqueIndex(
            table: "tags", columns: ["normalized_key"], database: temporary.connection
        ))
        XCTAssertTrue(try hasUniqueIndex(
            table: "smart_collections",
            columns: ["normalized_name_key"],
            database: temporary.connection
        ))
        XCTAssertTrue(try hasUniqueIndex(
            table: "smart_collections", columns: ["sort_order"], database: temporary.connection
        ))
    }

    func testMigrate_whenVersion4DatabaseExists_shouldUpgradeThroughV5AndV6WithoutChangingHistory() throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        try LegacyMigrationFixtures.createPublishedV105V4(on: temporary.connection)
        try insertHistory(id: 41, hash: "v4-to-v6", database: temporary.connection)

        try MigrationManager(database: temporary.connection).migrate()

        XCTAssertEqual(try versionRowCount(5, in: temporary.connection), 1)
        XCTAssertEqual(try versionRowCount(6, in: temporary.connection), 1)
        XCTAssertEqual(try scalarInt(
            "SELECT COUNT(*) FROM clipboard_history WHERE id = 41 AND content_hash = 'v4-to-v6';",
            database: temporary.connection
        ), 1)
        XCTAssertTrue(try tableExists("pinned_slots", database: temporary.connection))
        XCTAssertTrue(try tableExists("tags", database: temporary.connection))
    }

    func testMigrate_whenVersion5DatabaseExists_shouldPreserveHistoryAndPinnedSlots() throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        try LegacyMigrationFixtures.createPinnedSlotsV5(on: temporary.connection)
        try insertHistory(id: 51, hash: "v5-to-v6", database: temporary.connection)
        try temporary.connection.execute(
            "INSERT INTO pinned_slots (slot_number, snapshot_kind, text_content) VALUES (5, 'customText', 'stable');"
        )

        try MigrationManager(database: temporary.connection).migrate()

        XCTAssertEqual(try scalarInt(
            "SELECT COUNT(*) FROM clipboard_history WHERE id = 51;",
            database: temporary.connection
        ), 1)
        XCTAssertEqual(try scalarInt(
            "SELECT COUNT(*) FROM pinned_slots WHERE slot_number = 5;",
            database: temporary.connection
        ), 1)
        XCTAssertEqual(try versionRowCount(6, in: temporary.connection), 1)
    }

    func testMigrate_freshV4AndV5Fixtures_shouldConvergeOnV6SchemaAndDataBehavior() throws {
        let fixtures: [(String, (DatabaseConnection) throws -> Void)] = [
            ("fresh", { _ in }),
            ("published-v1.0.5-v4", LegacyMigrationFixtures.createPublishedV105V4),
            ("pinned-slots-v5", LegacyMigrationFixtures.createPinnedSlotsV5)
        ]
        var schemas: [String: Set<String>] = [:]

        for (name, prepare) in fixtures {
            let temporary = try TemporaryDatabase()
            defer { temporary.remove() }
            try prepare(temporary.connection)
            try MigrationManager(
                database: temporary.connection,
                capabilityProbe: { FTS5Capabilities(supportsFTS5: false, supportsTrigramTokenizer: false) }
            ).migrate()
            try insertHistory(id: 91, hash: "\(name)-history", database: temporary.connection)
            try insertTag(id: 91, name: "Fixture", key: "fixture", database: temporary.connection)
            try insertAssociation(historyID: 91, tagID: 91, database: temporary.connection)
            try insertCollection(
                id: 91, name: "Fixture", key: "fixture", query: "tag:fixture",
                version: 1, order: 0, database: temporary.connection
            )

            schemas[name] = try organizationSchema(in: temporary.connection)
            XCTAssertEqual(
                try scalarInt("SELECT COUNT(*) FROM history_tags;", database: temporary.connection),
                1,
                name
            )
            XCTAssertEqual(
                try scalarInt("SELECT COUNT(*) FROM smart_collections;", database: temporary.connection),
                1,
                name
            )
            XCTAssertEqual(try versionRowCount(6, in: temporary.connection), 1, name)
        }

        XCTAssertEqual(schemas["published-v1.0.5-v4"], schemas["fresh"])
        XCTAssertEqual(schemas["pinned-slots-v5"], schemas["fresh"])
    }

    func testPublishedV105Startup_whenV6DataExists_shouldIgnoreAdditiveSchemaWithoutDowngrade() throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        try LegacyMigrationFixtures.createPublishedV105V4(on: temporary.connection)
        try MigrationManager(
            database: temporary.connection,
            capabilityProbe: { FTS5Capabilities(supportsFTS5: false, supportsTrigramTokenizer: false) }
        ).migrate()
        try insertHistory(id: 101, hash: "downgrade-history", database: temporary.connection)
        try insertTag(id: 101, name: "Persistent", key: "persistent", database: temporary.connection)
        try insertAssociation(historyID: 101, tagID: 101, database: temporary.connection)
        try insertCollection(
            id: 101, name: "Persistent", key: "persistent", query: "tag:persistent",
            version: 1, order: 0, database: temporary.connection
        )
        let userVersionBeforeOlderStartup = try scalarInt(
            "PRAGMA user_version;",
            database: temporary.connection
        )

        try LegacyMigrationFixtures.reopenWithPublishedV105(on: temporary.connection)

        XCTAssertEqual(try scalarInt(
            "SELECT COUNT(*) FROM tags WHERE id = 101;",
            database: temporary.connection
        ), 1)
        XCTAssertEqual(try scalarInt(
            "SELECT COUNT(*) FROM history_tags WHERE history_id = 101;",
            database: temporary.connection
        ), 1)
        XCTAssertEqual(try scalarInt(
            "SELECT COUNT(*) FROM smart_collections WHERE id = 101;",
            database: temporary.connection
        ), 1)
        XCTAssertEqual(try versionRowCount(6, in: temporary.connection), 1)
        XCTAssertEqual(
            try scalarInt("PRAGMA user_version;", database: temporary.connection),
            userVersionBeforeOlderStartup
        )
    }

    func testV6Schema_shouldEnforceFrozenChecksAndUniqueness() throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        try MigrationManager(database: temporary.connection).migrate()
        guard try requireV6Tables(in: temporary.connection) else { return }

        XCTAssertThrowsError(try temporary.connection.execute(
            "INSERT INTO tags (name, normalized_key, created_at, updated_at) VALUES ('', 'key', CURRENT_TIMESTAMP, CURRENT_TIMESTAMP);"
        ))
        XCTAssertThrowsError(try temporary.connection.execute(
            "INSERT INTO tags (name, normalized_key, created_at, updated_at) VALUES ('Tag', '', CURRENT_TIMESTAMP, CURRENT_TIMESTAMP);"
        ))
        try insertTag(id: 1, name: "First", key: "first", database: temporary.connection)
        XCTAssertThrowsError(try insertTag(
            id: 2, name: "Equivalent", key: "first", database: temporary.connection
        ))

        XCTAssertThrowsError(try insertCollection(
            id: 1, name: "", key: "empty-name", query: "favorite:true", version: 1, order: 0,
            database: temporary.connection
        ))
        XCTAssertThrowsError(try insertCollection(
            id: 1, name: "Blank Query", key: "blank-query", query: "", version: 1, order: 0,
            database: temporary.connection
        ))
        XCTAssertThrowsError(try insertCollection(
            id: 1, name: "Bad Version", key: "bad-version", query: "text", version: 0, order: 0,
            database: temporary.connection
        ))
        XCTAssertThrowsError(try insertCollection(
            id: 1, name: "Bad Order", key: "bad-order", query: "text", version: 1, order: -1,
            database: temporary.connection
        ))
        try insertCollection(
            id: 1, name: "First", key: "first", query: "tag:first", version: 1, order: 0,
            database: temporary.connection
        )
        XCTAssertThrowsError(try insertCollection(
            id: 2, name: "Duplicate Name", key: "first", query: "text", version: 1, order: 1,
            database: temporary.connection
        ))
        XCTAssertThrowsError(try insertCollection(
            id: 2, name: "Duplicate Order", key: "second", query: "text", version: 1, order: 0,
            database: temporary.connection
        ))
    }

    func testHistoryTagsForeignKeys_shouldPointToParentsWithCascadeInAssociationDirection() throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        try MigrationManager(database: temporary.connection).migrate()
        guard try requireV6Tables(in: temporary.connection) else { return }

        let foreignKeys = try foreignKeys(table: "history_tags", database: temporary.connection)
        XCTAssertEqual(Set(foreignKeys), [
            ForeignKey(from: "history_id", parentTable: "clipboard_history", parentColumn: "id", onDelete: "CASCADE"),
            ForeignKey(from: "tag_id", parentTable: "tags", parentColumn: "id", onDelete: "CASCADE")
        ])

        try insertHistory(id: 61, hash: "cascade-direction", database: temporary.connection)
        try insertTag(id: 1, name: "Reusable", key: "reusable", database: temporary.connection)
        try insertAssociation(historyID: 61, tagID: 1, database: temporary.connection)
        try temporary.connection.execute("DELETE FROM tags WHERE id = 1;")
        XCTAssertEqual(try scalarInt(
            "SELECT COUNT(*) FROM clipboard_history WHERE id = 61;", database: temporary.connection
        ), 1)
        XCTAssertEqual(try scalarInt(
            "SELECT COUNT(*) FROM history_tags WHERE history_id = 61;", database: temporary.connection
        ), 0)

        try insertTag(id: 2, name: "Keep Tag", key: "keep-tag", database: temporary.connection)
        try insertAssociation(historyID: 61, tagID: 2, database: temporary.connection)
        try temporary.connection.execute("DELETE FROM clipboard_history WHERE id = 61;")
        XCTAssertEqual(try scalarInt("SELECT COUNT(*) FROM tags WHERE id = 2;", database: temporary.connection), 1)
        XCTAssertEqual(try scalarInt("SELECT COUNT(*) FROM history_tags;", database: temporary.connection), 0)
    }

    func testHistoryTags_shouldRejectMissingParentsAndDuplicateAssociation() throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        try MigrationManager(database: temporary.connection).migrate()
        guard try requireV6Tables(in: temporary.connection) else { return }
        try insertHistory(id: 71, hash: "association-unique", database: temporary.connection)
        try insertTag(id: 1, name: "One", key: "one", database: temporary.connection)

        XCTAssertThrowsError(try insertAssociation(
            historyID: 999, tagID: 1, database: temporary.connection
        ))
        XCTAssertThrowsError(try insertAssociation(
            historyID: 71, tagID: 999, database: temporary.connection
        ))
        try insertAssociation(historyID: 71, tagID: 1, database: temporary.connection)
        XCTAssertThrowsError(try insertAssociation(
            historyID: 71, tagID: 1, database: temporary.connection
        ))
        try temporary.connection.execute("DELETE FROM history_tags WHERE history_id = 71 AND tag_id = 1;")
        XCTAssertEqual(try scalarInt(
            "SELECT COUNT(*) FROM clipboard_history WHERE id = 71;", database: temporary.connection
        ), 1)
        XCTAssertEqual(try scalarInt("SELECT COUNT(*) FROM tags WHERE id = 1;", database: temporary.connection), 1)
    }

    func testMigrate_whenV6Fails_shouldRollbackEveryV6TableAndVersionThenRetryCleanly() throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        try LegacyMigrationFixtures.createPinnedSlotsV5(on: temporary.connection)
        try temporary.connection.execute(
            "CREATE VIEW smart_collections AS SELECT 1 AS incompatible_schema;"
        )

        XCTAssertThrowsError(try MigrationManager(database: temporary.connection).migrate())

        XCTAssertFalse(try tableExists("tags", database: temporary.connection))
        XCTAssertFalse(try tableExists("history_tags", database: temporary.connection))
        XCTAssertEqual(try objectType(named: "smart_collections", database: temporary.connection), "view")
        XCTAssertEqual(try versionRowCount(6, in: temporary.connection), 0)

        try temporary.connection.execute("DROP VIEW smart_collections;")
        try MigrationManager(database: temporary.connection).migrate()

        XCTAssertTrue(try tableExists("tags", database: temporary.connection))
        XCTAssertTrue(try tableExists("history_tags", database: temporary.connection))
        XCTAssertTrue(try tableExists("smart_collections", database: temporary.connection))
        XCTAssertEqual(try versionRowCount(6, in: temporary.connection), 1)
    }

    func testMigrate_whenDatabaseReopens_shouldPreserveOrganizationRowsAndSingleVersionRecord() throws {
        let databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("sqlite")
        defer { removeDatabaseFiles(at: databaseURL) }

        let first = try DatabaseConnection(databaseURL: databaseURL)
        try MigrationManager(database: first).migrate()
        guard try requireV6Tables(in: first) else {
            try first.close()
            return
        }
        try insertHistory(id: 81, hash: "v6-reopen", database: first)
        try insertTag(id: 1, name: "Persistent", key: "persistent", database: first)
        try insertAssociation(historyID: 81, tagID: 1, database: first)
        try insertCollection(
            id: 1, name: "Persistent", key: "persistent", query: "tag:persistent",
            version: 1, order: 0, database: first
        )
        try first.close()

        let reopened = try DatabaseConnection(databaseURL: databaseURL)
        defer { try? reopened.close() }
        try MigrationManager(database: reopened).migrate()

        XCTAssertEqual(try scalarInt("SELECT COUNT(*) FROM tags;", database: reopened), 1)
        XCTAssertEqual(try scalarInt("SELECT COUNT(*) FROM history_tags;", database: reopened), 1)
        XCTAssertEqual(try scalarInt("SELECT COUNT(*) FROM smart_collections;", database: reopened), 1)
        XCTAssertEqual(try versionRowCount(6, in: reopened), 1)
    }

    private func insertHistory(id: Int, hash: String, database: DatabaseConnection) throws {
        try database.execute(
            """
            INSERT INTO clipboard_history (
                id, content_type, text_content, content_hash, text_length,
                searchable_text, first_captured_at, last_captured_at
            ) VALUES (
                \(id), 'text', 'fixture', '\(hash)', 7,
                'fixture', CURRENT_TIMESTAMP, CURRENT_TIMESTAMP
            );
            """
        )
    }

    private func insertTag(
        id: Int, name: String, key: String, database: DatabaseConnection
    ) throws {
        try database.execute(
            """
            INSERT INTO tags (id, name, normalized_key, created_at, updated_at)
            VALUES (\(id), '\(name)', '\(key)', CURRENT_TIMESTAMP, CURRENT_TIMESTAMP);
            """
        )
    }

    private func insertAssociation(
        historyID: Int, tagID: Int, database: DatabaseConnection
    ) throws {
        try database.execute(
            """
            INSERT INTO history_tags (history_id, tag_id, created_at)
            VALUES (\(historyID), \(tagID), CURRENT_TIMESTAMP);
            """
        )
    }

    private func insertCollection(
        id: Int,
        name: String,
        key: String,
        query: String,
        version: Int,
        order: Int,
        database: DatabaseConnection
    ) throws {
        try database.execute(
            """
            INSERT INTO smart_collections (
                id, name, normalized_name_key, query, query_version, sort_order, created_at, updated_at
            ) VALUES (
                \(id), '\(name)', '\(key)', '\(query)', \(version), \(order), CURRENT_TIMESTAMP, CURRENT_TIMESTAMP
            );
            """
        )
    }

    private func tableExists(_ name: String, database: DatabaseConnection) throws -> Bool {
        try objectType(named: name, database: database) == "table"
    }

    private func requireV6Tables(in database: DatabaseConnection) throws -> Bool {
        let missing = try ["tags", "history_tags", "smart_collections"].filter {
            try tableExists($0, database: database) == false
        }
        guard missing.isEmpty else {
            XCTFail("Expected V6 organization tables; missing \(missing.joined(separator: ", "))")
            return false
        }
        return true
    }

    private func objectType(named name: String, database: DatabaseConnection) throws -> String? {
        let statement = try database.prepare("SELECT type FROM sqlite_master WHERE name = ? LIMIT 1;")
        defer { sqlite3_finalize(statement) }
        guard sqlite3_bind_text(statement, 1, name, -1, SQLITE_TRANSIENT) == SQLITE_OK else {
            throw DatabaseError.bindFailed(database.lastErrorMessage)
        }
        guard sqlite3_step(statement) == SQLITE_ROW,
              let value = sqlite3_column_text(statement, 0) else { return nil }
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

    private func hasCoveringIndex(
        table: String, columns: [String], database: DatabaseConnection
    ) throws -> Bool {
        try indexes(table: table, database: database).contains { $0.columns == columns }
    }

    private func hasUniqueIndex(
        table: String, columns: [String], database: DatabaseConnection
    ) throws -> Bool {
        try indexes(table: table, database: database).contains { $0.isUnique && $0.columns == columns }
    }

    private func indexes(table: String, database: DatabaseConnection) throws -> [IndexMetadata] {
        let list = try database.prepare("PRAGMA index_list(\(table));")
        defer { sqlite3_finalize(list) }
        var result: [IndexMetadata] = []
        while sqlite3_step(list) == SQLITE_ROW {
            guard let nameValue = sqlite3_column_text(list, 1) else { continue }
            let name = String(cString: nameValue)
            let isUnique = sqlite3_column_int(list, 2) == 1
            let info = try database.prepare("PRAGMA index_info('\(name)');")
            var columns: [String] = []
            while sqlite3_step(info) == SQLITE_ROW {
                if let value = sqlite3_column_text(info, 2) {
                    columns.append(String(cString: value))
                }
            }
            sqlite3_finalize(info)
            result.append(IndexMetadata(columns: columns, isUnique: isUnique))
        }
        return result
    }

    private func foreignKeys(
        table: String, database: DatabaseConnection
    ) throws -> [ForeignKey] {
        let statement = try database.prepare("PRAGMA foreign_key_list(\(table));")
        defer { sqlite3_finalize(statement) }
        var result: [ForeignKey] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let parent = sqlite3_column_text(statement, 2),
                  let from = sqlite3_column_text(statement, 3),
                  let to = sqlite3_column_text(statement, 4),
                  let onDelete = sqlite3_column_text(statement, 6) else { continue }
            result.append(ForeignKey(
                from: String(cString: from),
                parentTable: String(cString: parent),
                parentColumn: String(cString: to),
                onDelete: String(cString: onDelete)
            ))
        }
        return result
    }

    private func versionRowCount(_ version: Int32, in database: DatabaseConnection) throws -> Int {
        let statement = try database.prepare("SELECT COUNT(*) FROM schema_migrations WHERE version = ?;")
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

    private func organizationSchema(in database: DatabaseConnection) throws -> Set<String> {
        let statement = try database.prepare(
            """
            SELECT type || ':' || name || ':' || COALESCE(sql, '')
            FROM sqlite_schema
            WHERE name IN (
                'tags', 'sqlite_autoindex_tags_1',
                'history_tags', 'sqlite_autoindex_history_tags_1', 'idx_history_tags_tag_history',
                'smart_collections', 'sqlite_autoindex_smart_collections_1',
                'sqlite_autoindex_smart_collections_2'
            );
            """
        )
        defer { sqlite3_finalize(statement) }
        var rows: Set<String> = []
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let value = sqlite3_column_text(statement, 0) else { continue }
            rows.insert(String(cString: value))
        }
        return rows
    }

    private func removeDatabaseFiles(at url: URL) {
        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.removeItem(at: URL(fileURLWithPath: url.path + "-shm"))
        try? FileManager.default.removeItem(at: URL(fileURLWithPath: url.path + "-wal"))
    }

    private var tagColumns: Set<String> {
        ["id", "name", "normalized_key", "created_at", "updated_at"]
    }

    private var historyTagColumns: Set<String> {
        ["history_id", "tag_id", "created_at"]
    }

    private var smartCollectionColumns: Set<String> {
        [
            "id", "name", "normalized_name_key", "query", "query_version", "sort_order",
            "created_at", "updated_at"
        ]
    }
}

private struct IndexMetadata: Equatable {
    let columns: [String]
    let isUnique: Bool
}

private struct ForeignKey: Hashable {
    let from: String
    let parentTable: String
    let parentColumn: String
    let onDelete: String
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
