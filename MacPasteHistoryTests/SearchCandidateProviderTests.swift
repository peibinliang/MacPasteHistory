import XCTest

@testable import MacPasteHistory

final class SearchCandidateProviderTests: XCTestCase {
    private var temporaryDatabase: TemporaryDatabase!
    private var repository: ClipboardHistoryRepository!

    override func setUpWithError() throws {
        try super.setUpWithError()
        temporaryDatabase = try TemporaryDatabase()
        try MigrationManager(database: temporaryDatabase.connection).migrate()
        repository = ClipboardHistoryRepository(database: temporaryDatabase.connection)
    }

    override func tearDownWithError() throws {
        repository = nil
        temporaryDatabase?.remove()
        temporaryDatabase = nil
        try super.tearDownWithError()
    }

    func testCandidates_returnsOnlyRowsMatchingTextTypeSourceAndFavoriteFilters() async throws {
        let terminalJSON = try repository.saveText(
            "search deployment manifest",
            sourceApp: "Terminal",
            sourceBundleID: "com.apple.Terminal"
        )
        try repository.updateDetectedType(
            id: terminalJSON.id,
            result: ContentDetectionResult(type: .json, confidence: 0.9, version: 1, detectedAt: Date())
        )
        try repository.setFavorite(true, id: terminalJSON.id)
        _ = try repository.saveText(
            "different deployment manifest",
            sourceApp: "Notes",
            sourceBundleID: "com.apple.Notes"
        )

        let request = SearchCandidateRequest(
            parsedQuery: SearchQueryParser().parse("deployment type:json app:terminal fav:true"),
            storageContentType: nil,
            sourceFilter: HistoryQuery.SourceFilter(appName: "terminal", bundleID: nil),
            timeRange: .all,
            favoritesOnly: true,
            limit: 50
        )
        let provider = SearchCandidateProvider(databaseURL: temporaryDatabase.url)

        let candidates = try await provider.candidates(for: request)

        XCTAssertEqual(candidates.map(\.id), [terminalJSON.id])
    }

    func testCandidates_usesIndependentReadOnlyConnectionForMigratedDatabase() async throws {
        let saved = try repository.saveText("independent reader", sourceApp: nil, sourceBundleID: nil)
        let provider = SearchCandidateProvider(databaseURL: temporaryDatabase.url)
        let request = SearchCandidateRequest(
            parsedQuery: SearchQueryParser().parse("independent"),
            storageContentType: .text,
            sourceFilter: .all,
            timeRange: .all,
            favoritesOnly: false,
            limit: 10
        )

        let candidates = try await provider.candidates(for: request)

        XCTAssertEqual(candidates.map(\.id), [saved.id])
    }

    func testCandidates_whenSearchV2SchemaIsUnavailable_shouldUseBoundedLegacyRecall() async throws {
        for trigger in [
            "clipboard_history_fts_ai",
            "clipboard_history_fts_ad",
            "clipboard_history_fts_au_searchable_text"
        ] {
            try temporaryDatabase.connection.execute("DROP TRIGGER \(trigger);")
        }
        try temporaryDatabase.connection.execute("DROP TABLE clipboard_history_fts;")
        try temporaryDatabase.connection.execute("DELETE FROM schema_migrations WHERE version = 7;")
        try temporaryDatabase.connection.execute("PRAGMA user_version = 6;")

        for index in 0..<501 {
            _ = try repository.saveText(
                "legacy fallback match \(index)",
                sourceApp: nil,
                sourceBundleID: nil,
                capturedAt: Date(timeIntervalSince1970: Double(index))
            )
        }
        let request = SearchCandidateRequest(
            parsedQuery: SearchQueryParser().parse("legacy fallback match"),
            storageContentType: .text,
            sourceFilter: .all,
            timeRange: .all,
            favoritesOnly: false,
            limit: 500
        )

        let candidates = try await SearchCandidateProvider(databaseURL: temporaryDatabase.url)
            .candidates(for: request)

        XCTAssertEqual(candidates.count, 500)
        XCTAssertEqual(candidates.first?.textContent, "legacy fallback match 500")
        XCTAssertFalse(candidates.contains { $0.textContent == "legacy fallback match 0" })
    }

