import SQLite3
import XCTest
@testable import MacPasteHistory

final class FTSIndexHealthServiceTests: XCTestCase {
    private var temporary: TemporaryDatabase!
    private var database: DatabaseConnection!
    private var repository: ClipboardHistoryRepository!
    private var service: FTSIndexHealthService!

    override func setUpWithError() throws {
        try super.setUpWithError()
        temporary = try TemporaryDatabase()
        database = temporary.connection
        try MigrationManager(database: database).migrate()
        repository = ClipboardHistoryRepository(database: database)
        service = FTSIndexHealthService(databaseURL: temporary.url)
    }

    override func tearDownWithError() throws {
        service = nil
        repository = nil
        database = nil
        temporary.remove()
        temporary = nil
        try super.tearDownWithError()
    }

    func testDiagnose_shouldDetectMissingStaleExtraAndCorruptDerivedStateWithoutPayloadLeak() async throws {
        let missing = try repository.saveText("secret missing index payload", sourceApp: nil, sourceBundleID: nil)
        let stale = try repository.saveText("secret stale base payload", sourceApp: nil, sourceBundleID: nil)
        let healthy = try repository.saveText("healthy searchable payload", sourceApp: nil, sourceBundleID: nil)
        try removeFTSRow(id: missing.id)
        try replaceFTSRow(id: stale.id, text: "secret stale obsolete index payload")
        try insertExtraFTSRow(id: 9_999, text: "secret extra orphan payload")
        service = FTSIndexHealthService(
            databaseURL: temporary.url,
            diagnosticHooks: FTSIndexDiagnosticHooks(forceCorruptIndex: true)
        )

        let report = try await service.diagnose()

        XCTAssertEqual(report.status, .recoverable)
        XCTAssertEqual(
            Set(report.issues.map(\.kind)),
            [.missingRow, .staleRow, .extraRow, .corruptIndex]
        )
        XCTAssertEqual(Set(report.issues.flatMap(\.affectedHistoryIDs)), [missing.id, stale.id, 9_999])
        XCTAssertEqual(report.baseHistoryCount, 3)
        XCTAssertGreaterThanOrEqual(report.indexRowCount, 2)
        XCTAssertFalse(report.redactedSummary.contains("secret"))
        XCTAssertFalse(report.redactedSummary.contains("payload"))
        XCTAssertEqual(try repository.historyItem(id: healthy.id)?.textContent, "healthy searchable payload")
    }

    func testDiagnoseAndRebuild_shouldTreatEmptyNullAndShortTextRowsAsHealthySupportedState() async throws {
        let emptyImage = try repository.saveImage(
            StoredClipboardImage(
                fileURL: URL(fileURLWithPath: "/tmp/fts-health-empty-original.png"),
                thumbnailURL: URL(fileURLWithPath: "/tmp/fts-health-empty-thumbnail.png"),
                contentHash: "fts-health-empty-image-hash",
                fileSize: 8,
                width: 2,
                height: 2,
                format: .png
            ),
            sourceApp: nil,
            sourceBundleID: nil
        )
        let nullable = try repository.saveText("nullable searchable text", sourceApp: nil, sourceBundleID: nil)
        try database.execute("UPDATE clipboard_history SET searchable_text = NULL WHERE id = \(nullable.id);")
        let oneCharacter = try repository.saveText("a", sourceApp: nil, sourceBundleID: nil)
        let twoCharacters = try repository.saveText("OK", sourceApp: nil, sourceBundleID: nil)

        let report = try await service.diagnose()
        let rebuild = try await service.rebuild()

        XCTAssertEqual(report.status, .healthy)
        XCTAssertEqual(report.issues, [])
        XCTAssertEqual(rebuild.status, .alreadyHealthy)
        XCTAssertEqual(rebuild.report.status, .healthy)
        XCTAssertNotNil(try repository.historyItem(id: emptyImage.id))
        XCTAssertEqual(try repository.historyItem(id: nullable.id)?.textContent, "nullable searchable text")
        XCTAssertEqual(try repository.historyItem(id: oneCharacter.id)?.textContent, "a")
        XCTAssertEqual(try repository.historyItem(id: twoCharacters.id)?.textContent, "OK")
    }

