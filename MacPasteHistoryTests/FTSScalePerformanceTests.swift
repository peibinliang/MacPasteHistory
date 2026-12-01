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

        let provider = SearchCandidateProvider(databaseURL: temporary.url)
        let selectiveRequest = request(query: "selectivequartz")
        let commonRequest = request(query: "commonneedle")
        let ranker = Self.deterministicRanker()
        try await assertExactSearchMatrix(
            manifest: manifest,
            provider: provider,
            ranker: ranker,
            database: temporary.connection,
            phase: "migration/backfill"
        )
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
        try await assertCancellationAndLatestGeneration(
            provider: provider,
            manifest: manifest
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
        try await assertExactSearchMatrix(
            manifest: manifest,
            provider: provider,
            ranker: ranker,
            database: temporary.connection,
            phase: "rebuild"
        )

        let journal = try scalarText("PRAGMA journal_mode;", database: temporary.connection)
        let sqliteVersion = try scalarText("SELECT sqlite_version();", database: temporary.connection)
        let environment = ProcessInfo.processInfo.environment
        let evidence: [String: Any] = [
            "tier": tier.description,
            "rows": tier.rawValue,
            "retainedRows": manifest.retainedRowCount,
            "seed": String(manifest.seed),
            "samples": samples,
            "journalMode": journal.uppercased(),
            "sqliteVersion": sqliteVersion,
            "fts5": capabilities.supportsFTS5,
            "trigram": capabilities.supportsTrigramTokenizer,
            "searchP95Ms": p95,
            "providerP95Ms": providerP95,
            "rankerP95Ms": rankerP95,
            "limitMs": tier.p95BudgetMilliseconds,
            "backfillMs": milliseconds(backfillDuration),
            "rebuildMs": milliseconds(rebuildDuration),
            "peakRssBytes": peakResidentBytes(),
            "os": ProcessInfo.processInfo.operatingSystemVersionString,
            "cpu": ProcessInfo.processInfo.processorCount,
            "physicalMemoryBytes": ProcessInfo.processInfo.physicalMemory,
            "candidateCommit": environment["MACPASTE_FTS_CANDIDATE_COMMIT"] ?? "",
            "evidenceRunID": environment["MACPASTE_FTS_EVIDENCE_RUN_ID"] ?? "",
            "fixtureSourceSha256": environment["MACPASTE_FTS_FIXTURE_SOURCE_SHA256"] ?? "",
            "correctness": "PASS",
            "cancellation": "PASS",
            "migration": "PASS",
            "rebuild": "PASS"
        ]
        let evidenceData = try JSONSerialization.data(withJSONObject: evidence, options: [.sortedKeys])
        let attachment = XCTAttachment(string: try XCTUnwrap(String(data: evidenceData, encoding: .utf8)))
        attachment.name = "FTS scale matrix \(tier)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func request(query: String) -> SearchCandidateRequest {
        let parsedQuery = SearchQueryParser().parse(query)
        let merged = SearchFilterMerger().merge(parsedQuery: parsedQuery, controls: SearchUIFilters())
        return SearchCandidateRequest(
            parsedQuery: parsedQuery,
            storageContentType: merged.storageContentType,
            sourceFilter: merged.sourceFilter,
            timeRange: merged.timeRange,
            favoritesOnly: merged.favoritesOnly,
            limit: 500
        )
    }

    private func assertExactSearchMatrix(
        manifest: FTSScaleExpectedManifest,
        provider: SearchCandidateProvider,
        ranker: SearchRanker,
        database: DatabaseConnection,
        phase: String
    ) async throws {
        let retainedIDs = Set((1...Int64(manifest.rowCount)).filter { manifest.deletedIDs.contains($0) == false })
        XCTAssertEqual(try allIndexedIDs(database: database), retainedIDs, "\(phase): exact FTS row coverage")
        XCTAssertEqual(try indexedIDs(term: "selectivequartz", database: database), manifest.selectiveMatchIDs)
        XCTAssertEqual(try indexedIDs(term: "commonneedle", database: database), manifest.commonMatchIDs)
        XCTAssertEqual(try indexedIDs(term: "中文检索", database: database), manifest.chineseMatchIDs)
        XCTAssertEqual(try indexedIDs(term: "alpha中文", database: database), manifest.mixedScriptMatchIDs)
        XCTAssertEqual(try indexedIDs(term: "ocrneedle", database: database), manifest.ocrMatchIDs)
        XCTAssertEqual(try indexedIDs(term: "derivedneedle", database: database), manifest.derivedMatchIDs)
        XCTAssertEqual(try filteredIDs(database: database), manifest.taggedFavoriteTerminalIDs)

        for expected in manifest.structuredCases {
            let request = request(query: expected.query)
            let candidates = try await provider.indexedCandidates(for: request)
            XCTAssertEqual(Set(candidates.map(\.id)), expected.matchIDs, "\(phase): \(expected.name) membership")
            XCTAssertEqual(
                ranker.rank(items: candidates, terms: request.parsedQuery.terms).map(\.item.id),
                expected.rankedIDs,
                "\(phase): \(expected.name) rank order"
            )
        }
        for expected in manifest.compatibilityCases {
            let request = request(query: expected.query)
            let candidates = try await provider.compatibilityCandidates(for: request, limit: 500)
            XCTAssertEqual(Set(candidates.map(\.id)), expected.matchIDs, "\(phase): \(expected.name) membership")
            XCTAssertEqual(
                ranker.rank(items: candidates, terms: request.parsedQuery.terms).map(\.item.id),
                expected.rankedIDs,
                "\(phase): \(expected.name) rank order"
            )
        }
        let compatibilityCoordinator = SearchCoordinator(
            recallProvider: provider,
            sleeper: FTSScaleImmediateSleeper()
        )
        for expected in manifest.matcherCompatibilityCases {
            let response = await compatibilityCoordinator.search(
                input: expected.query,
                loadedItems: [],
                filters: SearchUIFilters()
            )
            XCTAssertTrue(response.isCurrent, "\(phase): \(expected.name) remained current")
            XCTAssertEqual(
                Set(response.results.map(\.item.id)),
                expected.matchIDs,
                "\(phase): \(expected.name) membership"
            )
            XCTAssertEqual(response.results.map(\.item.id), expected.rankedIDs, "\(phase): \(expected.name) rank order")
        }
    }

    private func assertCancellationAndLatestGeneration(
        provider: SearchCandidateProvider,
        manifest: FTSScaleExpectedManifest
    ) async throws {
        let cancellationProvider = FTSScaleBlockingRecallProvider(
            provider: provider,
            blockedQuery: "commonneedle"
        )
        let cancellationCoordinator = SearchCoordinator(
            recallProvider: cancellationProvider,
            ranker: Self.deterministicRanker(),
            sleeper: FTSScaleImmediateSleeper()
        )
        let cancelledTask = Task {
            await cancellationCoordinator.search(
                input: "commonneedle",
                loadedItems: [],
                filters: SearchUIFilters()
            )
        }
        await cancellationProvider.waitUntilBlocked()
        await cancellationCoordinator.cancelCurrentSearch()
        await cancellationProvider.release()
        let cancelled = await cancelledTask.value
        XCTAssertFalse(cancelled.isCurrent)
        XCTAssertTrue(cancelled.results.isEmpty)

        let generationProvider = FTSScaleBlockingRecallProvider(
            provider: provider,
            blockedQuery: "commonneedle"
        )
        let generationCoordinator = SearchCoordinator(
            recallProvider: generationProvider,
            ranker: Self.deterministicRanker(),
            sleeper: FTSScaleImmediateSleeper()
        )
        let olderTask = Task {
            await generationCoordinator.search(
                input: "commonneedle",
                loadedItems: [],
                filters: SearchUIFilters()
            )
        }
        await generationProvider.waitUntilBlocked()
        let latest = await generationCoordinator.search(
            input: "selectivequartz",
            loadedItems: [],
            filters: SearchUIFilters()
        )
        await generationProvider.release()
        let older = await olderTask.value
        XCTAssertTrue(latest.isCurrent)
        XCTAssertEqual(latest.results.map(\.item.id), manifest.selectiveRankedIDs)
        XCTAssertFalse(older.isCurrent)
        XCTAssertTrue(older.results.isEmpty)
    }

    private static func deterministicRanker() -> SearchRanker {
        SearchRanker(now: { Date(timeIntervalSince1970: 4_102_444_800) })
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

    private func allIndexedIDs(database: DatabaseConnection) throws -> Set<Int64> {
        let statement = try database.prepare("SELECT rowid FROM clipboard_history_fts ORDER BY rowid DESC;")
        defer { sqlite3_finalize(statement) }
        var ids: Set<Int64> = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: ids.insert(sqlite3_column_int64(statement, 0))
            case SQLITE_DONE: return ids
            default: throw DatabaseError.stepFailed(database.lastErrorMessage)
            }
        }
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