    func testCandidates_whenRuntimeCapabilityIsUnavailable_shouldUseBoundedLegacyRecallDespiteV7Schema() async throws {
        for index in 0..<501 {
            _ = try repository.saveText(
                "runtime fallback match \(index)",
                sourceApp: nil,
                sourceBundleID: nil,
                capturedAt: Date(timeIntervalSince1970: Double(index))
            )
        }
        let request = SearchCandidateRequest(
            parsedQuery: SearchQueryParser().parse("runtime fallback match"),
            storageContentType: .text,
            sourceFilter: .all,
            timeRange: .all,
            favoritesOnly: false,
            limit: 500
        )
        let provider = SearchCandidateProvider(
            databaseURL: temporaryDatabase.url,
            searchV2Capability: .unavailable
        )

        let candidates = try await provider.candidates(for: request)

        XCTAssertEqual(candidates.count, 500)
        XCTAssertEqual(candidates.first?.textContent, "runtime fallback match 500")
        XCTAssertFalse(candidates.contains { $0.textContent == "runtime fallback match 0" })
    }

    func testIndexedCandidatePage_whenSearchV2IsUnavailable_shouldReturnEveryRelationalBucketIDOnce() async throws {
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
        let exact = try repository.saveText(
            "needle",
            sourceApp: nil,
            sourceBundleID: nil,
            capturedAt: baseDate
        )
        var expectedIDs: Set<Int64> = [exact.id]
        for index in 0..<51 {
            let prefix = try repository.saveText(
                "needle prefix \(index)",
                sourceApp: nil,
                sourceBundleID: nil,
                capturedAt: baseDate.addingTimeInterval(Double(index + 1))
            )
            let substring = try repository.saveText(
                "context needle substring \(index)",
                sourceApp: nil,
                sourceBundleID: nil,
                capturedAt: baseDate.addingTimeInterval(Double(index + 101))
            )
            expectedIDs.insert(prefix.id)
            expectedIDs.insert(substring.id)
        }
        XCTAssertGreaterThan(expectedIDs.count, SearchCandidatePage.minimumPageSize)
        let request = SearchCandidateRequest(
            parsedQuery: SearchQueryParser().parse("needle"),
            storageContentType: .text,
            sourceFilter: .all,
            timeRange: .all,
            favoritesOnly: false,
            limit: 500
        )
        let provider = SearchCandidateProvider(
            databaseURL: temporaryDatabase.url,
            searchV2Capability: .unavailable
        )

        var recalledIDs: [Int64] = []
        var cursor: SearchCandidateCursor?
        repeat {
            let page = try await provider.indexedCandidatePage(
                for: request,
                after: cursor,
                pageSize: SearchCandidatePage.minimumPageSize
            )
            recalledIDs.append(contentsOf: page.items.map(\.id))
            cursor = page.nextCursor
        } while cursor != nil

        XCTAssertEqual(Set(recalledIDs), expectedIDs)
        XCTAssertEqual(recalledIDs.count, expectedIDs.count)
    }

    func testCandidates_findsOCRTextWhileImageFilterStillIncludesDetectedJSONImage() async throws {
        let image = try repository.saveImage(
            StoredClipboardImage(fileURL: URL(fileURLWithPath: "/tmp/ocr-image.png"), thumbnailURL: URL(fileURLWithPath: "/tmp/ocr-thumb.png"), contentHash: "ocr-image", fileSize: 1, width: 1, height: 1, format: .png),
            sourceApp: nil,
            sourceBundleID: nil
        )
        try repository.saveOCRResult(id: image.id, text: "invoice {\"id\": 1}", detection: ContentDetectionResult(type: .json, confidence: 0.9, version: 1, detectedAt: Date()))
        let provider = SearchCandidateProvider(databaseURL: temporaryDatabase.url)

        let imageRequest = SearchCandidateRequest(parsedQuery: SearchQueryParser().parse("invoice type:image"), storageContentType: .image, sourceFilter: .all, timeRange: .all, favoritesOnly: false, limit: 10)
        let jsonRequest = SearchCandidateRequest(parsedQuery: SearchQueryParser().parse("type:json"), storageContentType: nil, sourceFilter: .all, timeRange: .all, favoritesOnly: false, limit: 10)

        let imageCandidates = try await provider.candidates(for: imageRequest)
        let jsonCandidates = try await provider.candidates(for: jsonRequest)

        XCTAssertEqual(imageCandidates.map(\.id), [image.id])
        XCTAssertEqual(jsonCandidates.map(\.id), [image.id])
    }

