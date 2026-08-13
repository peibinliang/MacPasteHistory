import XCTest

@testable import MacPasteHistory

final class TagSearchParityMatrixTests: XCTestCase {
    private var temporary: TemporaryDatabase!
    private var historyRepository: ClipboardHistoryRepository!
    private var tagRepository: HistoryTagRepository!

    override func setUpWithError() throws {
        try super.setUpWithError()
        temporary = try TemporaryDatabase()
        try MigrationManager(database: temporary.connection).migrate()
        historyRepository = ClipboardHistoryRepository(database: temporary.connection)
        tagRepository = HistoryTagRepository(database: temporary.connection)
    }

    override func tearDownWithError() throws {
        tagRepository = nil
        historyRepository = nil
        temporary?.remove()
        temporary = nil
        try super.tearDownWithError()
    }

    func testSharedMatrix_shouldKeepParserImmediateAndPagedDatabaseTagSemanticsIdentical() async throws {
        let fixture = try makeFixture()
        let parser = SearchQueryParser()
        let coordinator = SearchCoordinator(
            provider: SearchCandidateProvider(databaseURL: temporary.url),
            sleeper: ImmediateTagParitySleeper()
        )
        let provider = SearchCandidateProvider(databaseURL: temporary.url)

        let cases = [
            TagParityCase(
                name: "Unicode-equivalent repeated tags deduplicate and retain AND semantics",
                query: "tag:Cafe\u{301} tag:ＣＡＦÉ tag:工作",
                expectedTagKeys: ["café", "工作"],
                expectedIssueKinds: [],
                expectedIDs: [fixture.primaryID]
            ),
            TagParityCase(
                name: "quoted Unicode tag combines with keyword and structured filters",
                query: #"needle tag:"繁體 Team" app:VisualStudio type:json fav:true"#,
                expectedTagKeys: ["繁體 team"],
                expectedIssueKinds: [],
                expectedIDs: [fixture.primaryID]
            ),
            TagParityCase(
                name: "malformed tag alone fails closed",
                query: #"tag:"unterminated"#,
                expectedTagKeys: [],
                expectedIssueKinds: [.unterminatedQuote],
                expectedIDs: []
            ),
            TagParityCase(
                name: "malformed tag preserves a valid keyword instead of broadening",
                query: #"secondary tag:"unterminated"#,
                expectedTagKeys: [],
                expectedIssueKinds: [.unterminatedQuote],
                expectedIDs: [fixture.secondaryID]
            )
        ]

        for fixtureCase in cases {
            let parsed = parser.parse(fixtureCase.query)
            XCTAssertEqual(parsed.tags.map(\.normalizedKey), fixtureCase.expectedTagKeys, fixtureCase.name)
            XCTAssertEqual(parsed.issues.map(\.kind), fixtureCase.expectedIssueKinds, fixtureCase.name)

            let immediate = await coordinator.immediateResults(
                input: fixtureCase.query,
                loadedItems: fixture.loadedItems,
                currentTagRevision: tagRepository.currentTagRevision,
                filters: SearchUIFilters()
            )
            let databaseIDs = try await collectPagedCandidateIDs(
                provider: provider,
                parsedQuery: parsed,
                pageSize: 1
            )

            XCTAssertEqual(Set(immediate.results.map(\.item.id)), Set(fixtureCase.expectedIDs), fixtureCase.name)
            XCTAssertEqual(Set(databaseIDs), Set(fixtureCase.expectedIDs), fixtureCase.name)
            XCTAssertEqual(Set(databaseIDs), Set(immediate.results.map(\.item.id)), fixtureCase.name)
        }
    }

    private func makeFixture() throws -> TagParityFixture {
        let primary = try historyRepository.saveText(
            "needle primary payload",
            sourceApp: "VisualStudio",
            sourceBundleID: "com.example.visualstudio"
        )
        try historyRepository.updateDetectedType(
            id: primary.id,
            result: ContentDetectionResult(type: .json, confidence: 0.95, version: 1, detectedAt: Date())
        )
        try historyRepository.setFavorite(true, id: primary.id)

        let secondary = try historyRepository.saveText(
            "secondary payload",
            sourceApp: "Notes",
            sourceBundleID: "com.apple.Notes"
        )
        let singleTagOnly = try historyRepository.saveText(
            "single tag only payload",
            sourceApp: "VisualStudio",
            sourceBundleID: "com.example.visualstudio"
        )
        let unrelated = try historyRepository.saveText(
            "unrelated payload",
            sourceApp: "Terminal",
            sourceBundleID: "com.apple.Terminal"
        )

        let cafe = try tagRepository.createOrReuseTag(named: "Café")
        let work = try tagRepository.createOrReuseTag(named: "工作")
        let traditionalTeam = try tagRepository.createOrReuseTag(named: "繁體 Team")
        for tag in [cafe, work, traditionalTeam] {
            try tagRepository.attachTag(id: tag.id, toHistoryID: primary.id)
        }
        try tagRepository.attachTag(id: cafe.id, toHistoryID: secondary.id)
        try tagRepository.attachTag(id: work.id, toHistoryID: singleTagOnly.id)

        let loadedItems = try historyRepository.fetchHistory(query: HistoryQuery(limit: 50))
        XCTAssertEqual(Set(loadedItems.map(\.id)), Set([primary.id, secondary.id, singleTagOnly.id, unrelated.id]))
        XCTAssertTrue(loadedItems.allSatisfy { $0.tagRevision == tagRepository.currentTagRevision })
        return TagParityFixture(
            primaryID: primary.id,
            secondaryID: secondary.id,
            loadedItems: loadedItems
        )
    }

    private func collectPagedCandidateIDs(
        provider: SearchCandidateProvider,
        parsedQuery: ParsedSearchQuery,
        pageSize: Int
    ) async throws -> [Int64] {
        let merged = SearchFilterMerger().merge(parsedQuery: parsedQuery, controls: SearchUIFilters())
        let request = SearchCandidateRequest(
            parsedQuery: parsedQuery,
            storageContentType: merged.storageContentType,
            sourceFilter: merged.sourceFilter,
            timeRange: merged.timeRange,
            favoritesOnly: merged.favoritesOnly,
            limit: 500
        )
        var ids: [Int64] = []
        var cursor: SearchCandidateCursor?
        repeat {
            let page = try await provider.indexedCandidatePage(
                for: request,
                after: cursor,
                pageSize: pageSize
            )
            ids.append(contentsOf: page.items.map(\.id))
            cursor = page.nextCursor
        } while cursor != nil
        return ids
    }
}

private struct TagParityCase {
    let name: String
    let query: String
    let expectedTagKeys: [String]
    let expectedIssueKinds: [SearchParseIssue.Kind]
    let expectedIDs: [Int64]
}

private struct TagParityFixture {
    let primaryID: Int64
    let secondaryID: Int64
    let loadedItems: [ClipboardHistoryItem]
}

private struct ImmediateTagParitySleeper: SearchSleeping {
    func sleep(for delay: TimeInterval) async throws {}
}
