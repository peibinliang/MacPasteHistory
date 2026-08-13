import Foundation
import SQLite3

enum FTSIndexHealthStatus: Equatable {
    case healthy
    case recoverable
}

enum FTSIndexHealthIssueKind: Hashable {
    case missingRow
    case staleRow
    case extraRow
    case corruptIndex
}

struct FTSIndexHealthIssue: Equatable {
    let kind: FTSIndexHealthIssueKind
    let affectedHistoryIDs: [Int64]
}

struct FTSIndexHealthReport: Equatable {
    let status: FTSIndexHealthStatus
    let issues: [FTSIndexHealthIssue]
    let baseHistoryCount: Int
    let indexRowCount: Int
    let redactedSummary: String
}

enum FTSIndexRebuildStatus: Equatable {
    case rebuilt
    case alreadyHealthy
}

struct FTSIndexRebuildResult: Equatable {
    let status: FTSIndexRebuildStatus
    let report: FTSIndexHealthReport
}

struct FTSIndexRebuildHooks {
    let afterDeleteBeforeRebuild: () throws -> Void
    let afterRebuildBeforeCommit: () throws -> Void

    init(
        afterDeleteBeforeRebuild: @escaping () throws -> Void = {},
        afterRebuildBeforeCommit: @escaping () throws -> Void = {}
    ) {
        self.afterDeleteBeforeRebuild = afterDeleteBeforeRebuild
        self.afterRebuildBeforeCommit = afterRebuildBeforeCommit
    }
}

struct FTSIndexDiagnosticHooks {
    let forceCorruptIndex: Bool
    let forcePhraseMatchStepError: Bool

    init(
        forceCorruptIndex: Bool = false,
        forcePhraseMatchStepError: Bool = false
    ) {
        self.forceCorruptIndex = forceCorruptIndex
        self.forcePhraseMatchStepError = forcePhraseMatchStepError
    }
}

enum FTSIndexHealthServiceError: Error, Equatable, CustomStringConvertible {
    case rebuildFailed(category: String)
    case sqliteStepFailed(operation: String)

    var description: String {
        switch self {
        case .rebuildFailed(let category):
            return "FTS index rebuild failed: \(category)"
        case .sqliteStepFailed(let operation):
            return "FTS index health SQLite step failed: \(operation)"
        }
    }
}

final class FTSIndexHealthService {
    private let databaseURL: URL
    private let maintenanceCoordinator: PersistenceMaintenanceCoordinator
    private let diagnosticHooks: FTSIndexDiagnosticHooks
    private let rebuildHooks: FTSIndexRebuildHooks

    init(
        databaseURL: URL,
        maintenanceCoordinator: PersistenceMaintenanceCoordinator = PersistenceMaintenanceCoordinator(),
        diagnosticHooks: FTSIndexDiagnosticHooks = FTSIndexDiagnosticHooks(),
        rebuildHooks: FTSIndexRebuildHooks = FTSIndexRebuildHooks()
    ) {
        self.databaseURL = databaseURL
        self.maintenanceCoordinator = maintenanceCoordinator
        self.diagnosticHooks = diagnosticHooks
        self.rebuildHooks = rebuildHooks
    }

    func diagnose() async throws -> FTSIndexHealthReport {
        try Task.checkCancellation()
        let database = try DatabaseConnection(databaseURL: databaseURL)
        defer { try? database.close() }
        let report = try diagnose(on: database)
        try Task.checkCancellation()
        return report
    }

    func rebuild() async throws -> FTSIndexRebuildResult {
        try Task.checkCancellation()
        return try maintenanceCoordinator.withExclusiveMaintenance {
            try rebuildWithExclusiveOwnership()
        }
    }

    private func rebuildWithExclusiveOwnership() throws -> FTSIndexRebuildResult {
        try Task.checkCancellation()
        let database = try DatabaseConnection(databaseURL: databaseURL)
        defer { try? database.close() }

        let before = try diagnose(on: database)
        guard before.status != .healthy else {
            return FTSIndexRebuildResult(status: .alreadyHealthy, report: before)
        }

        try database.inTransaction {
            try Task.checkCancellation()
            try database.execute("INSERT INTO clipboard_history_fts(clipboard_history_fts) VALUES('delete-all');")
            try rebuildHooks.afterDeleteBeforeRebuild()
            try Task.checkCancellation()
            try database.execute("INSERT INTO clipboard_history_fts(clipboard_history_fts) VALUES('rebuild');")
            let verification = try diagnose(on: database)
            guard verification.status == .healthy else {
                throw FTSIndexHealthServiceError.rebuildFailed(category: "verification-failed")
            }
            try rebuildHooks.afterRebuildBeforeCommit()
            try Task.checkCancellation()
        }

        let after = try diagnose(on: database)
        return FTSIndexRebuildResult(status: .rebuilt, report: after)
    }