    func testCandidates_shouldRecallOldestIndexedMatchBeyondFormerFiveHundredWindow() async throws {
        let oldest = try repository.saveText(
            "complete recall oldest 0000",
            sourceApp: "Archive",
            sourceBundleID: "com.example.archive",
            capturedAt: Date(timeIntervalSince1970: 1_600_000_000)
        )
        for index in 1...600 {
            _ = try repository.saveText(
                "complete recall newer \(index)",
                sourceApp: "Archive",
                sourceBundleID: "com.example.archive",
                capturedAt: Date(timeIntervalSince1970: 1_600_000_000 + Double(index))
            )
        }
        let request = SearchCandidateRequest(
            parsedQuery: SearchQueryParser().parse("complete recall"),
            storageContentType: .text,
            sourceFilter: .all,
            timeRange: .all,
            favoritesOnly: false,
            limit: 500
        )

        let candidates = try await SearchCandidateProvider(databaseURL: temporaryDatabase.url)
            .candidates(for: request)

        XCTAssertEqual(candidates.count, 601)
        XCTAssertTrue(candidates.contains { $0.id == oldest.id })
    }

    func testCandidates_shouldIntersectIndexedRecallWithEveryStructuredFilterIncludingTag() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let detection = ContentDetectionResult(type: .json, confidence: 0.9, version: 1, detectedAt: now)
        let target = try repository.saveText(
            "indexed intersection needle target",
            sourceApp: "Terminal",
            sourceBundleID: "com.apple.Terminal",
            detection: detection,
            capturedAt: now.addingTimeInterval(-2 * 86_400)
        )
        try repository.setFavorite(true, id: target.id)
        let wrongApp = try repository.saveText(
            "indexed intersection needle wrong app",
            sourceApp: "Notes",
            sourceBundleID: "com.apple.Notes",
            detection: detection,
            capturedAt: now.addingTimeInterval(-2 * 86_400)
        )
        try repository.setFavorite(true, id: wrongApp.id)
        let tagRepository = HistoryTagRepository(database: temporaryDatabase.connection)
        let tag = try tagRepository.createOrReuseTag(named: "Work")
        try tagRepository.attachTag(id: tag.id, toHistoryID: target.id)
        try tagRepository.attachTag(id: tag.id, toHistoryID: wrongApp.id)
        let request = SearchCandidateRequest(
            parsedQuery: SearchQueryParser(now: { now }).parse(
                "indexed intersection needle type:json app:Terminal fav:true after:30d before:1d tag:Work"
            ),
            storageContentType: .text,
            sourceFilter: HistoryQuery.SourceFilter(appName: "Terminal", bundleID: "com.apple.Terminal"),
            timeRange: .all,
            favoritesOnly: true,
            limit: 500
        )

        let candidates = try await SearchCandidateProvider(databaseURL: temporaryDatabase.url)
            .candidates(for: request)

