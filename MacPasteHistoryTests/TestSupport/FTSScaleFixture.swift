import Foundation
import SQLite3

@testable import MacPasteHistory

enum FTSScaleTier: Int, CaseIterable, CustomStringConvertible {
    case tenThousand = 10_000
    case fiftyThousand = 50_000
    case oneHundredThousand = 100_000

    static let environmentKey = "MACPASTE_FTS_SCALE_TIER"

    var description: String {
        switch self {
        case .tenThousand: return "10k"
        case .fiftyThousand: return "50k"
        case .oneHundredThousand: return "100k"
        }
    }

    var p95BudgetMilliseconds: Double {
        switch self {
        case .tenThousand: return 100
        case .fiftyThousand: return 250
        case .oneHundredThousand: return 500
        }
    }

    static func requested(environment: [String: String] = ProcessInfo.processInfo.environment) -> FTSScaleTier? {
        switch environment[environmentKey]?.lowercased() ?? "off" {
        case "off", "none", "0": return nil
        case "10k", "10000": return .tenThousand
        case "50k", "50000": return .fiftyThousand
        case "100k", "100000": return .oneHundredThousand
        default: return nil
        }
    }
}

struct FTSScaleExpectedManifest: Equatable {
    let seed: UInt64
    let rowCount: Int
    let deletedIDs: Set<Int64>
    let selectiveMatchIDs: Set<Int64>
    let selectiveRankedIDs: [Int64]
    let commonMatchIDs: Set<Int64>
    let commonRankedIDs: [Int64]
    let chineseMatchIDs: Set<Int64>
    let mixedScriptMatchIDs: Set<Int64>
    let emojiMatchIDs: Set<Int64>
    let shortMatchIDs: Set<Int64>
    let ocrMatchIDs: Set<Int64>
    let derivedMatchIDs: Set<Int64>
    let taggedFavoriteTerminalIDs: Set<Int64>

    var retainedRowCount: Int { rowCount - deletedIDs.count }
}

struct FTSScaleFixtureGenerator {
    static let seed: UInt64 = 0x4D_50_48_46_54_53_35

    private static let baseEpoch: TimeInterval = 1_700_000_000
    private let dateCodec = SQLiteDateCodec()

    func generateV6Fixture(tier: FTSScaleTier, database: DatabaseConnection) throws -> FTSScaleExpectedManifest {
        try MigrationManager(database: database).migrate()
        try database.execute("DROP TRIGGER clipboard_history_fts_ai;")
        try database.execute("DROP TRIGGER clipboard_history_fts_ad;")
        try database.execute("DROP TRIGGER clipboard_history_fts_au_searchable_text;")
        try database.execute("DROP TABLE clipboard_history_fts;")
        try database.execute("DELETE FROM schema_migrations WHERE version = 7;")
        try database.execute("PRAGMA user_version = 6;")

        let manifest = expectedManifest(rowCount: tier.rawValue)
        try database.inTransaction {
            try insertRows(rowCount: tier.rawValue, database: database)
            try insertTagAssociations(manifest: manifest, database: database)
            try deleteRows(ids: manifest.deletedIDs, database: database)
        }
        return manifest
    }

    func expectedManifest(rowCount: Int) -> FTSScaleExpectedManifest {
        var deletedIDs: Set<Int64> = []
        var selectiveIDs: Set<Int64> = []
        var commonIDs: Set<Int64> = []
        var chineseIDs: Set<Int64> = []
        var mixedIDs: Set<Int64> = []
        var emojiIDs: Set<Int64> = []
        var shortIDs: Set<Int64> = []
        var ocrIDs: Set<Int64> = []
        var derivedIDs: Set<Int64> = []
        var filteredIDs: Set<Int64> = []

        for index in 0..<rowCount {
            let id = Int64(index + 1)
            let isDeleted = index % 997 == 0
            if isDeleted { deletedIDs.insert(id) }
            if index % 4093 == 0 { selectiveIDs.insert(id) }
            if index % 17 == 0 { commonIDs.insert(id) }
            if index % 211 == 0 { chineseIDs.insert(id) }
            if index % 307 == 0 { mixedIDs.insert(id) }
            if index % 401 == 0 { emojiIDs.insert(id) }
            if index % 43 == 0 { shortIDs.insert(id) }
            if index % 503 == 0 { ocrIDs.insert(id) }
            if index % 601 == 0 { derivedIDs.insert(id) }
            if index % 887 == 0 { filteredIDs.insert(id) }
        }
        let retained: (Set<Int64>) -> Set<Int64> = { $0.subtracting(deletedIDs) }
        return FTSScaleExpectedManifest(
            seed: Self.seed,
            rowCount: rowCount,
            deletedIDs: deletedIDs,
            selectiveMatchIDs: retained(selectiveIDs),
            selectiveRankedIDs: expectedRankedIDs(
                matching: retained(selectiveIDs),
                favorite: retained(filteredIDs)
            ),
            commonMatchIDs: retained(commonIDs),
            commonRankedIDs: expectedRankedIDs(
                matching: retained(commonIDs),
                favorite: retained(filteredIDs)
            ),
            chineseMatchIDs: retained(chineseIDs),
            mixedScriptMatchIDs: retained(mixedIDs),
            emojiMatchIDs: retained(emojiIDs),
            shortMatchIDs: retained(shortIDs),
            ocrMatchIDs: retained(ocrIDs),
            derivedMatchIDs: retained(derivedIDs),
            taggedFavoriteTerminalIDs: retained(filteredIDs)
        )
    }

