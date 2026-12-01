import XCTest

@testable import MacPasteHistory

@MainActor
final class SmartCollectionExecutionViewModelTests: XCTestCase {
    private var temporary: TemporaryDatabase!
    private var historyRepository: ClipboardHistoryRepository!
    private var collectionRepository: SmartCollectionRepository!
    private var coordinator: RecordingSmartCollectionSearchCoordinator!
    private var viewModel: ClipboardHistoryViewModel!

    override func setUpWithError() throws {
        try super.setUpWithError()
        temporary = try TemporaryDatabase()
        try MigrationManager(database: temporary.connection).migrate()
        historyRepository = ClipboardHistoryRepository(database: temporary.connection)
        collectionRepository = SmartCollectionRepository(database: temporary.connection)
        coordinator = RecordingSmartCollectionSearchCoordinator()
        viewModel = makeViewModel(searchCoordinator: coordinator)
    }

    override func tearDownWithError() throws {
        viewModel = nil
        coordinator = nil
        collectionRepository = nil
        historyRepository = nil
        temporary?.remove()
        temporary = nil
        try super.tearDownWithError()
    }

    func testCreateAndEditCollection_shouldRejectParserIssuesBeforeRepositoryMutation() throws {
        XCTAssertFalse(viewModel.createSmartCollection(name: "Broken", query: "app:\"unterminated"))
        XCTAssertTrue(viewModel.smartCollections.isEmpty)
        XCTAssertNotNil(viewModel.smartCollectionErrorMessage)
        XCTAssertTrue(try collectionRepository.fetchCollections().isEmpty)

        XCTAssertTrue(viewModel.createSmartCollection(name: "Work", query: "tag:Work"))
        let saved = try XCTUnwrap(try collectionRepository.fetchCollections().first)
        XCTAssertEqual(saved.query, "tag:Work")

        XCTAssertFalse(viewModel.editSmartCollection(id: saved.id, name: "Work", query: "before:not-a-date"))
        let unchanged = try XCTUnwrap(try collectionRepository.fetchCollection(id: saved.id))
        XCTAssertEqual(unchanged.query, "tag:Work")
        XCTAssertEqual(viewModel.smartCollections.map(\.id), [saved.id])
    }

    func testCollectionNavigationReorderAndDelete_shouldUsePersistedContiguousOrderWithoutMutatingHistory() throws {
        let first = try collectionRepository.create(name: "First", query: "type:text")
        let second = try collectionRepository.create(name: "Second", query: "fav:true")
        let third = try collectionRepository.create(name: "Third", query: "tag:Work")
        let history = try historyRepository.saveText("history payload", sourceApp: "Editor", sourceBundleID: nil)

        viewModel.loadSmartCollections()
        XCTAssertEqual(viewModel.smartCollections.map(\.id), [first.id, second.id, third.id])

        XCTAssertTrue(viewModel.reorderSmartCollections(ids: [third.id, first.id, second.id]))
        XCTAssertEqual(viewModel.smartCollections.map(\.id), [third.id, first.id, second.id])
        XCTAssertEqual(viewModel.smartCollections.map(\.sortOrder), [0, 1, 2])
        XCTAssertEqual(try collectionRepository.fetchCollections().map(\.id), [third.id, first.id, second.id])

        XCTAssertTrue(viewModel.deleteSmartCollection(id: first.id))
        XCTAssertEqual(viewModel.smartCollections.map(\.id), [third.id, second.id])
        XCTAssertEqual(viewModel.smartCollections.map(\.sortOrder), [0, 1])
        XCTAssertEqual(try historyRepository.historyItem(id: history.id)?.textContent, "history payload")
    }

