import Darwin
import SQLite3
import XCTest

@testable import MacPasteHistory

final class FTSScalePerformanceTests: XCTestCase {
    func testRequestedScaleTier_meetsCorrectnessCapabilityJournalAndLatencyGates() async throws {
        guard let tier = FTSScaleTier.requested() else { throw XCTSkip("FTS scale matrix disabled") }
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        let generator = FTSScaleFixtureGenerator()

        let manifest = try generator.generateV6Fixture(tier: tier, database: temporary.connection)
        let backfillStart = ContinuousClock.now
        try MigrationManager(database: temporary.connection).migrate()
        let backfillDuration = backfillStart.duration(to: .now)

        XCTAssertEqual(try scalarText("PRAGMA journal_mode;", database: temporary.connection), "delete")
        let capabilities = try FTS5CapabilityProbe(database: temporary.connection).probe()
        XCTAssertTrue(capabilities.supportsFTS5)
        XCTAssertTrue(capabilities.supportsTrigramTokenizer)
        XCTAssertEqual(
            try scalarInt("SELECT COUNT(*) FROM clipboard_history;", database: temporary.connection),
            manifest.retainedRowCount
        )
        XCTAssertEqual(
            try indexedIDs(term: "selectivequartz", database: temporary.connection),
            manifest.selectiveMatchIDs
        )
        XCTAssertEqual(try indexedIDs(term: "commonneedle", database: temporary.connection), manifest.commonMatchIDs)
        XCTAssertEqual(try indexedIDs(term: "中文检索", database: temporary.connection), manifest.chineseMatchIDs)
        XCTAssertEqual(
            try indexedIDs(term: "alpha中文", database: temporary.connection),
            manifest.mixedScriptMatchIDs
        )
        XCTAssertEqual(try indexedIDs(term: "ocrneedle", database: temporary.connection), manifest.ocrMatchIDs)
        XCTAssertEqual(try indexedIDs(term: "derivedneedle", database: temporary.connection), manifest.derivedMatchIDs)
        XCTAssertEqual(try filteredIDs(database: temporary.connection), manifest.taggedFavoriteTerminalIDs)

        let provider = SearchCandidateProvider(databaseURL: temporary.url)
        let selectiveRequest = request(query: "selectivequartz")
        let commonRequest = request(query: "commonneedle")
        let ranker = SearchRanker(now: { Date(timeIntervalSince1970: 2_000_000_000) })
        let selectiveWarmup = try await provider.indexedCandidates(for: selectiveRequest)
        let commonWarmup = try await provider.indexedCandidates(for: commonRequest)
        XCTAssertEqual(
            ranker.rank(items: selectiveWarmup, terms: ["selectivequartz"]).map(\.item.id),
            manifest.selectiveRankedIDs
        )
        XCTAssertEqual(
            ranker.rank(items: commonWarmup, terms: ["commonneedle"]).map(\.item.id),
            manifest.commonRankedIDs
        )
        let compatibility = try await provider.compatibilityCandidates(
            for: request(query: "短词甲"),
            limit: 500
        )
        XCTAssertEqual(
            compatibility.map(\.id),
            Array(manifest.shortMatchIDs.sorted(by: >).prefix(500))
        )
        let emojiCompatibility = try await provider.compatibilityCandidates(
            for: request(query: "emoji🧪sample"),
            limit: 500
        )
        XCTAssertEqual(
            emojiCompatibility.map(\.id),
            Array(manifest.emojiMatchIDs.sorted(by: >).prefix(500))
        )
        let samples = sampleCount()
        var durations: [Double] = []
        var providerDurations: [Double] = []
        var rankerDurations: [Double] = []
        for sample in 0..<samples {
            let request = sample.isMultiple(of: 2) ? selectiveRequest : commonRequest
            let start = ContinuousClock.now
            let candidates = try await provider.indexedCandidates(for: request)
            let providerFinished = ContinuousClock.now
            _ = ranker.rank(items: candidates, terms: request.parsedQuery.terms)
            let finished = ContinuousClock.now
            providerDurations.append(milliseconds(start.duration(to: providerFinished)))
            rankerDurations.append(milliseconds(providerFinished.duration(to: finished)))
            durations.append(milliseconds(start.duration(to: finished)))
        }
        let p95 = percentile95(durations)
        let providerP95 = percentile95(providerDurations)
        let rankerP95 = percentile95(rankerDurations)
        XCTAssertLessThanOrEqual(
            p95,
            tier.p95BudgetMilliseconds,
            "provider_p95_ms=\(providerP95) ranker_p95_ms=\(rankerP95)"
        )

        let corruptionID = try XCTUnwrap(manifest.selectiveMatchIDs.sorted().first)
        try generator.removeIndexedRowForControlledCorruption(id: corruptionID, database: temporary.connection)
        let healthService = FTSIndexHealthService(databaseURL: temporary.url)
        let corruptReport = try await healthService.diagnose()
        XCTAssertEqual(corruptReport.status, .recoverable)
        let rebuildStart = ContinuousClock.now
        let rebuild = try await healthService.rebuild()
        let rebuildDuration = rebuildStart.duration(to: .now)
        XCTAssertEqual(rebuild.report.status, .healthy)
        XCTAssertEqual(
            try indexedIDs(term: "selectivequartz", database: temporary.connection),
            manifest.selectiveMatchIDs
        )

        let journal = try scalarText("PRAGMA journal_mode;", database: temporary.connection)
        let sqliteVersion = try scalarText("SELECT sqlite_version();", database: temporary.connection)
        let evidence = "tier=\(tier) seed=\(manifest.seed) samples=\(samples) journal=\(journal) "
            + "sqlite=\(sqliteVersion) fts5=\(capabilities.supportsFTS5) "
            + "trigram=\(capabilities.supportsTrigramTokenizer) "
            + "p95_ms=\(String(format: "%.3f", p95)) "
            + "provider_p95_ms=\(String(format: "%.3f", providerP95)) "
            + "ranker_p95_ms=\(String(format: "%.3f", rankerP95)) "
            + "backfill_ms=\(String(format: "%.3f", milliseconds(backfillDuration))) "
            + "rebuild_ms=\(String(format: "%.3f", milliseconds(rebuildDuration))) "
            + "peak_rss_bytes=\(peakResidentBytes()) "
            + "os=\(ProcessInfo.processInfo.operatingSystemVersionString) "
            + "cpu=\(ProcessInfo.processInfo.processorCount) "
            + "physical_memory_bytes=\(ProcessInfo.processInfo.physicalMemory) "
            + "command=scripts/run-fts-scale-matrix.sh"
        let attachment = XCTAttachment(string: evidence)
        attachment.name = "FTS scale matrix \(tier)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func request(query: String) -> SearchCandidateRequest {
        SearchCandidateRequest(
            parsedQuery: SearchQueryParser().parse(query),
            storageContentType: nil,
            sourceFilter: .all,
            timeRange: .all,
            favoritesOnly: false,
            limit: 500
        )
    }