    private func diagnose(on database: DatabaseConnection) throws -> FTSIndexHealthReport {
        let baseIDs = try baseRowIDs(in: database)
        let allBaseIDs = Set(baseIDs)
        let indexedIDs = try indexedRowIDs(in: database)
        let corrupt = indexMetadataIsCorrupt(in: database)

        let missingIDs = baseIDs
            .filter { indexedIDs.contains($0) == false }
        let extraIDs = indexedIDs
            .filter { allBaseIDs.contains($0) == false }
            .sorted()
        let staleIDs: [Int64]
        do {
            staleIDs = try staleRowIDs(in: database)
                .filter { allBaseIDs.contains($0) && indexedIDs.contains($0) }
                .sorted()
        } catch {
            if corrupt {
                staleIDs = []
            } else {
                throw error
            }
        }

        var issues: [FTSIndexHealthIssue] = []
        if missingIDs.isEmpty == false {
            issues.append(FTSIndexHealthIssue(kind: .missingRow, affectedHistoryIDs: missingIDs))
        }
        if staleIDs.isEmpty == false {
            issues.append(FTSIndexHealthIssue(kind: .staleRow, affectedHistoryIDs: staleIDs))
        }
        if extraIDs.isEmpty == false {
            issues.append(FTSIndexHealthIssue(kind: .extraRow, affectedHistoryIDs: extraIDs))
        }
        if corrupt {
            issues.append(FTSIndexHealthIssue(kind: .corruptIndex, affectedHistoryIDs: []))
        }

        return FTSIndexHealthReport(
            status: issues.isEmpty ? .healthy : .recoverable,
            issues: issues,
            baseHistoryCount: allBaseIDs.count,
            indexRowCount: indexedIDs.count,
            redactedSummary: redactedSummary(for: issues, baseHistoryCount: allBaseIDs.count, indexRowCount: indexedIDs.count)
        )
    }

