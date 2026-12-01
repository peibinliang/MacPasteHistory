import XCTest

@testable import MacPasteHistory

final class SearchCandidatePagingTests: XCTestCase {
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

    func testIndexedCandidatePages_shouldReturnAllTwelveHundredRowsExactlyOnceUsingCompositeKeyset() async throws {
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
        var expectedItems: [ClipboardHistoryItem] = []
        for index in 0..<1_200 {
            expectedItems.append(try repository.saveText(
                "paged common literal \(index)",
                sourceApp: "PagingFixture",
                sourceBundleID: "com.example.paging",
                capturedAt: baseDate.addingTimeInterval(Double(index / 40))
            ))
        }
        let request = candidateRequest(query: "paged common literal")
        let provider = SearchCandidateProvider(databaseURL: temporaryDatabase.url)

        let pages = try await collectPages(provider: provider, request: request, pageSize: 100)
        let actualItems = pages.flatMap(\.items)
        let expectedIDs = expectedItems.sorted(by: newestFirst).map(\.id)

        XCTAssertEqual(pages.count, 12)
        XCTAssertTrue(pages.allSatisfy { $0.items.count <= 100 })
        XCTAssertEqual(actualItems.map(\.id), expectedIDs)
        XCTAssertEqual(Set(actualItems.map(\.id)).count, 1_200)
        XCTAssertNil(pages.last?.nextCursor)
    }

    func testIndexedCandidatePages_whenLegacy19CharTimestampRowsSpanPageBoundary_shouldAdvanceWithoutDuplicates() async throws {
        for index in 0..<120 {
            let text = "legacy nineteen literal \(index)"
            try temporaryDatabase.connection.execute(
                """
                INSERT INTO clipboard_history (
                    content_type, text_content, content_hash, text_length,
                    searchable_text, first_captured_at, last_captured_at, capture_count
                ) VALUES (
                    'text', '\(text)', 'legacy-19-hash-\(index)', \(text.count),
                    '\(text)', '2026-08-12 12:00:00', '2026-08-12 12:00:00', 1
                );
                """
            )
        }
        let request = candidateRequest(query: "legacy nineteen literal")
        let provider = SearchCandidateProvider(databaseURL: temporaryDatabase.url)

        var pages: [SearchCandidatePage] = []
        var cursor: SearchCandidateCursor?
        for _ in 0..<5 {
            let page = try await provider.indexedCandidatePage(for: request, after: cursor, pageSize: 100)
            pages.append(page)
            cursor = page.nextCursor
            if cursor == nil {
                break
            }
        }

        XCTAssertNil(cursor, "Keyset cursor failed to terminate across 19-char legacy timestamps")
        XCTAssertEqual(pages.map(\.items.count), [100, 20])
        XCTAssertEqual(Set(pages.flatMap(\.items).map(\.id)).count, 120)
    }

    func testIndexedCandidatePages_shouldApplyTagFilterBeforePageLimit() async throws {
        let baseDate = Date(timeIntervalSince1970: 1_710_000_000)
        let tagRepository = HistoryTagRepository(database: temporaryDatabase.connection)
        let workTag = try tagRepository.createOrReuseTag(named: "Work")
        var taggedIDs: Set<Int64> = []
        for index in 0..<300 {
            let item = try repository.saveText(
                "tagged paging literal \(index)",
                sourceApp: "PagingFixture",
                sourceBundleID: "com.example.paging",
                capturedAt: baseDate.addingTimeInterval(Double(index))
            )
            if index < 150 {
                try tagRepository.attachTag(id: workTag.id, toHistoryID: item.id)
                taggedIDs.insert(item.id)
            }
        }
        let request = candidateRequest(query: "tagged paging literal tag:Work")
        let provider = SearchCandidateProvider(databaseURL: temporaryDatabase.url)

        let pages = try await collectPages(provider: provider, request: request, pageSize: 100)
        let actualIDs = pages.flatMap(\.items).map(\.id)

        XCTAssertEqual(pages.map(\.items.count), [100, 50])
        XCTAssertEqual(Set(actualIDs), taggedIDs)
        XCTAssertEqual(actualIDs.count, taggedIDs.count)
        XCTAssertTrue(pages.flatMap(\.items).allSatisfy { item in
            item.tags.contains { $0.normalizedKey == "work" }
        })
    }