        XCTAssertEqual(candidates.map(\.id), [target.id])
    }

    func testPhasedProvider_shouldUseIndexedAndCompatibilityRecallPaths() async throws {
        let exact = try repository.saveText("phased recall", sourceApp: nil, sourceBundleID: nil)
        let second = try repository.saveText("phased recall second", sourceApp: nil, sourceBundleID: nil)
        let request = SearchCandidateRequest(
            parsedQuery: SearchQueryParser().parse("phased recall"),
            storageContentType: .text,
            sourceFilter: .all,
            timeRange: .all,
            favoritesOnly: false,
            limit: 500
        )
        let provider: any SearchRecallCandidateProviding = SearchCandidateProvider(
            databaseURL: temporaryDatabase.url
        )

        let indexed = try await provider.indexedCandidates(for: request)
        let compatibility = try await provider.compatibilityCandidates(for: request, limit: 1)

        XCTAssertEqual(Set(indexed.map(\.id)), Set([exact.id, second.id]))
        XCTAssertEqual(compatibility.map(\.id), [second.id])
    }

    func testCompatibilityCandidates_shouldClampLimitToOneThroughFiveHundred() async throws {
        for index in 0..<501 {
            _ = try repository.saveText(
                "compatibility clamp \(index)",
                sourceApp: nil,
                sourceBundleID: nil,
                capturedAt: Date(timeIntervalSince1970: Double(index))
            )
        }
        let request = SearchCandidateRequest(
            parsedQuery: SearchQueryParser().parse("compatibility clamp"),
            storageContentType: .text,
            sourceFilter: .all,
            timeRange: .all,
            favoritesOnly: false,
            limit: 1
        )
        let provider: any SearchRecallCandidateProviding = SearchCandidateProvider(
            databaseURL: temporaryDatabase.url
        )

        let minimum = try await provider.compatibilityCandidates(for: request, limit: 0)
        let maximum = try await provider.compatibilityCandidates(for: request, limit: 10_000)

        XCTAssertEqual(minimum.count, 1)
        XCTAssertEqual(maximum.count, 500)
    }

    func testCoordinatorWithRealProvider_shouldUseSwiftMatcherForCompatibilityRecallWithinLatestFiveHundred() async throws {
        let baseDate = Date(timeIntervalSince1970: 1_600_000_000)
        let decomposedTarget = try repository.saveText(
            "Cafe\u{0301}",
            sourceApp: nil,
            sourceBundleID: nil,
            capturedAt: baseDate
        )
        let fullwidthTarget = try repository.saveText(
            "Alpha",
            sourceApp: nil,
            sourceBundleID: nil,
            capturedAt: baseDate.addingTimeInterval(1)
        )
        let fuzzyTarget = try repository.saveText(
            "archve",
            sourceApp: nil,
            sourceBundleID: nil,
            capturedAt: baseDate.addingTimeInterval(2)
        )
        for index in 0..<497 {
            _ = try repository.saveText(
                "unrelated compatibility row \(index)",
                sourceApp: nil,
                sourceBundleID: nil,
                capturedAt: baseDate.addingTimeInterval(Double(index + 3))
            )
        }
        let coordinator = SearchCoordinator(
            recallProvider: SearchCandidateProvider(databaseURL: temporaryDatabase.url),
            sleeper: ImmediateProviderTestSleeper()
        )

        let composedResponse = await coordinator.search(
            input: "Caf\u{00E9}",
            loadedItems: [],
            filters: SearchUIFilters()
        )
        let fullwidthResponse = await coordinator.search(
            input: "\u{FF21}lpha",
            loadedItems: [],
            filters: SearchUIFilters()
        )
        let fuzzyResponse = await coordinator.search(
            input: "archive",
            loadedItems: [],
            filters: SearchUIFilters()
        )

        XCTAssertNil(composedResponse.errorDescription)
        XCTAssertNil(fullwidthResponse.errorDescription)
        XCTAssertNil(fuzzyResponse.errorDescription)
        XCTAssertEqual(composedResponse.results.map(\.item.id), [decomposedTarget.id])
        XCTAssertEqual(fullwidthResponse.results.map(\.item.id), [fullwidthTarget.id])
        XCTAssertEqual(fuzzyResponse.results.map(\.item.id), [fuzzyTarget.id])
    }

    func testCoordinatorWithRealIndexedProvider_shouldNotANDShortFallbackTermIntoMATCH() async throws {
        let target = try repository.saveText(
            "archive xy",
            sourceApp: nil,
            sourceBundleID: nil
        )
        let provider = RealIndexedOnlyRecallProvider(databaseURL: temporaryDatabase.url)
        let coordinator = SearchCoordinator(
            recallProvider: provider,
            sleeper: ImmediateProviderTestSleeper()
        )

        let response = await coordinator.search(
            input: "archive xy",
            loadedItems: [],
            filters: SearchUIFilters()
        )

        XCTAssertNil(response.errorDescription)
        XCTAssertEqual(response.results.map(\.item.id), [target.id])
    }

    func testCoordinatorWithRealProvider_shouldUseOnlySafeIndexedTermBeyondCompatibilityWindow() async throws {
        let cafeTarget = try repository.saveText(
            "Café archive oldest",
            sourceApp: nil,
            sourceBundleID: nil,
            capturedAt: Date(timeIntervalSince1970: 1_600_000_000)
        )
        let fullwidthTarget = try repository.saveText(
            "Ａlpha archive oldest",
            sourceApp: nil,
            sourceBundleID: nil,
            capturedAt: Date(timeIntervalSince1970: 1_600_000_001)
        )
        for index in 1...500 {
            _ = try repository.saveText(
                "Café archive newer \(index)",
                sourceApp: nil,
                sourceBundleID: nil,
                capturedAt: Date(timeIntervalSince1970: 1_600_001_000 + Double(index))
            )
            _ = try repository.saveText(
                "Ａlpha archive newer \(index)",
                sourceApp: nil,
                sourceBundleID: nil,
                capturedAt: Date(timeIntervalSince1970: 1_600_002_000 + Double(index))
            )
        }
        let provider = RecordingRealRecallProvider(databaseURL: temporaryDatabase.url)
        let coordinator = SearchCoordinator(
            recallProvider: provider,
            sleeper: ImmediateProviderTestSleeper()
        )

        let cafeResponse = await coordinator.search(
            input: "Café archive",
            loadedItems: [],
            filters: SearchUIFilters()
        )
        let fullwidthResponse = await coordinator.search(
            input: "Ａlpha archive",
            loadedItems: [],
            filters: SearchUIFilters()
        )
        let cafeIndexedTerms = await provider.indexedTerms(for: "Café archive")
        let fullwidthIndexedTerms = await provider.indexedTerms(for: "Ａlpha archive")

        XCTAssertEqual(cafeIndexedTerms, ["archive"])
        XCTAssertEqual(fullwidthIndexedTerms, ["archive"])
        XCTAssertTrue(cafeResponse.results.contains { $0.item.id == cafeTarget.id })
        XCTAssertTrue(fullwidthResponse.results.contains { $0.item.id == fullwidthTarget.id })
    }
}

