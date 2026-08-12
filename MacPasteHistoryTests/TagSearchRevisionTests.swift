import XCTest

@testable import MacPasteHistory

@MainActor
final class TagSearchRevisionTests: XCTestCase {
    func testImmediateTagResults_whenLoadedRevisionIsStale_shouldSuppressSpeculativeRows() async {
        let coordinator = SearchCoordinator(provider: NeverCalledTagCandidateProvider())
        let stale = item(id: 1, text: "stale", tag: "Work", revision: 4)

        let response = await coordinator.immediateResults(
            input: "tag:work",
            loadedItems: [stale],
            currentTagRevision: 5,
            filters: SearchUIFilters()
        )

        XCTAssertTrue(response.isCurrent)
        XCTAssertTrue(response.results.isEmpty)
    }

    func testImmediateTagResults_whenSnapshotIsCurrent_shouldUseNormalizedTagMembership() async {
        let coordinator = SearchCoordinator(provider: NeverCalledTagCandidateProvider())
        let matching = item(id: 1, text: "matching", tag: "ＣＡＦÉ", revision: 7)
        let other = item(id: 2, text: "other", tag: "Personal", revision: 7)

        let response = await coordinator.immediateResults(
            input: "tag:Cafe\u{301}",
            loadedItems: [matching, other],
            currentTagRevision: 7,
            filters: SearchUIFilters()
        )

        XCTAssertEqual(response.results.map(\.item.id), [matching.id])
    }

    func testTagMutation_withActiveQuery_shouldReplaceAffectedSnapshotAndReexecuteQuery() async throws {
        let coordinator = RecordingTagSearchCoordinator()
        let repository = try makeRepository()
        let viewModel = ClipboardHistoryViewModel(
            repository: repository,
            writer: ClipboardWriter(restorationState: ClipboardRestorationState()),
            searchCoordinator: coordinator
        )
        let before = item(id: 10, text: "active query", tag: "Old", revision: 1)
        let after = item(id: 10, text: "active query", tag: "Work", revision: 2)
        await coordinator.setResults([before])

        viewModel.updateSearchText("tag:work")
        await coordinator.waitForSearchCount(1)
        await coordinator.setResults([after])

        viewModel.applyTagMutation(affectedHistoryItems: [after], revision: 2)
        await coordinator.waitForSearchCount(2)

        let recordedInputs = await coordinator.inputs()
        XCTAssertEqual(recordedInputs, ["tag:work", "tag:work"])
        XCTAssertEqual(viewModel.items.first?.tags.map(\.normalizedKey), ["work"])
        XCTAssertEqual(viewModel.items.first?.tagRevision, 2)
    }

    func testOverlappingMutationReexecution_whenOlderResponseFinishesLast_shouldKeepLatestGeneration() async throws {
        let coordinator = ControlledTagMutationSearchCoordinator()
        let repository = try makeRepository()
        let viewModel = ClipboardHistoryViewModel(
            repository: repository,
            writer: ClipboardWriter(restorationState: ClipboardRestorationState()),
            searchCoordinator: coordinator
        )
        let initial = item(id: 20, text: "overlap", tag: "Initial", revision: 1)
        let older = item(id: 20, text: "overlap", tag: "Older", revision: 2)
        let latest = item(id: 20, text: "overlap", tag: "Latest", revision: 3)

        viewModel.updateSearchText("tag:latest")
        await coordinator.waitForRequestCount(1)
        viewModel.applyTagMutation(affectedHistoryItems: [older], revision: 2)
        await coordinator.waitForRequestCount(2)
        viewModel.applyTagMutation(affectedHistoryItems: [latest], revision: 3)
        await coordinator.waitForRequestCount(3)

        await coordinator.complete(request: 3, with: [latest], isCurrent: true)
        await coordinator.complete(request: 2, with: [older], isCurrent: true)
        await coordinator.complete(request: 1, with: [initial], isCurrent: true)
        for _ in 0..<20 { await Task.yield() }

        XCTAssertEqual(viewModel.items.first?.tags.map(\.normalizedKey), ["latest"])
        XCTAssertEqual(viewModel.items.first?.tagRevision, 3)
    }