    func testOpenAndRefreshCollection_shouldExecuteOriginalQueryThroughSameSearchCoordinator() async throws {
        let collection = try collectionRepository.create(name: "Tagged Work", query: "tag:Work")
        let firstResult = item(id: 10, text: "first dynamic result")
        let refreshedResult = item(id: 11, text: "refreshed dynamic result")
        await coordinator.setFullResults([firstResult], for: collection.query)

        viewModel.loadSmartCollections()
        viewModel.openSmartCollection(id: collection.id)
        await waitUntil { self.viewModel.items.map(\.id) == [firstResult.id] }

        let firstImmediateInputs = await coordinator.immediateInputs()
        let firstFullInputs = await coordinator.fullInputs()
        XCTAssertEqual(firstImmediateInputs, [collection.query])
        XCTAssertEqual(firstFullInputs, [collection.query])

        await coordinator.setFullResults([refreshedResult], for: collection.query)
        viewModel.refreshActiveSmartCollection()
        await waitUntil { self.viewModel.items.map(\.id) == [refreshedResult.id] }

        let refreshedImmediateInputs = await coordinator.immediateInputs()
        let refreshedFullInputs = await coordinator.fullInputs()
        XCTAssertEqual(refreshedImmediateInputs, [collection.query, collection.query])
        XCTAssertEqual(refreshedFullInputs, [collection.query, collection.query])
    }

    func testInvalidPersistedCollectionStates_shouldFailClosedWithoutHistoryLeak() async {
        let valid = smartCollection(id: 1, name: "Valid", query: "type:text")
        let malformed = smartCollection(id: 2, name: "Malformed", query: "tag:")
        let future = smartCollection(id: 3, name: "Future", query: "type:text", queryVersion: 2)
        await coordinator.setFullResults([item(id: 20, text: "valid")], for: valid.query)
        await coordinator.setError("Provider unavailable", for: valid.query)

        let leaked = try? historyRepository.saveText(
            "previous unfiltered history",
            sourceApp: "Editor",
            sourceBundleID: nil
        )
        viewModel.loadHistory()
        XCTAssertEqual(viewModel.items.map(\.id), leaked.map { [$0.id] } ?? [])

        viewModel.openSmartCollection(malformed)
        await Task.yield()
        XCTAssertTrue(viewModel.items.isEmpty)
        XCTAssertNotNil(viewModel.smartCollectionErrorMessage)
        let inputsAfterMalformed = await coordinator.fullInputs()
        XCTAssertTrue(inputsAfterMalformed.isEmpty)

        viewModel.openSmartCollection(future)
        await Task.yield()
        XCTAssertTrue(viewModel.items.isEmpty)
        XCTAssertNotNil(viewModel.smartCollectionErrorMessage)
        let inputsAfterFuture = await coordinator.fullInputs()
        XCTAssertTrue(inputsAfterFuture.isEmpty)

        viewModel.openSmartCollection(valid)
        await waitUntil { self.viewModel.smartCollectionErrorMessage == "Provider unavailable" }
        XCTAssertTrue(viewModel.items.isEmpty)
    }

    func testCollectionResults_shouldReflectNewAndDeletedHistoryOnEachDynamicRefresh() async throws {
        let collection = try collectionRepository.create(name: "Text", query: "type:text")
        let matching = try historyRepository.saveText("matching one", sourceApp: "Editor", sourceBundleID: nil)
        let provider = SearchCandidateProvider(databaseURL: temporary.url)
        viewModel = makeViewModel(searchCoordinator: SearchCoordinator(provider: provider))

        viewModel.openSmartCollection(id: collection.id)
        await waitUntil { self.viewModel.items.map(\.id) == [matching.id] }

        let newer = try historyRepository.saveText("matching two", sourceApp: "Editor", sourceBundleID: nil)
        viewModel.refreshActiveSmartCollection()
        await waitUntil { self.viewModel.items.map(\.id) == [newer.id, matching.id] }

        try historyRepository.deleteItem(id: newer.id)
        viewModel.refreshActiveSmartCollection()
        await waitUntil { self.viewModel.items.map(\.id) == [matching.id] }
    }