    private func indexedIDs(term: String, database: DatabaseConnection) throws -> Set<Int64> {
        let statement = try database.prepare(
            "SELECT rowid FROM clipboard_history_fts WHERE clipboard_history_fts MATCH ?;"
        )
        defer { sqlite3_finalize(statement) }
        let expression = try FTSLiteralQueryEncoder.encode(terms: [term])
        guard sqlite3_bind_text(statement, 1, expression, -1, FTS_SCALE_TEST_TRANSIENT) == SQLITE_OK else {
            throw DatabaseError.bindFailed(database.lastErrorMessage)
        }
        var ids: Set<Int64> = []
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_ROW {
                ids.insert(sqlite3_column_int64(statement, 0))
            } else if result == SQLITE_DONE {
                break
            } else {
                throw DatabaseError.stepFailed(database.lastErrorMessage)
            }
        }
        return ids
    }

    private func filteredIDs(database: DatabaseConnection) throws -> Set<Int64> {
        let statement = try database.prepare(
            """
            SELECT clipboard_history.id
            FROM clipboard_history
            JOIN history_tags ON history_tags.history_id = clipboard_history.id
            JOIN tags ON tags.id = history_tags.tag_id
            WHERE clipboard_history.is_favorite = 1
              AND clipboard_history.source_bundle_id = 'com.apple.Terminal'
              AND tags.normalized_key = 'scale work'
              AND clipboard_history.id IN (
                  SELECT rowid FROM clipboard_history_fts
                  WHERE clipboard_history_fts MATCH 'filterneedle'
              );
            """
        )
        defer { sqlite3_finalize(statement) }
        var ids: Set<Int64> = []
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_ROW {
                ids.insert(sqlite3_column_int64(statement, 0))
            } else if result == SQLITE_DONE {
                break
            } else {
                throw DatabaseError.stepFailed(database.lastErrorMessage)
            }
        }
        return ids
    }

    private func sampleCount() -> Int {
        let value = ProcessInfo.processInfo.environment["MACPASTE_FTS_SAMPLE_COUNT"].flatMap(Int.init) ?? 20
        return max(10, min(value, 200))
    }

    private func percentile95(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        let index = min(sorted.count - 1, Int(ceil(Double(sorted.count) * 0.95)) - 1)
        return sorted[index]
    }

    private func milliseconds(_ duration: Duration) -> Double {
        let components = duration.components
        return Double(components.seconds) * 1_000 + Double(components.attoseconds) / 1_000_000_000_000_000
    }

    private func peakResidentBytes() -> UInt64 {
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { return 0 }
        return UInt64(usage.ru_maxrss)
    }

    private func scalarText(_ sql: String, database: DatabaseConnection) throws -> String {
        let statement = try database.prepare(sql)
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW, let text = sqlite3_column_text(statement, 0) else {
            throw DatabaseError.stepFailed(database.lastErrorMessage)
        }
        return String(cString: text)
    }

    private func scalarInt(_ sql: String, database: DatabaseConnection) throws -> Int {
        let statement = try database.prepare(sql)
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { throw DatabaseError.stepFailed(database.lastErrorMessage) }
        return Int(sqlite3_column_int64(statement, 0))
    }
}

private let FTS_SCALE_TEST_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