    func testCoordinator_shouldStopBeforeNextIndexedPageWhenCancelledBetweenBatches() async {
        let provider = ControlledPagingRecallProvider()
        let coordinator = SearchCoordinator(
            recallProvider: provider,
            sleeper: ImmediatePagingTestSleeper()
        )
        let searchTask = Task {
            await coordinator.search(
                input: "cancel paging",
                loadedItems: [],
                filters: SearchUIFilters()
            )
        }
        let didRequestFirstPage = await provider.waitForPageRequest(query: "cancel paging", count: 1)
        XCTAssertTrue(didRequestFirstPage)
        guard didRequestFirstPage else {
            _ = await searchTask.value
            return
        }

        await coordinator.cancelCurrentSearch()
        await provider.resumeBlockedPage(
            query: "cancel paging",
            page: SearchCandidatePage(
                items: [item(id: 1, text: "cancel paging")],
                nextCursor: SearchCandidateCursor(
                    lastCapturedAt: Date(timeIntervalSince1970: 1_700_000_000),
                    id: 1
                )
            )
        )
        let response = await searchTask.value
        let pageRequestCount = await provider.pageRequestCount(query: "cancel paging")

        XCTAssertFalse(response.isCurrent)
        XCTAssertTrue(response.results.isEmpty)
        XCTAssertEqual(pageRequestCount, 1)
    }

    func testCoordinator_shouldUseBoundedMaximumPageSizeForDefaultIndexedRecall() async {
        let provider = ControlledPagingRecallProvider()
        let coordinator = SearchCoordinator(
            recallProvider: provider,
            sleeper: ImmediatePagingTestSleeper()
        )

        let response = await coordinator.search(
            input: "bounded paging",
            loadedItems: [],
            filters: SearchUIFilters()
        )
        let requestedPageSizes = await provider.requestedPageSizes(query: "bounded paging")

        XCTAssertTrue(response.isCurrent)
        XCTAssertEqual(requestedPageSizes, [SearchCandidatePage.maximumPageSize])
    }

    func testCoordinator_shouldPublishLatestGenerationWhenOlderPagedDependencyIgnoresCancellation() async {
        let provider = ControlledPagingRecallProvider()
        let coordinator = SearchCoordinator(
            recallProvider: provider,
            sleeper: ImmediatePagingTestSleeper()
        )
        let olderTask = Task {
            await coordinator.search(input: "older paging", loadedItems: [], filters: SearchUIFilters())
        }
        let didRequestOlderPage = await provider.waitForPageRequest(query: "older paging", count: 1)
        XCTAssertTrue(didRequestOlderPage)
        guard didRequestOlderPage else {
            _ = await olderTask.value
            return
        }

        let latestResponse = await coordinator.search(
            input: "latest paging",
            loadedItems: [],
            filters: SearchUIFilters()
        )
        await provider.resumeBlockedPage(
            query: "older paging",
            page: SearchCandidatePage(
                items: [item(id: 1, text: "older paging")],
                nextCursor: SearchCandidateCursor(
                    lastCapturedAt: Date(timeIntervalSince1970: 1_700_000_000),
                    id: 1
                )
            )
        )
        let staleResponse = await olderTask.value
        let olderPageRequestCount = await provider.pageRequestCount(query: "older paging")

        XCTAssertTrue(latestResponse.isCurrent)
        XCTAssertEqual(latestResponse.results.map(\.item.id), [2])
        XCTAssertFalse(staleResponse.isCurrent)
        XCTAssertTrue(staleResponse.results.isEmpty)
        XCTAssertEqual(olderPageRequestCount, 1)
    }

    private func candidateRequest(query: String) -> SearchCandidateRequest {
        SearchCandidateRequest(
            parsedQuery: SearchQueryParser().parse(query),
            storageContentType: .text,
            sourceFilter: .all,
            timeRange: .all,
            favoritesOnly: false,
            limit: 500
        )
    }