    func testDiagnoseAndRebuild_shouldTreatLegalSymbolRichTextAsHealthyCompatibilityState() async throws {
        let payloads = [
            "a-b",
            "abc-def",
            "foo/bar",
            "key:value",
            #"{"key":"value"}"#
        ]
        for payload in payloads {
            _ = try repository.saveText(payload, sourceApp: nil, sourceBundleID: nil)
        }

        do {
            let report = try await service.diagnose()
            let rebuild = try await service.rebuild()

            XCTAssertEqual(report.status, .healthy)
            XCTAssertEqual(report.issues, [])
            XCTAssertEqual(rebuild.status, .alreadyHealthy)
            XCTAssertEqual(rebuild.report.status, .healthy)
            for payload in payloads {
                XCTAssertFalse(report.redactedSummary.contains(payload))
                XCTAssertFalse(rebuild.report.redactedSummary.contains(payload))
            }
        } catch {
            let message = String(describing: error)
            for payload in payloads {
                XCTAssertFalse(message.contains(payload))
            }
            XCTFail("Expected legal symbol-rich text to stay healthy without throwing, got \(error)")
        }
    }

    func testDiagnose_whenSQLiteStepFailsDuringPhraseMatch_shouldThrowPayloadFreeErrorInsteadOfReturningStaleOrEmpty() async throws {
        _ = try repository.saveText("secret sqlite step failure payload", sourceApp: nil, sourceBundleID: nil)
        service = FTSIndexHealthService(
            databaseURL: temporary.url,
            diagnosticHooks: FTSIndexDiagnosticHooks(forcePhraseMatchStepError: true)
        )

        do {
            _ = try await service.diagnose()
            XCTFail("Expected phrase-match step failure to throw")
        } catch {
            let message = String(describing: error)
            XCTAssertFalse(message.contains("secret"))
            XCTAssertFalse(message.contains("payload"))
        }
    }

    func testDiagnose_withTenThousandHealthyRows_shouldCompleteAsOneBoundedBatch() async throws {
        try database.execute(
            """
            WITH RECURSIVE sequence(value) AS (
                VALUES(1)
                UNION ALL
                SELECT value + 1 FROM sequence WHERE value < 10000
            )
            INSERT INTO clipboard_history (
                content_type,
                text_content,
                content_hash,
                created_at,
                updated_at,
                searchable_text
            )
            SELECT
                'text',
                'health batch payload ' || value,
                'health-batch-' || value,
                value,
                value,
                'health batch payload ' || value
            FROM sequence;
            """
        )

        let startedAt = ContinuousClock.now
        let report = try await service.diagnose()
        let elapsed = startedAt.duration(to: .now)

        XCTAssertEqual(report.status, .healthy)
        XCTAssertEqual(report.baseHistoryCount, 10_000)
        XCTAssertLessThan(elapsed, .seconds(2))
    }

    func testRebuild_shouldBeIdempotentAndPreserveBaseHistoryWhileRepairingDerivedState() async throws {
        let first = try repository.saveText("first rebuild target", sourceApp: nil, sourceBundleID: nil)
        let second = try repository.saveText("second rebuild target", sourceApp: nil, sourceBundleID: nil)
        try removeFTSRow(id: first.id)
        try replaceFTSRow(id: second.id, text: "obsolete second text")
        let baseBefore = try baseHistorySnapshot()

        let firstRebuild = try await service.rebuild()
        let secondRebuild = try await service.rebuild()

        XCTAssertEqual(firstRebuild.status, .rebuilt)
        XCTAssertEqual(secondRebuild.status, .alreadyHealthy)
        XCTAssertEqual(try baseHistorySnapshot(), baseBefore)
        XCTAssertEqual(try matchedRowIDs(for: "first"), [first.id])
        XCTAssertEqual(try matchedRowIDs(for: "second"), [second.id])
        let healthyReport = try await service.diagnose()
        XCTAssertEqual(healthyReport.status, .healthy)
    }

    func testRebuildFailureAndCancellation_shouldRollbackFTSAndKeepBaseHistoryWithPayloadFreeError() async throws {
        let stable = try repository.saveText("stable secret rebuild payload", sourceApp: nil, sourceBundleID: nil)
        try insertExtraFTSRow(id: 9_999, text: "secret extra orphan payload")
        let ftsBefore = try ftsSnapshot()
        let baseBefore = try baseHistorySnapshot()
        let failingService = FTSIndexHealthService(
            databaseURL: temporary.url,
            rebuildHooks: FTSIndexRebuildHooks(
                afterDeleteBeforeRebuild: {
                    throw FTSIndexHealthServiceError.rebuildFailed(category: "fixture-write-failure")
                }
            )
        )

        do {
            _ = try await failingService.rebuild()
            XCTFail("Expected rebuild failure to be reported")
        } catch {
            let message = String(describing: error)
            XCTAssertFalse(message.contains("secret"))
            XCTAssertFalse(message.contains("payload"))
        }
        XCTAssertEqual(try baseHistorySnapshot(), baseBefore)
        XCTAssertEqual(try ftsSnapshot(), ftsBefore)
        XCTAssertEqual(try matchedRowIDs(for: "stable"), [stable.id])

        let cancellingService = FTSIndexHealthService(
            databaseURL: temporary.url,
            rebuildHooks: FTSIndexRebuildHooks(afterDeleteBeforeRebuild: { throw CancellationError() })
        )

        await assertThrowsCancellation {
            _ = try await cancellingService.rebuild()
        }
        XCTAssertEqual(try baseHistorySnapshot(), baseBefore)
        XCTAssertEqual(try ftsSnapshot(), ftsBefore)
        XCTAssertEqual(try matchedRowIDs(for: "stable"), [stable.id])
    }