private actor RealIndexedOnlyRecallProvider: SearchRecallCandidateProviding {
    private let provider: SearchCandidateProvider

    init(databaseURL: URL) {
        provider = SearchCandidateProvider(databaseURL: databaseURL)
    }

    func indexedCandidates(for request: SearchCandidateRequest) async throws -> [ClipboardHistoryItem] {
        try await provider.indexedCandidates(for: request)
    }

    func compatibilityCandidates(
        for request: SearchCandidateRequest,
        limit: Int
    ) async throws -> [ClipboardHistoryItem] {
        []
    }
}

private actor RecordingRealRecallProvider: SearchRecallCandidateProviding {
    private let provider: SearchCandidateProvider
    private var termsByRawInput: [String: [String]] = [:]

    init(databaseURL: URL) {
        provider = SearchCandidateProvider(databaseURL: databaseURL)
    }

    func indexedCandidates(for request: SearchCandidateRequest) async throws -> [ClipboardHistoryItem] {
        termsByRawInput[request.parsedQuery.rawInput] = request.parsedQuery.terms
        return try await provider.indexedCandidates(for: request)
    }

    func compatibilityCandidates(
        for request: SearchCandidateRequest,
        limit: Int
    ) async throws -> [ClipboardHistoryItem] {
        try await provider.compatibilityCandidates(for: request, limit: limit)
    }

    func indexedTerms(for rawInput: String) -> [String]? {
        termsByRawInput[rawInput]
    }
}

private struct ImmediateProviderTestSleeper: SearchSleeping {
    func sleep(for delay: TimeInterval) async throws {}
}
