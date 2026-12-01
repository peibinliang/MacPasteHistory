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
    let favoriteIDs: Set<Int64>
    let structuredCases: [FTSScaleExpectedQuery]
    let compatibilityCases: [FTSScaleExpectedQuery]
    let matcherCompatibilityCases: [FTSScaleExpectedQuery]

    var retainedRowCount: Int { rowCount - deletedIDs.count }
}

struct FTSScaleExpectedQuery: Equatable {
    let name: String
    let query: String
    let matchIDs: Set<Int64>
    let rankedIDs: [Int64]
}

struct FTSScaleFixtureGenerator {
    static let seed: UInt64 = 0x4D_50_48_46_54_53_35

    private static let baseEpoch: TimeInterval = 1_577_836_800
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
        var favoriteIDs: Set<Int64> = []
        var terminalIDs: Set<Int64> = []
        var jsonIDs: Set<Int64> = []
        var workTagIDs: Set<Int64> = []
        var reviewTagIDs: Set<Int64> = []

        for index in 0..<rowCount {
            let id = Int64(index + 1)
            let isDeleted = index % 997 == 0
            if isDeleted { deletedIDs.insert(id) }
            if index % 4093 == 0 { selectiveIDs.insert(id) }
            if index % 17 == 0 || index % 887 == 0 { commonIDs.insert(id) }
            if index % 211 == 0 { chineseIDs.insert(id) }
            if index % 307 == 0 { mixedIDs.insert(id) }
            if index % 401 == 0 { emojiIDs.insert(id) }
            if index % 43 == 0 { shortIDs.insert(id) }
            if index % 503 == 0 { ocrIDs.insert(id) }
            if index % 601 == 0 { derivedIDs.insert(id) }
            if index % 887 == 0 { filteredIDs.insert(id) }
            if isFavorite(index: index) { favoriteIDs.insert(id) }
            if isTerminal(index: index) { terminalIDs.insert(id) }
            if isJSON(index: index) { jsonIDs.insert(id) }
            if hasWorkTag(index: index) { workTagIDs.insert(id) }
            if hasReviewTag(index: index) { reviewTagIDs.insert(id) }
        }
        let retained: (Set<Int64>) -> Set<Int64> = { $0.subtracting(deletedIDs) }
        favoriteIDs = retained(favoriteIDs)
        terminalIDs = retained(terminalIDs)
        jsonIDs = retained(jsonIDs)
        workTagIDs = retained(workTagIDs)
        reviewTagIDs = retained(reviewTagIDs)
        let retainedCommon = retained(commonIDs)
        let structuredCases = expectedStructuredCases(
            commonIDs: retainedCommon,
            favoriteIDs: favoriteIDs,
            terminalIDs: terminalIDs,
            jsonIDs: jsonIDs,
            workTagIDs: workTagIDs,
            reviewTagIDs: reviewTagIDs
        )
        let compatibilityCases = expectedCompatibilityCases(
            favoriteIDs: favoriteIDs,
            deletedIDs: deletedIDs,
            rowCount: rowCount
        )
        return FTSScaleExpectedManifest(
            seed: Self.seed,
            rowCount: rowCount,
            deletedIDs: deletedIDs,
            selectiveMatchIDs: retained(selectiveIDs),
            selectiveRankedIDs: expectedRankedIDs(
                matching: retained(selectiveIDs),
                favorite: favoriteIDs
            ),
            commonMatchIDs: retainedCommon,
            commonRankedIDs: expectedRankedIDs(
                matching: retained(commonIDs),
                favorite: favoriteIDs
            ),
            chineseMatchIDs: retained(chineseIDs),
            mixedScriptMatchIDs: retained(mixedIDs),
            emojiMatchIDs: retained(emojiIDs),
            shortMatchIDs: retained(shortIDs),
            ocrMatchIDs: retained(ocrIDs),
            derivedMatchIDs: retained(derivedIDs),
            taggedFavoriteTerminalIDs: retained(filteredIDs),
            favoriteIDs: favoriteIDs,
            structuredCases: structuredCases,
            compatibilityCases: compatibilityCases,
            matcherCompatibilityCases: [
                FTSScaleExpectedQuery(
                    name: "normalization",
                    query: "RE\u{301}SUME\u{301}ZEBRA",
                    matchIDs: Set([Int64(rowCount)]),
                    rankedIDs: [Int64(rowCount)]
                ),
                FTSScaleExpectedQuery(
                    name: "fuzzy-only",
                    query: "archvefixture",
                    matchIDs: Set([Int64(rowCount - 1)]),
                    rankedIDs: [Int64(rowCount - 1)]
                )
            ]
        )
    }

    private func expectedStructuredCases(
        commonIDs: Set<Int64>,
        favoriteIDs: Set<Int64>,
        terminalIDs: Set<Int64>,
        jsonIDs: Set<Int64>,
        workTagIDs: Set<Int64>,
        reviewTagIDs: Set<Int64>
    ) -> [FTSScaleExpectedQuery] {
        let parser = SearchQueryParser()
        let parsedDate = parser.parse("after:2020-07-01").after
        let afterDateIDs = Set(commonIDs.filter { id in
            guard let parsedDate else { return false }
            return fixtureDate(id: id) >= parsedDate
        })
        let dimensions: [(name: String, token: String, ids: Set<Int64>)] = [
            ("app", "app:Terminal", terminalIDs),
            ("type", "type:json", jsonIDs),
            ("favorite", "fav:true", favoriteIDs),
            ("date", "after:2020-07-01", afterDateIDs),
            ("tag", "tag:\"Scale Work\"", workTagIDs)
        ]
        var cases: [FTSScaleExpectedQuery] = []
        for mask in 1..<(1 << dimensions.count) {
            let selected = dimensions.enumerated().filter { mask & (1 << $0.offset) != 0 }.map(\.element)
            let matches = selected.reduce(commonIDs) { $0.intersection($1.ids) }
            cases.append(FTSScaleExpectedQuery(
                name: selected.map(\.name).joined(separator: "+"),
                query: (["commonneedle"] + selected.map(\.token)).joined(separator: " "),
                matchIDs: matches,
                rankedIDs: expectedRankedIDs(matching: matches, favorite: favoriteIDs)
            ))
        }
        let multipleTagMatches = commonIDs.intersection(workTagIDs).intersection(reviewTagIDs)
        cases.append(FTSScaleExpectedQuery(
            name: "multiple-tags",
            query: "commonneedle tag:\"Scale Work\" tag:\"Scale Review\"",
            matchIDs: multipleTagMatches,
            rankedIDs: expectedRankedIDs(matching: multipleTagMatches, favorite: favoriteIDs)
        ))
        let fullMultipleTagMatches = dimensions.reduce(commonIDs) { $0.intersection($1.ids) }
            .intersection(reviewTagIDs)
        cases.append(FTSScaleExpectedQuery(
            name: "app+type+favorite+date+multiple-tags",
            query: "commonneedle app:Terminal type:json fav:true after:2020-07-01 "
                + "tag:\"Scale Work\" tag:\"Scale Review\"",
            matchIDs: fullMultipleTagMatches,
            rankedIDs: expectedRankedIDs(matching: fullMultipleTagMatches, favorite: favoriteIDs)
        ))
        let before = parser.parse("before:2020-07-01").before
        let window = parser.parse("after:2020-03-01 before:2020-07-01")
        let beforeIDs = dateFilteredIDs(commonIDs, after: nil, before: before)
        let windowIDs = dateFilteredIDs(commonIDs, after: window.after, before: window.before)
        let favoriteFalseIDs = commonIDs.subtracting(favoriteIDs)
        let variants: [(String, String, Set<Int64>)] = [
            ("favorite-false", "commonneedle fav:false", favoriteFalseIDs),
            ("before", "commonneedle before:2020-07-01", beforeIDs),
            ("date-window", "commonneedle after:2020-03-01 before:2020-07-01", windowIDs),
            (
                "favorite-false+date-window",
                "commonneedle fav:false after:2020-03-01 before:2020-07-01",
                favoriteFalseIDs.intersection(windowIDs)
            ),
            (
                "unicode-equivalent-tag",
                "commonneedle tag:\"ＳＣＡＬＥ ＷＯＲＫ\"",
                commonIDs.intersection(workTagIDs)
            )
        ]
        cases.append(contentsOf: variants.map { name, query, matches in
            FTSScaleExpectedQuery(
                name: name,
                query: query,
                matchIDs: matches,
                rankedIDs: expectedRankedIDs(matching: matches, favorite: favoriteIDs)
            )
        })
        return cases
    }

    private func dateFilteredIDs(
        _ ids: Set<Int64>,
        after: Date?,
        before: Date?
    ) -> Set<Int64> {
        Set(ids.filter { id in
            let date = fixtureDate(id: id)
            return (after.map { date >= $0 } ?? true)
                && (before.map { date <= $0 } ?? true)
        })
    }

    private func fixtureDate(id: Int64) -> Date {
        Date(timeIntervalSince1970: Self.baseEpoch + Double(id - 1) * 3_600)
    }

    private func expectedCompatibilityCases(
        favoriteIDs: Set<Int64>,
        deletedIDs: Set<Int64>,
        rowCount: Int
    ) -> [FTSScaleExpectedQuery] {
        let definitions: [(String, String, (Int) -> Bool)] = [
            ("short", "短词甲", { $0 % 43 == 0 }),
            ("chinese", "中文检索", { $0 % 211 == 0 }),
            ("mixed-script", "alpha中文", { $0 % 307 == 0 }),
            ("emoji", "emoji🧪sample", { $0 % 401 == 0 })
        ]
        return definitions.map { name, query, predicate in
            let allMatches = Set((0..<rowCount).compactMap { index -> Int64? in
                let id = Int64(index + 1)
                return predicate(index) && deletedIDs.contains(id) == false ? id : nil
            })
            let matches = Set(allMatches.sorted(by: >).prefix(500))
            return FTSScaleExpectedQuery(
                name: name,
                query: query,
                matchIDs: matches,
                rankedIDs: expectedRankedIDs(matching: matches, favorite: favoriteIDs)
            )
        }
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
            let payload = rowPayload(index: index, rowCount: rowCount, fillerBucket: random.next() % 10_007)
            let timestamp = dateCodec.string(
                from: Date(timeIntervalSince1970: Self.baseEpoch + Double(index) * 3_600)
            )
            let isImage = payload.ocrText != nil
            let values: [FTSScaleBinding] = [
                .int64(id), .text(isImage ? "image" : "text"), .text(payload.text),
                .text(payload.isTerminal ? "Terminal" : "Notes"),
                .text(payload.isTerminal ? "com.apple.Terminal" : "com.apple.Notes"),
                .text("fts-scale-\(Self.seed)-\(id)"), .integer(payload.text.count),
                .integer(payload.isFavorite ? 1 : 0), .text(timestamp), .text(timestamp),
                .text(payload.searchableText), .text(payload.isJSON ? "json" : "plainText"),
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
            "INSERT INTO tags (id, name, normalized_key, created_at, updated_at) VALUES (?, ?, ?, ?, ?);"
        )
        defer { sqlite3_finalize(tagStatement) }
        for (id, name, key) in [(1, "Scale Work", "scale work"), (2, "Scale Review", "scale review")] {
            sqlite3_reset(tagStatement)
            sqlite3_clear_bindings(tagStatement)
            try bind(
                values: [.integer(id), .text(name), .text(key), .text(timestamp), .text(timestamp)],
                to: tagStatement,
                database: database
            )
            guard sqlite3_step(tagStatement) == SQLITE_DONE else {
                throw DatabaseError.stepFailed(database.lastErrorMessage)
            }
        }

        let association = try database.prepare(
            "INSERT INTO history_tags (history_id, tag_id, created_at) VALUES (?, ?, ?);"
        )
        defer { sqlite3_finalize(association) }
        for index in 0..<manifest.rowCount {
            let historyID = Int64(index + 1)
            guard manifest.deletedIDs.contains(historyID) == false else { continue }
            for tagID in [hasWorkTag(index: index) ? 1 : nil, hasReviewTag(index: index) ? 2 : nil].compactMap({ $0 }) {
                sqlite3_reset(association)
                sqlite3_clear_bindings(association)
                try bind(
                    values: [.int64(historyID), .integer(tagID), .text(timestamp)],
                    to: association,
                    database: database
                )
                guard sqlite3_step(association) == SQLITE_DONE else {
                    throw DatabaseError.stepFailed(database.lastErrorMessage)
                }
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

    private func rowPayload(index: Int, rowCount: Int, fillerBucket: UInt64) -> FTSScaleRowPayload {
        var markers = ["fixture", "row", String(index), "bucket\(fillerBucket)"]
        if index % 17 == 0 || index % 887 == 0 { markers.append("commonneedle") }
        if index % 4093 == 0 { markers.append("selectivequartz") }
        if index % 211 == 0 { markers.append("中文检索样本") }
        if index % 307 == 0 { markers.append("alpha中文bridge") }
        if index % 401 == 0 { markers.append("emoji🧪sample") }
        if index % 43 == 0 { markers.append("短词甲") }
        if index % 887 == 0 { markers.append("filterneedle") }
        if index % 601 == 0 { markers.append("derivedneedle") }
        if index == rowCount - 1 { markers.append("RésuméZebra") }
        if index == rowCount - 2 { markers.append("archivefixture") }
        let text = markers.joined(separator: " ")
        let ocrText = index % 503 == 0 ? "ocrneedle invoice fixture" : nil
        return FTSScaleRowPayload(
            text: text,
            searchableText: [text, ocrText].compactMap { $0 }.joined(separator: " "),
            ocrText: ocrText,
            isDerived: index % 601 == 0,
            isTerminal: isTerminal(index: index),
            isJSON: isJSON(index: index),
            isFavorite: isFavorite(index: index)
        )
    }

    private func isTerminal(index: Int) -> Bool { index % 11 == 0 || index % 887 == 0 }
    private func isJSON(index: Int) -> Bool { index % 13 == 0 || index % 887 == 0 }
    private func isFavorite(index: Int) -> Bool { index % 7 == 0 || index % 887 == 0 }
    private func hasWorkTag(index: Int) -> Bool { index % 19 == 0 || index % 887 == 0 }
    private func hasReviewTag(index: Int) -> Bool { index % 23 == 0 || index % 887 == 0 }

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
    let isTerminal: Bool
    let isJSON: Bool
    let isFavorite: Bool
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