private struct FTSScaleImmediateSleeper: SearchSleeping {
    func sleep(for delay: TimeInterval) async {}
}

private actor FTSScaleBlockingRecallProvider: SearchRecallCandidateProviding {
    private let provider: SearchCandidateProvider
    private let blockedQuery: String
    private var didBlock = false
    private var releaseContinuation: CheckedContinuation<Void, Never>?

    init(provider: SearchCandidateProvider, blockedQuery: String) {
        self.provider = provider
        self.blockedQuery = blockedQuery
    }

    func indexedCandidates(for request: SearchCandidateRequest) async throws -> [ClipboardHistoryItem] {
        try await provider.indexedCandidates(for: request)
    }

    func indexedCandidatePage(
        for request: SearchCandidateRequest,
        after cursor: SearchCandidateCursor?,
        pageSize: Int
    ) async throws -> SearchCandidatePage {
        if request.parsedQuery.rawInput == blockedQuery, didBlock == false {
            didBlock = true
            await withCheckedContinuation { continuation in
                releaseContinuation = continuation
            }
        }
        return try await provider.indexedCandidatePage(for: request, after: cursor, pageSize: pageSize)
    }

    func compatibilityCandidates(
        for request: SearchCandidateRequest,
        limit: Int
    ) async throws -> [ClipboardHistoryItem] {
        try await provider.compatibilityCandidates(for: request, limit: limit)
    }

    func waitUntilBlocked() async {
        while releaseContinuation == nil { await Task.yield() }
    }

    func release() {
        releaseContinuation?.resume()
        releaseContinuation = nil
    }
}