    private func baseRowIDs(in database: DatabaseConnection) throws -> [Int64] {
        let statement = try database.prepare(
            """
            SELECT id
            FROM clipboard_history
            ORDER BY id ASC;
            """
        )
        defer { sqlite3_finalize(statement) }

        var rowIDs: [Int64] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW:
                rowIDs.append(sqlite3_column_int64(statement, 0))
            case SQLITE_DONE:
                return rowIDs
            default:
                throw FTSIndexHealthServiceError.sqliteStepFailed(operation: "read-base-history")
            }
        }
    }

    private func indexedRowIDs(in database: DatabaseConnection) throws -> Set<Int64> {
        let statement = try database.prepare("SELECT id FROM clipboard_history_fts_docsize;")
        defer { sqlite3_finalize(statement) }

        var ids: Set<Int64> = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW:
                ids.insert(sqlite3_column_int64(statement, 0))
            case SQLITE_DONE:
                return ids
            default:
                throw FTSIndexHealthServiceError.sqliteStepFailed(operation: "read-index-rowids")
            }
        }
    }

    private func indexMetadataIsCorrupt(in database: DatabaseConnection) -> Bool {
        if diagnosticHooks.forceCorruptIndex {
            return true
        }
        do {
            guard try objectExists(named: "clipboard_history_fts_config", in: database) else {
                return true
            }
            try database.execute("INSERT INTO clipboard_history_fts(clipboard_history_fts) VALUES('integrity-check');")
            return false
        } catch {
            return true
        }
    }

    private func objectExists(named name: String, in database: DatabaseConnection) throws -> Bool {
        let statement = try database.prepare(
            "SELECT 1 FROM sqlite_master WHERE name = ? LIMIT 1;"
        )
        defer { sqlite3_finalize(statement) }
        try bindText(name, to: statement, index: 1, database: database)
        switch sqlite3_step(statement) {
        case SQLITE_ROW:
            return true
        case SQLITE_DONE:
            return false
        default:
            throw FTSIndexHealthServiceError.sqliteStepFailed(operation: "check-index-object")
        }
    }

    private func staleRowIDs(in database: DatabaseConnection) throws -> Set<Int64> {
        if diagnosticHooks.forcePhraseMatchStepError {
            throw FTSIndexHealthServiceError.sqliteStepFailed(operation: "phrase-match")
        }

        try database.execute(
            """
            DROP TABLE IF EXISTS temp.fts_health_actual_vocab;
            DROP TABLE IF EXISTS temp.fts_health_expected_vocab;
            DROP TABLE IF EXISTS temp.fts_health_expected;
            CREATE VIRTUAL TABLE temp.fts_health_expected
            USING fts5(searchable_text, tokenize='trigram');
            INSERT INTO temp.fts_health_expected(rowid, searchable_text)
            SELECT id, searchable_text FROM clipboard_history;
            CREATE VIRTUAL TABLE temp.fts_health_actual_vocab
            USING fts5vocab(main, clipboard_history_fts, instance);
            CREATE VIRTUAL TABLE temp.fts_health_expected_vocab
            USING fts5vocab(temp, fts_health_expected, instance);
            """
        )

        let actualStatement = try vocabularyStatement(tableName: "fts_health_actual_vocab", database: database)
        defer { sqlite3_finalize(actualStatement) }
        let expectedStatement = try vocabularyStatement(tableName: "fts_health_expected_vocab", database: database)
        defer { sqlite3_finalize(expectedStatement) }

        var actual = try nextVocabularyEntry(from: actualStatement, operation: "read-actual-vocabulary")
        var expected = try nextVocabularyEntry(from: expectedStatement, operation: "read-expected-vocabulary")
        var staleIDs: Set<Int64> = []
        var comparedEntryCount = 0

        while actual != nil || expected != nil {
            if comparedEntryCount.isMultiple(of: 1_024) {
                try Task.checkCancellation()
            }
            comparedEntryCount += 1

            switch (actual, expected) {
            case let (actualEntry?, expectedEntry?) where actualEntry == expectedEntry:
                actual = try nextVocabularyEntry(from: actualStatement, operation: "read-actual-vocabulary")
                expected = try nextVocabularyEntry(from: expectedStatement, operation: "read-expected-vocabulary")
            case let (actualEntry?, expectedEntry?) where actualEntry.isOrderedBefore(expectedEntry):
                staleIDs.insert(actualEntry.historyID)
                actual = try nextVocabularyEntry(from: actualStatement, operation: "read-actual-vocabulary")
            case let (_, expectedEntry?):
                staleIDs.insert(expectedEntry.historyID)
                expected = try nextVocabularyEntry(from: expectedStatement, operation: "read-expected-vocabulary")
            case let (actualEntry?, nil):
                staleIDs.insert(actualEntry.historyID)
                actual = try nextVocabularyEntry(from: actualStatement, operation: "read-actual-vocabulary")
            case (nil, nil):
                break
            }
        }

        return staleIDs
    }

    private func vocabularyStatement(
        tableName: String,
        database: DatabaseConnection
    ) throws -> OpaquePointer? {
        try database.prepare(
            "SELECT term, doc, offset FROM temp.\(tableName) ORDER BY term, doc, offset;"
        )
    }

    private func nextVocabularyEntry(
        from statement: OpaquePointer?,
        operation: String
    ) throws -> FTSVocabularyEntry? {
        switch sqlite3_step(statement) {
        case SQLITE_ROW:
            guard let termBytes = sqlite3_column_blob(statement, 0) else {
                return FTSVocabularyEntry(term: Data(), historyID: sqlite3_column_int64(statement, 1), offset: 0)
            }
            let termLength = Int(sqlite3_column_bytes(statement, 0))
            return FTSVocabularyEntry(
                term: Data(bytes: termBytes, count: termLength),
                historyID: sqlite3_column_int64(statement, 1),
                offset: sqlite3_column_int64(statement, 2)
            )
        case SQLITE_DONE:
            return nil
        default:
            throw FTSIndexHealthServiceError.sqliteStepFailed(operation: operation)
        }
    }

    private func redactedSummary(
        for issues: [FTSIndexHealthIssue],
        baseHistoryCount: Int,
        indexRowCount: Int
    ) -> String {
        let issueSummary = issues
            .map { "\($0.kind):\($0.affectedHistoryIDs.count)" }
            .joined(separator: ",")
        return "FTS index health status; baseRows=\(baseHistoryCount); indexRows=\(indexRowCount); issues=[\(issueSummary)]"
    }

    private func bindText(
        _ value: String,
        to statement: OpaquePointer?,
        index: Int32,
        database: DatabaseConnection
    ) throws {
        guard sqlite3_bind_text(statement, index, value, -1, SQLITE_TRANSIENT) == SQLITE_OK else {
            throw DatabaseError.bindFailed(database.lastErrorMessage)
        }
    }

}

private struct FTSVocabularyEntry: Equatable {
    let term: Data
    let historyID: Int64
    let offset: Int64

    func isOrderedBefore(_ other: FTSVocabularyEntry) -> Bool {
        if term != other.term {
            return term.lexicographicallyPrecedes(other.term)
        }
        if historyID != other.historyID {
            return historyID < other.historyID
        }
        return offset < other.offset
    }
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