    private func expectedRankedIDs(matching: Set<Int64>, favorite: Set<Int64>) -> [Int64] {
        let favoriteMatches = matching.intersection(favorite).sorted(by: >)
        let ordinaryMatches = matching.subtracting(favorite).sorted(by: >)
        return favoriteMatches + ordinaryMatches
    }

    func removeIndexedRowForControlledCorruption(id: Int64, database: DatabaseConnection) throws {
        let readStatement = try database.prepare("SELECT searchable_text FROM clipboard_history WHERE id = ?;")
        defer { sqlite3_finalize(readStatement) }
        try bind(values: [.int64(id)], to: readStatement, database: database)
        guard sqlite3_step(readStatement) == SQLITE_ROW,
              let textBytes = sqlite3_column_text(readStatement, 0) else {
            throw DatabaseError.stepFailed(database.lastErrorMessage)
        }
        let searchableText = String(cString: textBytes)

        let deleteStatement = try database.prepare(
            """
            INSERT INTO clipboard_history_fts(clipboard_history_fts, rowid, searchable_text)
            VALUES ('delete', ?, ?);
            """
        )
        defer { sqlite3_finalize(deleteStatement) }
        try bind(values: [.int64(id), .text(searchableText)], to: deleteStatement, database: database)
        guard sqlite3_step(deleteStatement) == SQLITE_DONE else {
            throw DatabaseError.stepFailed(database.lastErrorMessage)
        }
    }

    private func insertRows(rowCount: Int, database: DatabaseConnection) throws {
        let statement = try database.prepare(
            """
            INSERT INTO clipboard_history (
                id, content_type, text_content, source_app, source_bundle_id, content_hash,
                text_length, is_favorite, is_sensitive, created_at, updated_at, searchable_text,
                detected_type, first_captured_at, last_captured_at, ocr_status, ocr_text,
                derived_from_history_id, derived_action_id, derived_action_summary,
                derived_at, derived_source_preview, derived_source_hash
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, 0, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """
        )
        defer { sqlite3_finalize(statement) }

        var random = FTSScaleSeededRandom(seed: Self.seed)
        for index in 0..<rowCount {
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
            let id = Int64(index + 1)
            let payload = rowPayload(index: index, fillerBucket: random.next() % 10_007)
            let timestamp = dateCodec.string(from: Date(timeIntervalSince1970: Self.baseEpoch + Double(index)))
            let isImage = payload.ocrText != nil
            let values: [FTSScaleBinding] = [
                .int64(id), .text(isImage ? "image" : "text"), .text(payload.text),
                .text(payload.isFiltered ? "Terminal" : "Notes"),
                .text(payload.isFiltered ? "com.apple.Terminal" : "com.apple.Notes"),
                .text("fts-scale-\(Self.seed)-\(id)"), .integer(payload.text.count),
                .integer(payload.isFiltered ? 1 : 0), .text(timestamp), .text(timestamp),
                .text(payload.searchableText), .text(payload.isFiltered ? "json" : "plainText"),
                .text(timestamp), .text(timestamp), .text(payload.ocrText == nil ? "notStarted" : "succeeded"),
                payload.ocrText.map(FTSScaleBinding.text) ?? .null,
                payload.isDerived ? .int64(max(1, id - 1)) : .null,
                payload.isDerived ? .text("fixture.derived") : .null,
                payload.isDerived ? .text("Derived fixture") : .null,
                payload.isDerived ? .text(timestamp) : .null,
                payload.isDerived ? .text("fixture source") : .null,
                payload.isDerived ? .text("derived-hash-\(id)") : .null
            ]
            try bind(values: values, to: statement, database: database)
            guard sqlite3_step(statement) == SQLITE_DONE else {
                throw DatabaseError.stepFailed(database.lastErrorMessage)
            }
        }
    }

