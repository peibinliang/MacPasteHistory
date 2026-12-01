import XCTest

@testable import MacPasteHistory

final class SearchCoordinatorTests: XCTestCase {
    func testSearchErrorDescriptions_shouldBeStableSafeConstants() {
        let descriptions: [(SearchError, String)] = [
            (.invalidQuery, "Invalid search query."),
            (.databasePrepare, "Search database preparation failed."),
            (.databaseBind, "Search database binding failed."),
            (.databaseExecution, "Search index execution failed."),
            (.cancelled, "Search was cancelled."),
            (.unknown, "Search is temporarily unavailable.")
        ]

        for (error, expectedDescription) in descriptions {
            XCTAssertEqual(error.errorDescription, expectedDescription)
        }
    }

    func testSearchFailures_shouldMapToSafeCategoriesWithoutLeakingSearchData() async {
        let secretQuery = "query-secret MATCH payload-secret tag:secret-tag"
        let failures: [(DatabaseError, SearchError, String)] = [
            (
                .prepareFailed("prepare payload-secret MATCH \(secretQuery)"),
                .databasePrepare,
                "Search database preparation failed."
            ),
            (
                .bindFailed("bind payload-secret secret-tag \(secretQuery)"),
                .databaseBind,
                "Search database binding failed."
            ),
            (
                .stepFailed("fts execution payload-secret MATCH \(secretQuery)"),
                .databaseExecution,
                "Search index execution failed."
            )
        ]

        for (injectedError, expectedCategory, expectedDescription) in failures {
            let logger = RecordingSearchErrorLogger()
            let coordinator = SearchCoordinator(
                provider: ThrowingSearchCandidateProvider(error: injectedError),
                sleeper: ImmediateSearchErrorSleeper(),
                errorLogger: logger
            )

            let response = await coordinator.search(
                input: secretQuery,
                loadedItems: [],
                filters: SearchUIFilters()
            )
            let entries = await logger.entries()

            XCTAssertTrue(response.results.isEmpty)
            XCTAssertEqual(response.errorDescription, expectedDescription)
            XCTAssertEqual(entries.map(\.category), [expectedCategory])
            XCTAssertEqual(entries.map(\.candidateCount), [0])
            assertSearchDiagnosticsDoNotContainSecrets(
                response: response,
                logEntries: entries,
                secrets: [secretQuery, "MATCH", "payload-secret", "secret-tag"]
            )
        }
    }

    func testParserFailure_shouldMapToInvalidQueryWithoutCallingProviderOrLeakingInput() async {
        let secretQuery = "parser-secret MATCH payload-secret tag:secret-tag"
        let provider = CountingSearchCandidateProvider()
        let logger = RecordingSearchErrorLogger()
        let coordinator = SearchCoordinator(
            provider: provider,
            parser: ThrowingSearchQueryParser(message: secretQuery),
            sleeper: ImmediateSearchErrorSleeper(),
            errorLogger: logger
        )

        let response = await coordinator.search(
            input: secretQuery,
            loadedItems: [],
            filters: SearchUIFilters()
        )
        let entries = await logger.entries()
        let providerRequestCount = await provider.requestCount()

        XCTAssertTrue(response.results.isEmpty)
        XCTAssertEqual(response.errorDescription, "Invalid search query.")
        XCTAssertEqual(providerRequestCount, 0)
        XCTAssertEqual(entries.map(\.category), [.invalidQuery])
        XCTAssertEqual(entries.map(\.candidateCount), [0])
        assertSearchDiagnosticsDoNotContainSecrets(
            response: response,
            logEntries: entries,
            secrets: [secretQuery, "MATCH", "payload-secret", "secret-tag"]
        )
    }

    func testUnknownProviderFailure_shouldUseSafeUnknownCategoryAndDescription() async {
        let secretQuery = "unknown-secret MATCH payload-secret tag:secret-tag"
        let logger = RecordingSearchErrorLogger()
        let coordinator = SearchCoordinator(
            provider: ThrowingSearchCandidateProvider(error: InjectedSearchFailure(message: secretQuery)),
            sleeper: ImmediateSearchErrorSleeper(),
            errorLogger: logger
        )

        let response = await coordinator.search(
            input: secretQuery,
            loadedItems: [],
            filters: SearchUIFilters()
        )
        let entries = await logger.entries()

        XCTAssertEqual(response.errorDescription, "Search is temporarily unavailable.")
        XCTAssertEqual(entries.map(\.category), [.unknown])
        assertSearchDiagnosticsDoNotContainSecrets(
            response: response,
            logEntries: entries,
            secrets: [secretQuery, "MATCH", "payload-secret", "secret-tag"]
        )
    }

