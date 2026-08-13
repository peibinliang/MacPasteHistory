import XCTest

@testable import MacPasteHistory

final class SearchV2CancellationTests: XCTestCase {
    func testIndexedPhase_shouldUseOnlyAnalyzerIndexedTermsAndPreserveStructuredFilters() async throws {
        let provider = ControlledPhasedRecallProvider()
        let sleeper = ControlledV2SearchSleeper()
        let coordinator = SearchCoordinator(recallProvider: provider, sleeper: sleeper)
        let input = "archive xy type:json app:Terminal fav:true after:30d before:1d tag:Work"
        let task = Task {
            await coordinator.search(input: input, loadedItems: [], filters: SearchUIFilters())
        }
        await sleeper.waitForSleepCount(1)
        await sleeper.resumeNext()
        await provider.waitForIndexed(query: input)
        let capturedIndexedRequest = await provider.indexedRequest(query: input)
        let indexedRequest = try XCTUnwrap(capturedIndexedRequest)
        await provider.resumeIndexed(query: input, items: [])
        await provider.waitForCompatibility(query: input)
        let capturedCompatibilityRequest = await provider.compatibilityRequest(query: input)
        let compatibilityRequest = try XCTUnwrap(capturedCompatibilityRequest)
        await provider.resumeCompatibility(query: input, items: [item(id: 1, text: "archve xy")])
        let response = await task.value

        XCTAssertEqual(indexedRequest.parsedQuery.terms, ["archive"])
        XCTAssertEqual(indexedRequest.parsedQuery.type, .json)
        XCTAssertEqual(indexedRequest.parsedQuery.app, "Terminal")
        XCTAssertEqual(indexedRequest.parsedQuery.favorite, true)
        XCTAssertEqual(indexedRequest.parsedQuery.tags.map(\.normalizedKey), ["work"])
        XCTAssertNotNil(indexedRequest.parsedQuery.after)
        XCTAssertNotNil(indexedRequest.parsedQuery.before)
        XCTAssertEqual(indexedRequest.sourceFilter.appName, "Terminal")
        XCTAssertTrue(indexedRequest.favoritesOnly)
        XCTAssertTrue(compatibilityRequest.parsedQuery.terms.isEmpty)
        XCTAssertEqual(compatibilityRequest.parsedQuery.rawInput, indexedRequest.parsedQuery.rawInput)
        XCTAssertEqual(compatibilityRequest.parsedQuery.tokens, indexedRequest.parsedQuery.tokens)
        XCTAssertEqual(compatibilityRequest.parsedQuery.app, indexedRequest.parsedQuery.app)
        XCTAssertEqual(compatibilityRequest.parsedQuery.type, indexedRequest.parsedQuery.type)
        XCTAssertEqual(compatibilityRequest.parsedQuery.favorite, indexedRequest.parsedQuery.favorite)
        XCTAssertEqual(compatibilityRequest.parsedQuery.after, indexedRequest.parsedQuery.after)
        XCTAssertEqual(compatibilityRequest.parsedQuery.before, indexedRequest.parsedQuery.before)
        XCTAssertEqual(compatibilityRequest.parsedQuery.tags, indexedRequest.parsedQuery.tags)
        XCTAssertEqual(compatibilityRequest.sourceFilter, indexedRequest.sourceFilter)
        XCTAssertEqual(response.results.map(\.item.id), [1])
        XCTAssertEqual(response.results.first?.matchedTerms, ["archive", "xy"])
    }

