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
    private let diagnosticHooks: FTSIndexDiagnosticHooks
    private let rebuildHooks: FTSIndexRebuildHooks

    init(
        databaseURL: URL,
        diagnosticHooks: FTSIndexDiagnosticHooks = FTSIndexDiagnosticHooks(),
        rebuildHooks: FTSIndexRebuildHooks = FTSIndexRebuildHooks()
    ) {
        self.databaseURL = databaseURL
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
        let baseRows = try baseRows(in: database)
        let allBaseIDs = Set(baseRows.map(\.id))
        let indexedIDs = try indexedRowIDs(in: database)
        let corrupt = indexMetadataIsCorrupt(in: database)

        let missingIDs = baseRows
            .map(\.id)
            .filter { indexedIDs.contains($0) == false }
        let extraIDs = indexedIDs
            .filter { allBaseIDs.contains($0) == false }
            .sorted()
        var staleIDs: [Int64] = []
        for row in baseRows where indexedIDs.contains(row.id) {
            guard let text = row.searchableText, shouldVerifyPhrase(for: text) else {
                continue
            }
            if try phraseMatches(text, rowID: row.id, in: database) == false {
                staleIDs.append(row.id)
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

    private func baseRows(in database: DatabaseConnection) throws -> [FTSBaseRow] {
        let statement = try database.prepare(
            """
            SELECT id, searchable_text
            FROM clipboard_history
            ORDER BY id ASC;
            """
        )
        defer { sqlite3_finalize(statement) }

        var rows: [FTSBaseRow] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW:
                let searchableText = sqlite3_column_text(statement, 1).map { String(cString: $0) }
                rows.append(FTSBaseRow(
                    id: sqlite3_column_int64(statement, 0),
                    searchableText: searchableText
                ))
            case SQLITE_DONE:
                return rows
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

    private func phraseMatches(_ text: String, rowID: Int64, in database: DatabaseConnection) throws -> Bool {
        if diagnosticHooks.forcePhraseMatchStepError {
            throw FTSIndexHealthServiceError.sqliteStepFailed(operation: "phrase-match")
        }
        let statement = try database.prepare(
            """
            SELECT 1
            FROM clipboard_history_fts
            WHERE rowid = ?
              AND searchable_text MATCH ?
            LIMIT 1;
            """
        )
        defer { sqlite3_finalize(statement) }
        try bindInt64(rowID, to: statement, index: 1, database: database)
        try bindText(quotedFTSPhrase(text), to: statement, index: 2, database: database)
        switch sqlite3_step(statement) {
        case SQLITE_ROW:
            return true
        case SQLITE_DONE:
            return false
        default:
            throw FTSIndexHealthServiceError.sqliteStepFailed(operation: "phrase-match")
        }
    }

    private func shouldVerifyPhrase(for text: String) -> Bool {
        text.count >= 3
    }

    private func quotedFTSPhrase(_ text: String) -> String {
        "\"\(text.replacingOccurrences(of: "\"", with: "\"\""))\""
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

    private func bindInt64(
        _ value: Int64,
        to statement: OpaquePointer?,
        index: Int32,
        database: DatabaseConnection
    ) throws {
        guard sqlite3_bind_int64(statement, index, value) == SQLITE_OK else {
            throw DatabaseError.bindFailed(database.lastErrorMessage)
        }
    }
}

private struct FTSBaseRow {
    let id: Int64
    let searchableText: String?
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
