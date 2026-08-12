import XCTest

@testable import MacPasteHistory

final class SearchCoordinatorTests: XCTestCase {
    func testImmediateResults_appliesExistingRibbonFiltersWithoutAwaitingCandidateProvider() async {
        let provider = ControlledCandidateProvider()
        let coordinator = SearchCoordinator(provider: provider)
        let terminal = item(id: 1, text: "needle terminal", sourceApp: "Terminal", isFavorite: true)
        let notes = item(id: 2, text: "needle notes", sourceApp: "Notes", isFavorite: false)
        let filters = SearchUIFilters(
            selectedSourceOption: HistorySourceOption(appName: "Terminal", bundleID: nil),
            isFavoritesOnly: true
        )

        let response = await coordinator.immediateResults(
            input: "needle",
            loadedItems: [terminal, notes],
            filters: filters
        )
        let requestCount = await provider.requestCount()

        XCTAssertTrue(response.isCurrent)
        XCTAssertEqual(response.results.map(\.id), [terminal.id])
        XCTAssertEqual(requestCount, 0)
    }

    func testSearch_returnsOnlyNewestGenerationAsCurrentWhenOlderQueryFinishesLast() async throws {
        let provider = ControlledCandidateProvider()
        let sleeper = ControlledSearchSleeper()
        let coordinator = SearchCoordinator(provider: provider, sleeper: sleeper)
        let filters = SearchUIFilters()

        let first = Task { await coordinator.search(input: "j", loadedItems: [], filters: filters) }
        await sleeper.waitForSleepCount(1)
        await sleeper.resumeNext()
        await provider.waitForRequestCount(1)

        let second = Task { await coordinator.search(input: "json", loadedItems: [], filters: filters) }
        await sleeper.waitForSleepCount(1)
        await sleeper.resumeNext()
        await provider.waitForRequestCount(2)

        await provider.resume(query: "json", with: [item(id: 2, text: "json document")])
        let newest = await second.value
        await provider.resume(query: "j", with: [item(id: 1, text: "java document")])
        let oldest = await first.value

        XCTAssertTrue(newest.isCurrent)
        XCTAssertEqual(newest.parsedQuery.rawInput, "json")
        XCTAssertFalse(oldest.isCurrent)
    }

    func testCancelCurrentSearch_invalidatesDebouncedRequestAndUsesInjectedDelay() async {
        let provider = ControlledCandidateProvider()
        let sleeper = ControlledSearchSleeper()
        let coordinator = SearchCoordinator(provider: provider, sleeper: sleeper)
        let task = Task { await coordinator.search(input: "cancel", loadedItems: [], filters: SearchUIFilters()) }

        await sleeper.waitForSleepCount(1)
        await coordinator.cancelCurrentSearch()
        await sleeper.resumeAll()
        let response = await task.value
        let delays = await sleeper.requestedDelays()
        let requestCount = await provider.requestCount()

        XCTAssertFalse(response.isCurrent)
        XCTAssertEqual(delays, [0.15])
        XCTAssertEqual(requestCount, 0)
    }

    func testTagFilters_useSameNormalizedDistinctANDContractForImmediateAndDatabasePaths() async throws {
        let provider = ControlledCandidateProvider()
        let sleeper = ControlledSearchSleeper()
        let coordinator = SearchCoordinator(provider: provider, sleeper: sleeper)
        let work = tag(id: 1, name: "Work", normalizedKey: "work")
        let cafe = tag(id: 2, name: "Café", normalizedKey: "café")
        let both = item(id: 1, text: "both", tags: [work, cafe])
        let onlyWork = item(id: 2, text: "only work", tags: [work])
        let input = "tag:WORK tag:Cafe\u{301} tag:ＣＡＦÉ"

        let immediate = await coordinator.immediateResults(
            input: input,
            loadedItems: [both, onlyWork],
            filters: SearchUIFilters()
        )
        let databaseTask = Task {
            await coordinator.search(input: input, loadedItems: [both, onlyWork], filters: SearchUIFilters())
        }
        await sleeper.waitForSleepCount(1)
        await sleeper.resumeNext()
        await provider.waitForRequestCount(1)
        let capturedRequest = await provider.request(for: input)
        let request = try XCTUnwrap(capturedRequest)
        await provider.resume(query: input, with: [both])
        let database = await databaseTask.value

        XCTAssertEqual(immediate.parsedQuery.tags.map(\.normalizedKey), ["work", "café"])
        XCTAssertEqual(request.parsedQuery.tags.map(\.normalizedKey), ["work", "café"])
        XCTAssertEqual(immediate.results.map(\.item.id), [both.id])
        XCTAssertEqual(database.results.map(\.item.id), immediate.results.map(\.item.id))
    }