    func testIndexedPhase_shouldUseAnalyzerNormalizationForNormalizationSensitiveTerms() async throws {
        let provider = ControlledPhasedRecallProvider()
        let sleeper = ControlledV2SearchSleeper()
        let coordinator = SearchCoordinator(recallProvider: provider, sleeper: sleeper)
        let input = "Ａrchive xy tag:ＣＡＦÉ"
        let expectedTerms = FTSQueryAnalyzer().analyze(
            terms: SearchQueryParser().parse(input).terms
        ).indexedTerms
        let task = Task {
            await coordinator.search(input: input, loadedItems: [], filters: SearchUIFilters())
        }
        await sleeper.waitForSleepCount(1)
        await sleeper.resumeNext()
        await provider.waitForIndexed(query: input)
        let capturedIndexedRequest = await provider.indexedRequest(query: input)
        let indexedRequest = try XCTUnwrap(capturedIndexedRequest)
        await provider.resumeIndexed(query: input, items: [])
        await provider.waitForCompatibility(query: input)
        await provider.resumeCompatibility(query: input, items: [])
        _ = await task.value

        XCTAssertEqual(indexedRequest.parsedQuery.terms, expectedTerms)
        XCTAssertEqual(indexedRequest.parsedQuery.tags.map(\.normalizedKey), ["café"])
        XCTAssertNotEqual(indexedRequest.parsedQuery.terms, SearchQueryParser().parse(input).terms)
    }

    func testCoordinator_shouldUnionDedupeAndRankAcrossIndexedAndFallbackPhases() async {
        let provider = ControlledPhasedRecallProvider()
        let sleeper = ControlledV2SearchSleeper()
        let coordinator = SearchCoordinator(recallProvider: provider, sleeper: sleeper)
        let task = Task {
            await coordinator.search(input: "alpha", loadedItems: [], filters: SearchUIFilters())
        }
        await sleeper.waitForSleepCount(1)
        await sleeper.resumeNext()
        await provider.waitForIndexed(query: "alpha")
        await provider.resumeIndexed(
            query: "alpha",
            items: [item(id: 2, text: "alphabet"), item(id: 1, text: "alpha")]
        )
        await provider.waitForCompatibility(query: "alpha")
        let limit = await provider.compatibilityLimit(query: "alpha")
        await provider.resumeCompatibility(
            query: "alpha",
            items: [item(id: 1, text: "alpha"), item(id: 3, text: "alphi")]
        )

        let response = await task.value

        XCTAssertTrue(response.isCurrent)
        XCTAssertEqual(response.results.map(\.item.id), [1, 2, 3])
        XCTAssertEqual(response.results.filter { $0.item.id == 1 }.count, 1)
        XCTAssertEqual(limit, SearchRecallPlanner.maximumCompatibilityLimit)
    }

    func testCancelAfterIndexedStarts_shouldPreventFallbackAndStalePublication() async {
        let provider = ControlledPhasedRecallProvider()
        let sleeper = ControlledV2SearchSleeper()
        let coordinator = SearchCoordinator(recallProvider: provider, sleeper: sleeper)
        let task = Task {
            await coordinator.search(input: "alphabet", loadedItems: [], filters: SearchUIFilters())
        }
        await sleeper.waitForSleepCount(1)
        await sleeper.resumeNext()
        await provider.waitForIndexed(query: "alphabet")

        await coordinator.cancelCurrentSearch()
        await provider.resumeIndexed(query: "alphabet", items: [item(id: 1, text: "alphabet")])
        let response = await task.value
        let fallbackRequestCount = await provider.compatibilityRequestCount(query: "alphabet")

        XCTAssertFalse(response.isCurrent)
        XCTAssertTrue(response.results.isEmpty)
        XCTAssertEqual(fallbackRequestCount, 0)
    }