    private func makeRepository() throws -> ClipboardHistoryRepository {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let database = try DatabaseConnection(databaseURL: url)
        try MigrationManager(database: database).migrate()
        return ClipboardHistoryRepository(database: database)
    }

    private func item(
        id: Int64,
        text: String,
        tag: String,
        revision: UInt64
    ) -> ClipboardHistoryItem {
        let identity = try! UnicodeIdentityNormalizer.tagName(tag)
        let historyTag = HistoryTag(
            id: id,
            name: identity.displayValue,
            normalizedKey: identity.normalizedKey,
            createdAt: Date(timeIntervalSince1970: 1),
            updatedAt: Date(timeIntervalSince1970: 1)
        )
        return ClipboardHistoryItem(
            id: id,
            contentType: .text,
            textContent: text,
            filePath: nil,
            thumbnailPath: nil,
            sourceApp: nil,
            sourceBundleID: nil,
            contentHash: "tag-revision-\(id)-\(revision)",
            textLength: text.count,
            fileSize: nil,
            imageWidth: nil,
            imageHeight: nil,
            imageFormat: nil,
            isFavorite: false,
            isSensitive: false,
            createdAt: Date(timeIntervalSince1970: 1),
            updatedAt: Date(timeIntervalSince1970: 1),
            searchableText: text,
            tags: [historyTag],
            tagRevision: revision
        )
    }
}

private actor NeverCalledTagCandidateProvider: SearchCandidateProviding {
    func candidates(for request: SearchCandidateRequest) async throws -> [ClipboardHistoryItem] {
        XCTFail("Immediate filtering must not query the database")
        return []
    }
}

private actor RecordingTagSearchCoordinator: SearchCoordinating {
    private var results: [ClipboardHistoryItem] = []
    private var recordedInputs: [String] = []

    func setResults(_ results: [ClipboardHistoryItem]) {
        self.results = results
    }

    func immediateResults(input: String, loadedItems: [ClipboardHistoryItem], filters: SearchUIFilters) -> SearchResponse {
        response(input: input)
    }

    func search(input: String, loadedItems: [ClipboardHistoryItem], filters: SearchUIFilters) -> SearchResponse {
        recordedInputs.append(input)
        return response(input: input)
    }

    func cancelCurrentSearch() {}

    func waitForSearchCount(_ count: Int) async {
        while recordedInputs.count < count { await Task.yield() }
    }

    func inputs() -> [String] {
        recordedInputs
    }

    private func response(input: String) -> SearchResponse {
        SearchResponse(
            parsedQuery: SearchQueryParser().parse(input),
            results: results.map { RankedSearchResult(item: $0, score: 1, matchedTerms: []) },
            isCurrent: true,
            errorDescription: nil
        )
    }
}

private actor ControlledTagMutationSearchCoordinator: SearchCoordinating {
    private struct Pending {
        let input: String
        let continuation: CheckedContinuation<SearchResponse, Never>
    }

    private var nextRequest = 0
    private var pending: [Int: Pending] = [:]

    func immediateResults(input: String, loadedItems: [ClipboardHistoryItem], filters: SearchUIFilters) -> SearchResponse {
        SearchResponse(
            parsedQuery: SearchQueryParser().parse(input),
            results: [],
            isCurrent: true,
            errorDescription: nil
        )
    }

    func search(input: String, loadedItems: [ClipboardHistoryItem], filters: SearchUIFilters) async -> SearchResponse {
        nextRequest += 1
        let request = nextRequest
        return await withCheckedContinuation { continuation in
            pending[request] = Pending(input: input, continuation: continuation)
        }
    }

    func cancelCurrentSearch() {}

    func waitForRequestCount(_ count: Int) async {
        while nextRequest < count { await Task.yield() }
    }

    func complete(request: Int, with items: [ClipboardHistoryItem], isCurrent: Bool) {
        guard let pending = pending.removeValue(forKey: request) else { return }
        pending.continuation.resume(returning: SearchResponse(
            parsedQuery: SearchQueryParser().parse(pending.input),
            results: items.map { RankedSearchResult(item: $0, score: 1, matchedTerms: []) },
            isCurrent: isCurrent,
            errorDescription: nil
        ))
    }
}