    func testProviderCancellation_shouldReturnSafeCancelledErrorAndLogCategory() async {
        let logger = RecordingSearchErrorLogger()
        let coordinator = SearchCoordinator(
            provider: ThrowingSearchCandidateProvider(error: CancellationError()),
            sleeper: ImmediateSearchErrorSleeper(),
            errorLogger: logger
        )

        let response = await coordinator.search(
            input: "cancelled provider query",
            loadedItems: [],
            filters: SearchUIFilters()
        )
        let entries = await logger.entries()

        XCTAssertTrue(response.isCurrent)
        XCTAssertTrue(response.results.isEmpty)
        XCTAssertEqual(response.errorDescription, "Search was cancelled.")
        XCTAssertEqual(entries.map(\.category), [.cancelled])
        XCTAssertEqual(entries.map(\.candidateCount), [0])
    }

    func testProviderFailure_whenSearchIsCancelledWhileErrorLoggerSuspends_shouldReturnStaleResponse() async {
        let logger = BlockingSearchErrorLogger()
        let coordinator = SearchCoordinator(
            provider: ThrowingSearchCandidateProvider(error: InjectedSearchFailure(message: "failure")),
            sleeper: ImmediateSearchErrorSleeper(),
            errorLogger: logger
        )
        let task = Task {
            await coordinator.search(input: "stale failure", loadedItems: [], filters: SearchUIFilters())
        }
        await logger.waitUntilLogging()

        await coordinator.cancelCurrentSearch()
        await logger.resume()
        let response = await task.value

        XCTAssertFalse(response.isCurrent)
        XCTAssertTrue(response.results.isEmpty)
        XCTAssertNil(response.errorDescription)
        let entries = await logger.entries()
        XCTAssertEqual(entries.map(\.category), [.unknown])
    }

    func testParserFailure_whenSearchIsCancelledWhileErrorLoggerSuspends_shouldReturnStaleResponse() async {
        let logger = BlockingSearchErrorLogger()
        let coordinator = SearchCoordinator(
            provider: CountingSearchCandidateProvider(),
            parser: ThrowingSearchQueryParser(message: "invalid"),
            sleeper: ImmediateSearchErrorSleeper(),
            errorLogger: logger
        )
        let task = Task {
            await coordinator.search(input: "stale parser", loadedItems: [], filters: SearchUIFilters())
        }
        await logger.waitUntilLogging()

        await coordinator.cancelCurrentSearch()
        await logger.resume()
        let response = await task.value

        XCTAssertFalse(response.isCurrent)
        XCTAssertTrue(response.results.isEmpty)
        XCTAssertEqual(response.parsedQuery.rawInput, "")
        XCTAssertNil(response.errorDescription)
        let entries = await logger.entries()
        XCTAssertEqual(entries.map(\.category), [.invalidQuery])
    }