    func testLatestGeneration_shouldWinWhenOlderIndexedDependencyIgnoresCancellation() async {
        let provider = ControlledPhasedRecallProvider()
        let sleeper = ControlledV2SearchSleeper()
        let coordinator = SearchCoordinator(recallProvider: provider, sleeper: sleeper)

        let older = Task {
            await coordinator.search(input: "alpha", loadedItems: [], filters: SearchUIFilters())
        }
        await sleeper.waitForSleepCount(1)
        await sleeper.resumeNext()
        await provider.waitForIndexed(query: "alpha")

        let latest = Task {
            await coordinator.search(input: "bravo", loadedItems: [], filters: SearchUIFilters())
        }
        await sleeper.waitForSleepCount(1)
        await sleeper.resumeNext()
        await provider.waitForIndexed(query: "bravo")
        await provider.resumeIndexed(query: "bravo", items: [item(id: 2, text: "bravo")])
        await provider.waitForCompatibility(query: "bravo")
        await provider.resumeCompatibility(query: "bravo", items: [])
        let newestResponse = await latest.value

        await provider.resumeIndexed(query: "alpha", items: [item(id: 1, text: "alpha")])
        let staleResponse = await older.value
        let staleFallbackRequestCount = await provider.compatibilityRequestCount(query: "alpha")

        XCTAssertTrue(newestResponse.isCurrent)
        XCTAssertEqual(newestResponse.results.map(\.item.id), [2])
        XCTAssertFalse(staleResponse.isCurrent)
        XCTAssertTrue(staleResponse.results.isEmpty)
        XCTAssertEqual(staleFallbackRequestCount, 0)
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
            contentHash: "v2-cancel-\(id)",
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

private actor ControlledPhasedRecallProvider: SearchRecallCandidateProviding {
    private var indexedContinuations: [String: CheckedContinuation<[ClipboardHistoryItem], Error>] = [:]
    private var indexedRequests: [String: SearchCandidateRequest] = [:]
    private var compatibilityContinuations: [String: CheckedContinuation<[ClipboardHistoryItem], Error>] = [:]
    private var compatibilityRequests: [String: SearchCandidateRequest] = [:]
    private var compatibilityLimits: [String: Int] = [:]
    private var compatibilityCounts: [String: Int] = [:]

    func indexedCandidates(for request: SearchCandidateRequest) async throws -> [ClipboardHistoryItem] {
        indexedRequests[request.parsedQuery.rawInput] = request
        return try await withCheckedThrowingContinuation { continuation in
            indexedContinuations[request.parsedQuery.rawInput] = continuation
        }
    }

    func compatibilityCandidates(
        for request: SearchCandidateRequest,
        limit: Int
    ) async throws -> [ClipboardHistoryItem] {
        let query = request.parsedQuery.rawInput
        compatibilityRequests[query] = request
        compatibilityLimits[query] = limit
        compatibilityCounts[query, default: 0] += 1
        return try await withCheckedThrowingContinuation { continuation in
            compatibilityContinuations[query] = continuation
        }
    }

    func waitForIndexed(query: String) async {
        while indexedContinuations[query] == nil { await Task.yield() }
    }

    func waitForCompatibility(query: String) async {
        while compatibilityContinuations[query] == nil { await Task.yield() }
    }

    func resumeIndexed(query: String, items: [ClipboardHistoryItem]) {
        indexedContinuations.removeValue(forKey: query)?.resume(returning: items)
    }

    func resumeCompatibility(query: String, items: [ClipboardHistoryItem]) {
        compatibilityContinuations.removeValue(forKey: query)?.resume(returning: items)
    }

    func compatibilityLimit(query: String) -> Int? {
        compatibilityLimits[query]
    }

    func compatibilityRequest(query: String) -> SearchCandidateRequest? {
        compatibilityRequests[query]
    }

    func indexedRequest(query: String) -> SearchCandidateRequest? {
        indexedRequests[query]
    }

    func compatibilityRequestCount(query: String) -> Int {
        compatibilityCounts[query, default: 0]
    }
}

private actor ControlledV2SearchSleeper: SearchSleeping {
    private var continuations: [CheckedContinuation<Void, Never>] = []

    func sleep(for delay: TimeInterval) async {
        await withCheckedContinuation { continuation in
            continuations.append(continuation)
        }
    }

    func waitForSleepCount(_ expectedCount: Int) async {
        while continuations.count < expectedCount { await Task.yield() }
    }

    func resumeNext() {
        guard continuations.isEmpty == false else { return }
        continuations.removeFirst().resume()
    }
}
