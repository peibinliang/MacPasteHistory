import SQLite3
import XCTest

@testable import MacPasteHistory

final class FTS5CapabilityProbeTests: XCTestCase {
    func testProbe_shouldVerifyFTS5AndTrigramTokenizerIndependently() throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }

        let capabilities = try FTS5CapabilityProbe(database: temporary.connection).probe()

        XCTAssertTrue(capabilities.supportsFTS5)
        XCTAssertTrue(capabilities.supportsTrigramTokenizer)
        XCTAssertTrue(capabilities.isSearchV2Supported)
    }

    func testProbe_shouldLeaveNoPersistentOrTemporarySchemaArtifacts() throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        let persistentObjectsBefore = try schemaObjectNames(
            schema: "sqlite_master",
            database: temporary.connection
        )
        let temporaryObjectsBefore = try schemaObjectNames(
            schema: "sqlite_temp_master",
            database: temporary.connection
        )

        _ = try FTS5CapabilityProbe(database: temporary.connection).probe()

        XCTAssertEqual(
            try schemaObjectNames(schema: "sqlite_master", database: temporary.connection),
            persistentObjectsBefore
        )
        XCTAssertEqual(
            try schemaObjectNames(schema: "sqlite_temp_master", database: temporary.connection),
            temporaryObjectsBefore
        )
    }

    private func schemaObjectNames(
        schema: String,
        database: DatabaseConnection
    ) throws -> [String] {
        let statement = try database.prepare(
            "SELECT name FROM \(schema) WHERE name NOT LIKE 'sqlite_%' ORDER BY name;"
        )
        defer { sqlite3_finalize(statement) }
        var names: [String] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW:
                if let value = sqlite3_column_text(statement, 0) {
                    names.append(String(cString: value))
                }
            case SQLITE_DONE:
                return names
            default:
                throw DatabaseError.stepFailed(database.lastErrorMessage)
            }
        }
    }
}