    private func collectPages(
        provider: SearchCandidateProvider,
        request: SearchCandidateRequest,
        pageSize: Int
    ) async throws -> [SearchCandidatePage] {
        var pages: [SearchCandidatePage] = []
        var cursor: SearchCandidateCursor?
        repeat {
            let page = try await provider.indexedCandidatePage(
                for: request,
                after: cursor,
                pageSize: pageSize
            )
            pages.append(page)
            cursor = page.nextCursor
        } while cursor != nil
        return pages
    }

    private func newestFirst(_ lhs: ClipboardHistoryItem, _ rhs: ClipboardHistoryItem) -> Bool {
        if lhs.displayDate != rhs.displayDate {
            return lhs.displayDate > rhs.displayDate
        }
        return lhs.id > rhs.id
    }

    private func item(id: Int64, text: String) -> ClipboardHistoryItem {
        ClipboardHistoryItem(
            id: id,
            contentType: .text,
            textContent: text,
            filePath: nil,
            thumbnailPath: nil,
            sourceApp: nil,
            sourceBundleID: nil,
            contentHash: "paging-\(id)",
            textLength: text.count,
            fileSize: nil,
            imageWidth: nil,
            imageHeight: nil,
            imageFormat: nil,
            isFavorite: false,
            isSensitive: false,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000),
            searchableText: text
        )
    }
}

private enum PagingTestError: Error {
    case legacyIndexedPathUsed
}

private actor ControlledPagingRecallProvider: SearchRecallCandidateProviding {
    private var requestCounts: [String: Int] = [:]
    private var pageSizes: [String: [Int]] = [:]
    private var blockedContinuations: [String: CheckedContinuation<SearchCandidatePage, Error>] = [:]

    func indexedCandidates(for request: SearchCandidateRequest) async throws -> [ClipboardHistoryItem] {
        throw PagingTestError.legacyIndexedPathUsed
    }

    func indexedCandidatePage(
        for request: SearchCandidateRequest,
        after cursor: SearchCandidateCursor?,
        pageSize: Int
    ) async throws -> SearchCandidatePage {
        let query = request.parsedQuery.rawInput
        requestCounts[query, default: 0] += 1
        pageSizes[query, default: []].append(pageSize)
        if query == "latest paging" {
            return SearchCandidatePage(items: [pagingItem(id: 2, text: query)], nextCursor: nil)
        }
        if query == "bounded paging" {
            return SearchCandidatePage(items: [], nextCursor: nil)
        }
        return try await withCheckedThrowingContinuation { continuation in
            blockedContinuations[query] = continuation
        }
    }

    func compatibilityCandidates(
        for request: SearchCandidateRequest,
        limit: Int
    ) async throws -> [ClipboardHistoryItem] {
        []
    }

    func waitForPageRequest(query: String, count: Int) async -> Bool {
        for _ in 0..<10_000 {
            if requestCounts[query, default: 0] >= count { return true }
            await Task.yield()
        }
        return false
    }

    func resumeBlockedPage(query: String, page: SearchCandidatePage) {
        blockedContinuations.removeValue(forKey: query)?.resume(returning: page)
    }

    func pageRequestCount(query: String) -> Int {
        requestCounts[query, default: 0]
    }

    func requestedPageSizes(query: String) -> [Int] {
        pageSizes[query, default: []]
    }

    private func pagingItem(id: Int64, text: String) -> ClipboardHistoryItem {
        ClipboardHistoryItem(
            id: id,
            contentType: .text,
            textContent: text,
            filePath: nil,
            thumbnailPath: nil,
            sourceApp: nil,
            sourceBundleID: nil,
            contentHash: "controlled-paging-\(id)",
            textLength: text.count,
            fileSize: nil,
            imageWidth: nil,
            imageHeight: nil,
            imageFormat: nil,
            isFavorite: false,
            isSensitive: false,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000),
            searchableText: text
        )
    }
}

private struct ImmediatePagingTestSleeper: SearchSleeping {
    func sleep(for delay: TimeInterval) async throws {}
}