    func testTagMutation_whenCollectionIsActive_shouldReexecuteCollectionQuery() async throws {
        let collection = try collectionRepository.create(name: "Work", query: "tag:Work")
        let before = item(id: 31, text: "before tag mutation")
        let after = item(id: 31, text: "after tag mutation")
        await coordinator.setFullResults([before], for: collection.query)
        viewModel.openSmartCollection(id: collection.id)
        await waitUntil { self.viewModel.items.map(\.id) == [before.id] }
        await coordinator.setFullResults([], for: collection.query)

        viewModel.applyTagMutation(affectedHistoryItems: [after], revision: 1)

        await waitUntil { self.viewModel.items.isEmpty }
        let inputs = await coordinator.fullInputs()
        XCTAssertEqual(inputs, [collection.query, collection.query])
    }

    private func makeViewModel(searchCoordinator: any SearchCoordinating) -> ClipboardHistoryViewModel {
        ClipboardHistoryViewModel(
            repository: historyRepository,
            writer: ClipboardWriter(restorationState: ClipboardRestorationState()),
            pageSize: 10,
            searchCoordinator: searchCoordinator,
            smartCollectionRepository: collectionRepository
        )
    }

    private func smartCollection(
        id: Int64,
        name: String,
        query: String,
        queryVersion: Int = SmartCollection.supportedQueryVersion
    ) -> SmartCollection {
        let date = Date(timeIntervalSince1970: 1_786_492_800)
        return SmartCollection(
            id: id,
            name: name,
            normalizedNameKey: name.lowercased(),
            query: query,
            queryVersion: queryVersion,
            sortOrder: Int(id - 1),
            createdAt: date,
            updatedAt: date
        )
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
            contentHash: "smart-collection-\(id)",
            textLength: text.count,
            fileSize: nil,
            imageWidth: nil,
            imageHeight: nil,
            imageFormat: nil,
            isFavorite: false,
            isSensitive: false,
            createdAt: Date(),
            updatedAt: Date(),
            searchableText: text
        )
    }

    private func waitUntil(
        attempts: Int = 1_000,
        _ condition: @escaping @MainActor () -> Bool
    ) async {
        for _ in 0..<attempts {
            if condition() {
                return
            }
            await Task.yield()
        }
        XCTFail("Condition did not become true")
    }
}

private actor RecordingSmartCollectionSearchCoordinator: SearchCoordinating {
    private var immediateInputLog: [String] = []
    private var fullInputLog: [String] = []
    private var fullResultsByInput: [String: [ClipboardHistoryItem]] = [:]
    private var errorByInput: [String: String] = [:]

    func setFullResults(_ items: [ClipboardHistoryItem], for input: String) {
        fullResultsByInput[input] = items
        errorByInput[input] = nil
    }

    func setError(_ error: String, for input: String) {
        errorByInput[input] = error
        fullResultsByInput[input] = []
    }

    func immediateInputs() -> [String] {
        immediateInputLog
    }

    func fullInputs() -> [String] {
        fullInputLog
    }

    func immediateResults(
        input: String,
        loadedItems: [ClipboardHistoryItem],
        filters: SearchUIFilters
    ) async -> SearchResponse {
        immediateInputLog.append(input)
        return response(input: input, items: [], errorDescription: nil)
    }

    func search(
        input: String,
        loadedItems: [ClipboardHistoryItem],
        filters: SearchUIFilters
    ) async -> SearchResponse {
        fullInputLog.append(input)
        return response(
            input: input,
            items: fullResultsByInput[input] ?? [],
            errorDescription: errorByInput[input]
        )
    }

    func cancelCurrentSearch() async {}

    private func response(
        input: String,
        items: [ClipboardHistoryItem],
        errorDescription: String?
    ) -> SearchResponse {
        SearchResponse(
            parsedQuery: SearchQueryParser().parse(input),
            results: items.map { RankedSearchResult(item: $0, score: 1, matchedTerms: []) },
            isCurrent: true,
            errorDescription: errorDescription
        )
    }
}