    func testImmediateResults_invalidTagOnlyShouldFailClosedWithNoHistory() async {
        let provider = ControlledCandidateProvider()
        let coordinator = SearchCoordinator(provider: provider)

        let response = await coordinator.immediateResults(
            input: "tag:",
            loadedItems: [item(id: 1, text: "must not leak")],
            filters: SearchUIFilters()
        )

        XCTAssertTrue(response.results.isEmpty)
        XCTAssertNotNil(response.errorDescription)
        let requestCount = await provider.requestCount()
        XCTAssertEqual(requestCount, 0)
    }

    private func item(
        id: Int64,
        text: String,
        sourceApp: String? = nil,
        isFavorite: Bool = false,
        tags: [HistoryTag] = []
    ) -> ClipboardHistoryItem {
        ClipboardHistoryItem(
            id: id,
            contentType: .text,
            textContent: text,
            filePath: nil,
            thumbnailPath: nil,
            sourceApp: sourceApp,
            sourceBundleID: nil,
            contentHash: "hash-\(id)",
            textLength: text.count,
            fileSize: nil,
            imageWidth: nil,
            imageHeight: nil,
            imageFormat: nil,
            isFavorite: isFavorite,
            isSensitive: false,
            createdAt: Date(),
            updatedAt: Date(),
            searchableText: text,
            tags: tags
        )
    }

    private func tag(id: Int64, name: String, normalizedKey: String) -> HistoryTag {
        HistoryTag(
            id: id,
            name: name,
            normalizedKey: normalizedKey,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
    }
}

private actor ControlledCandidateProvider: SearchCandidateProviding {
    private var continuations: [String: CheckedContinuation<[ClipboardHistoryItem], Error>] = [:]
    private var requests: [String: SearchCandidateRequest] = [:]

    func candidates(for request: SearchCandidateRequest) async throws -> [ClipboardHistoryItem] {
        requests[request.parsedQuery.rawInput] = request
        return try await withCheckedThrowingContinuation { continuation in
            continuations[request.parsedQuery.rawInput] = continuation
        }
    }

    func waitForRequestCount(_ expectedCount: Int) async {
        while continuations.count < expectedCount {
            await Task.yield()
        }
    }

    func resume(query: String, with items: [ClipboardHistoryItem]) {
        continuations.removeValue(forKey: query)?.resume(returning: items)
    }

    func requestCount() -> Int {
        continuations.count
    }

    func request(for query: String) -> SearchCandidateRequest? {
        requests[query]
    }
}

private actor ControlledSearchSleeper: SearchSleeping {
    private var continuations: [CheckedContinuation<Void, Never>] = []
    private var delays: [TimeInterval] = []

    func sleep(for delay: TimeInterval) async {
        delays.append(delay)
        await withCheckedContinuation { continuation in
            continuations.append(continuation)
        }
    }

    func waitForSleepCount(_ expectedCount: Int) async {
        while continuations.count < expectedCount {
            await Task.yield()
        }
    }

    func resumeAll() {
        let pending = continuations
        continuations.removeAll()
        pending.forEach { $0.resume() }
    }

    func resumeNext() {
        guard continuations.isEmpty == false else { return }
        continuations.removeFirst().resume()
    }

    func requestedDelays() -> [TimeInterval] {
        delays
    }
}