    func testRebuildCancellationAfterRebuildBeforeCommit_shouldRollbackFTSAndKeepBaseHistory() async throws {
        let stable = try repository.saveText("stable secret post rebuild payload", sourceApp: nil, sourceBundleID: nil)
        try insertExtraFTSRow(id: 9_999, text: "secret extra orphan payload")
        let ftsBefore = try ftsSnapshot()
        let baseBefore = try baseHistorySnapshot()
        let cancellingService = FTSIndexHealthService(
            databaseURL: temporary.url,
            rebuildHooks: FTSIndexRebuildHooks(
                afterRebuildBeforeCommit: { throw CancellationError() }
            )
        )

        await assertThrowsCancellation {
            _ = try await cancellingService.rebuild()
        }

        XCTAssertEqual(try baseHistorySnapshot(), baseBefore)
        XCTAssertEqual(try ftsSnapshot(), ftsBefore)
        XCTAssertEqual(try matchedRowIDs(for: "stable"), [stable.id])
    }

    private func removeFTSRow(id: Int64) throws {
        let oldIndexedText = try indexedText(rowID: id) ?? ""
        try database.execute(
            """
            INSERT INTO clipboard_history_fts(clipboard_history_fts, rowid, searchable_text)
            VALUES('delete', \(id), '\(escapedSQLLiteral(oldIndexedText))');
            """
        )
    }

    private func replaceFTSRow(id: Int64, text: String) throws {
        try removeFTSRow(id: id)
        let statement = try database.prepare(
            "INSERT INTO clipboard_history_fts(rowid, searchable_text) VALUES (?, ?);"
        )
        defer { sqlite3_finalize(statement) }
        try bindTestInt64(id, to: statement, index: 1)
        try bindTestText(text, to: statement, index: 2)
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw DatabaseError.stepFailed(database.lastErrorMessage)
        }
    }

    private func insertExtraFTSRow(id: Int64, text: String) throws {
        let statement = try database.prepare(
            "INSERT INTO clipboard_history_fts(rowid, searchable_text) VALUES (?, ?);"
        )
        defer { sqlite3_finalize(statement) }
        try bindTestInt64(id, to: statement, index: 1)
        try bindTestText(text, to: statement, index: 2)
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw DatabaseError.stepFailed(database.lastErrorMessage)
        }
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

    private func baseHistorySnapshot() throws -> [String] {
        let statement = try database.prepare(
            "SELECT CAST(id AS TEXT) || ':' || COALESCE(searchable_text, '<NULL>') FROM clipboard_history ORDER BY id ASC;"
        )
        defer { sqlite3_finalize(statement) }
        var rows: [String] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            rows.append(String(cString: sqlite3_column_text(statement, 0)))
        }
        return rows
    }

    private func ftsSnapshot() throws -> [String] {
        let statement = try database.prepare(
            "SELECT CAST(rowid AS TEXT) || ':' || COALESCE(searchable_text, '<NULL>') FROM clipboard_history_fts ORDER BY rowid ASC;"
        )
        defer { sqlite3_finalize(statement) }
        var rows: [String] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            rows.append(String(cString: sqlite3_column_text(statement, 0)))
        }
        return rows
    }

    private func indexedText(rowID: Int64) throws -> String? {
        let statement = try database.prepare(
            "SELECT searchable_text FROM clipboard_history_fts WHERE rowid = ? LIMIT 1;"
        )
        defer { sqlite3_finalize(statement) }
        try bindTestInt64(rowID, to: statement, index: 1)
        guard sqlite3_step(statement) == SQLITE_ROW,
              let text = sqlite3_column_text(statement, 0) else {
            return nil
        }
        return String(cString: text)
    }

    private func escapedSQLLiteral(_ value: String) -> String {
        value.replacingOccurrences(of: "'", with: "''")
    }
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

private func assertThrowsCancellation(
    _ operation: () async throws -> Void,
    file: StaticString = #filePath,
    line: UInt = #line
) async {
    do {
        try await operation()
        XCTFail("Expected CancellationError", file: file, line: line)
    } catch is CancellationError {
        return
    } catch {
        XCTFail("Expected CancellationError, got \(error)", file: file, line: line)
    }
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