    func testSearchSources_shouldNotPropagateRawErrorsOrLogSensitiveSearchValues() throws {
        let testFileURL = URL(fileURLWithPath: #filePath)
        let repositoryURL = testFileURL.deletingLastPathComponent().deletingLastPathComponent()
        let sourceURLs = [
            repositoryURL.appendingPathComponent("MacPasteHistory/Search/SearchCoordinator.swift"),
            repositoryURL.appendingPathComponent("MacPasteHistory/Search/SearchCandidateProvider.swift")
        ]
        let sensitiveLoggingPattern = try NSRegularExpression(
            pattern: #"logger\.(?:info|warning|error)\([\s\S]{0,240}\\\((?:input|query|matchExpression|payload|tag|error\.localizedDescription)"#,
            options: [.caseInsensitive]
        )

        for sourceURL in sourceURLs {
            let source = try String(contentsOf: sourceURL, encoding: .utf8)
            let fullRange = NSRange(source.startIndex..., in: source)

            XCTAssertFalse(
                source.contains("errorDescription: error.localizedDescription"),
                "Search responses must expose a safe SearchError description, not the underlying failure"
            )
            XCTAssertNil(
                sensitiveLoggingPattern.firstMatch(in: source, range: fullRange),
                "Search logging may include only a category and numeric counts"
            )
        }
    }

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

    func testImmediateResults_shouldApplySelectedTimeRangeWhenQueryHasNoExplicitDates() async {
        let coordinator = SearchCoordinator(provider: CountingSearchCandidateProvider())
        let recent = item(id: 1, text: "recent", createdAt: Date())
        let old = item(
            id: 2,
            text: "old",
            createdAt: Calendar.current.date(byAdding: .day, value: -40, to: Date()) ?? .distantPast
        )

        let response = await coordinator.immediateResults(
            input: "",
            loadedItems: [recent, old],
            filters: SearchUIFilters(selectedTimeRange: .last30Days)
        )

        XCTAssertEqual(response.results.map(\.item.id), [recent.id])
    }

    func testImmediateResults_shouldApplyExplicitAfterAndBeforeDatesInsteadOfSelectedTimeRange() async {
        let coordinator = SearchCoordinator(provider: CountingSearchCandidateProvider())
        let beforeWindow = item(id: 1, text: "before", createdAt: date("1990-01-01"))
        let insideWindow = item(id: 2, text: "inside", createdAt: date("2010-01-01"))
        let afterWindow = item(id: 3, text: "after", createdAt: date("2030-01-01"))

        let response = await coordinator.immediateResults(
            input: "after:2000-01-01 before:2020-01-01",
            loadedItems: [beforeWindow, insideWindow, afterWindow],
            filters: SearchUIFilters(selectedTimeRange: .today)
        )

        XCTAssertEqual(response.results.map(\.item.id), [insideWindow.id])
    }

    private func item(
        id: Int64,
        text: String,
        sourceApp: String? = nil,
        isFavorite: Bool = false,
        tags: [HistoryTag] = [],
        createdAt: Date = Date()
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
            createdAt: createdAt,
            updatedAt: createdAt,
            searchableText: text,
            tags: tags
        )
    }

    private func date(_ value: String) -> Date {
        ISO8601DateFormatter().date(from: "\(value)T00:00:00Z") ?? .distantPast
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

    private func assertSearchDiagnosticsDoNotContainSecrets(
        response: SearchResponse,
        logEntries: [RecordedSearchError],
        secrets: [String],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let externallyVisibleDiagnostics = [
            response.errorDescription ?? "",
            String(reflecting: logEntries)
        ].joined(separator: " ")

        for secret in secrets {
            XCTAssertFalse(
                externallyVisibleDiagnostics.localizedCaseInsensitiveContains(secret),
                "Search diagnostics leaked sensitive search data",
                file: file,
                line: line
            )
        }
    }
}

private struct InjectedSearchFailure: LocalizedError, Sendable {
    let message: String

    var errorDescription: String? { message }
}

private struct ThrowingSearchQueryParser: SearchQueryParsing {
    let message: String

    func parse(_ input: String) throws -> ParsedSearchQuery {
        throw InjectedSearchFailure(message: message)
    }
}

private actor CountingSearchCandidateProvider: SearchCandidateProviding {
    private var count = 0

    func candidates(for request: SearchCandidateRequest) async throws -> [ClipboardHistoryItem] {
        count += 1
        return []
    }

    func requestCount() -> Int { count }
}

private struct ThrowingSearchCandidateProvider: SearchCandidateProviding {
    let error: any Error & Sendable

    func candidates(for request: SearchCandidateRequest) async throws -> [ClipboardHistoryItem] {
        throw error
    }
}

private struct ImmediateSearchErrorSleeper: SearchSleeping {
    func sleep(for delay: TimeInterval) async throws {}
}

private struct RecordedSearchError: Sendable {
    let category: SearchError
    let candidateCount: Int
}

private actor RecordingSearchErrorLogger: SearchErrorLogging {
    private var recordedEntries: [RecordedSearchError] = []

    func log(category: SearchError, candidateCount: Int) async {
        recordedEntries.append(RecordedSearchError(category: category, candidateCount: candidateCount))
    }

    func entries() -> [RecordedSearchError] { recordedEntries }
}

private actor BlockingSearchErrorLogger: SearchErrorLogging {
    private var recordedEntries: [RecordedSearchError] = []
    private var continuation: CheckedContinuation<Void, Never>?

    func log(category: SearchError, candidateCount: Int) async {
        recordedEntries.append(RecordedSearchError(category: category, candidateCount: candidateCount))
        await withCheckedContinuation { continuation in
            self.continuation = continuation
        }
    }

    func waitUntilLogging() async {
        while recordedEntries.isEmpty {
            await Task.yield()
        }
    }

    func resume() {
        continuation?.resume()
        continuation = nil
    }

    func entries() -> [RecordedSearchError] { recordedEntries }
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