    private func insertTagAssociations(manifest: FTSScaleExpectedManifest, database: DatabaseConnection) throws {
        let timestamp = dateCodec.string(from: Date(timeIntervalSince1970: Self.baseEpoch))
        let tagStatement = try database.prepare(
            "INSERT INTO tags (id, name, normalized_key, created_at, updated_at) VALUES (1, ?, ?, ?, ?);"
        )
        defer { sqlite3_finalize(tagStatement) }
        try bind(
            values: [.text("Scale Work"), .text("scale work"), .text(timestamp), .text(timestamp)],
            to: tagStatement,
            database: database
        )
        guard sqlite3_step(tagStatement) == SQLITE_DONE else {
            throw DatabaseError.stepFailed(database.lastErrorMessage)
        }

        let association = try database.prepare(
            "INSERT INTO history_tags (history_id, tag_id, created_at) VALUES (?, 1, ?);"
        )
        defer { sqlite3_finalize(association) }
        for id in manifest.taggedFavoriteTerminalIDs.sorted() {
            sqlite3_reset(association)
            sqlite3_clear_bindings(association)
            try bind(values: [.int64(id), .text(timestamp)], to: association, database: database)
            guard sqlite3_step(association) == SQLITE_DONE else {
                throw DatabaseError.stepFailed(database.lastErrorMessage)
            }
        }
    }

    private func deleteRows(ids: Set<Int64>, database: DatabaseConnection) throws {
        let statement = try database.prepare("DELETE FROM clipboard_history WHERE id = ?;")
        defer { sqlite3_finalize(statement) }
        for id in ids.sorted() {
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
            try bind(values: [.int64(id)], to: statement, database: database)
            guard sqlite3_step(statement) == SQLITE_DONE else {
                throw DatabaseError.stepFailed(database.lastErrorMessage)
            }
        }
    }

    private func rowPayload(index: Int, fillerBucket: UInt64) -> FTSScaleRowPayload {
        var markers = ["fixture", "row", String(index), "bucket\(fillerBucket)"]
        if index % 17 == 0 { markers.append("commonneedle") }
        if index % 4093 == 0 { markers.append("selectivequartz") }
        if index % 211 == 0 { markers.append("中文检索样本") }
        if index % 307 == 0 { markers.append("alpha中文bridge") }
        if index % 401 == 0 { markers.append("emoji🧪sample") }
        if index % 43 == 0 { markers.append("短词甲") }
        if index % 887 == 0 { markers.append("filterneedle") }
        if index % 601 == 0 { markers.append("derivedneedle") }
        let text = markers.joined(separator: " ")
        let ocrText = index % 503 == 0 ? "ocrneedle invoice fixture" : nil
        return FTSScaleRowPayload(
            text: text,
            searchableText: [text, ocrText].compactMap { $0 }.joined(separator: " "),
            ocrText: ocrText,
            isDerived: index % 601 == 0,
            isFiltered: index % 887 == 0
        )
    }

    private func bind(
        values: [FTSScaleBinding],
        to statement: OpaquePointer?,
        database: DatabaseConnection
    ) throws {
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            let result: Int32
            switch value {
            case .null: result = sqlite3_bind_null(statement, index)
            case .integer(let number): result = sqlite3_bind_int(statement, index, Int32(number))
            case .int64(let number): result = sqlite3_bind_int64(statement, index, number)
            case .text(let text): result = sqlite3_bind_text(statement, index, text, -1, FTS_SCALE_TRANSIENT)
            }
            guard result == SQLITE_OK else { throw DatabaseError.bindFailed(database.lastErrorMessage) }
        }
    }
}

private struct FTSScaleRowPayload {
    let text: String
    let searchableText: String
    let ocrText: String?
    let isDerived: Bool
    let isFiltered: Bool
}

private enum FTSScaleBinding {
    case null
    case integer(Int)
    case int64(Int64)
    case text(String)
}

private struct FTSScaleSeededRandom {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}

private let FTS_SCALE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
