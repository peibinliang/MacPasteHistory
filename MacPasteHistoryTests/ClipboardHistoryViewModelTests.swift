import AppKit
import XCTest
@testable import MacPasteHistory

@MainActor
final class ClipboardHistoryViewModelTests: XCTestCase {

    @MainActor
    func testUpdateSearchText_shouldOfferPersistedTagSuggestions() throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        try MigrationManager(database: temporary.connection).migrate()
        let repository = ClipboardHistoryRepository(database: temporary.connection)
        let tagRepository = HistoryTagRepository(database: temporary.connection)
        _ = try tagRepository.createOrReuseTag(named: "Team Alpha")
        let viewModel = ClipboardHistoryViewModel(
            repository: repository,
            writer: ClipboardWriter(restorationState: ClipboardRestorationState()),
            tagRepository: tagRepository
        )

        viewModel.updateSearchText("tag:team")

        XCTAssertEqual(viewModel.searchSuggestions.map(\.replacement), ["tag:\"Team Alpha\""])
    }
    private var databaseURL: URL!
    private var database: DatabaseConnection!
    private var repository: ClipboardHistoryRepository!
    private var viewModel: ClipboardHistoryViewModel!
    private var pasteboard: FakePasteboard!
    private var imageRootURL: URL!
    private var imageStorageService: ImageStorageService!

    override func setUpWithError() throws {
        try super.setUpWithError()
        databaseURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("sqlite")
        database = try DatabaseConnection(databaseURL: databaseURL)
        try MigrationManager(database: database).migrate()
        repository = ClipboardHistoryRepository(database: database)
        pasteboard = FakePasteboard()
        imageRootURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        imageStorageService = ImageStorageService(
            imagesDirectory: imageRootURL.appendingPathComponent("images", isDirectory: true),
            thumbnailsDirectory: imageRootURL.appendingPathComponent("thumbnails", isDirectory: true)
        )
        let writer = ClipboardWriter(pasteboard: pasteboard, restorationState: ClipboardRestorationState())
        viewModel = ClipboardHistoryViewModel(
            repository: repository,
            writer: writer,
            imageStorageService: imageStorageService,
            pageSize: 2
        )
    }

    override func tearDownWithError() throws {
        viewModel = nil
        imageStorageService = nil
        if let imageRootURL {
            try? FileManager.default.removeItem(at: imageRootURL)
        }
        imageRootURL = nil
        pasteboard = nil
        repository = nil
        try database?.close()
        database = nil
        if let databaseURL {
            try? FileManager.default.removeItem(at: databaseURL)
        }
        databaseURL = nil
        try super.tearDownWithError()
    }

    func testLoadMore_whenMoreItemsExist_shouldAppendNextPage() throws {
        _ = try repository.saveText("first", sourceApp: nil, sourceBundleID: nil)
        Thread.sleep(forTimeInterval: 0.01)
        _ = try repository.saveText("second", sourceApp: nil, sourceBundleID: nil)
        Thread.sleep(forTimeInterval: 0.01)
        _ = try repository.saveText("third", sourceApp: nil, sourceBundleID: nil)

        viewModel.loadHistory()
        XCTAssertEqual(viewModel.items.map(\.textContent), ["third", "second"])

        viewModel.loadMoreIfNeeded(currentItem: viewModel.items.last)

        XCTAssertEqual(viewModel.items.map(\.textContent), ["third", "second", "first"])
    }

    func testLoadHistoryAsync_loadsHistoryWithoutUsingTheMainDatabaseConnection() async throws {
        _ = try repository.saveText("first", sourceApp: nil, sourceBundleID: nil)
        _ = try repository.saveText("second", sourceApp: nil, sourceBundleID: nil)

        viewModel = ClipboardHistoryViewModel(
            repository: repository,
            writer: ClipboardWriter(pasteboard: pasteboard, restorationState: ClipboardRestorationState()),
            pageSize: 2,
            historySnapshotLoader: DatabaseHistoryListSnapshotLoader(databaseURL: databaseURL)
        )
        viewModel.loadHistoryAsync()
        for _ in 0..<200 {
            if viewModel.items.count == 2 { break }
            await Task.yield()
        }

        XCTAssertEqual(viewModel.items.map(\.textContent), ["second", "first"])
    }

    func testLoadHistoryAsync_whenSuperseded_cancelsThePreviousLoader() async throws {
        let loader = CancellationObservingHistorySnapshotLoader()
        viewModel = ClipboardHistoryViewModel(
            repository: repository,
            writer: ClipboardWriter(pasteboard: pasteboard, restorationState: ClipboardRestorationState()),
            historySnapshotLoader: loader
        )

        viewModel.loadHistoryAsync()
        await loader.waitUntilFirstLoadStarts()
        viewModel.loadHistoryAsync()
        await loader.waitUntilFirstLoadIsCancelled()

        let didCancel = await loader.didObserveFirstLoadCancellation()
        XCTAssertTrue(didCancel)
    }

    func testLoadMore_withSearchCoordinatorBeforeAnySearchStillUsesRepositoryPagination() throws {
        _ = try repository.saveText("first", sourceApp: nil, sourceBundleID: nil)
        _ = try repository.saveText("second", sourceApp: nil, sourceBundleID: nil)
        _ = try repository.saveText("third", sourceApp: nil, sourceBundleID: nil)
        let writer = ClipboardWriter(pasteboard: pasteboard, restorationState: ClipboardRestorationState())
        viewModel = ClipboardHistoryViewModel(
            repository: repository,
            writer: writer,
            imageStorageService: imageStorageService,
            pageSize: 2,
            searchCoordinator: NoopSearchCoordinator()
        )

        viewModel.loadHistory()
        viewModel.loadMoreIfNeeded(currentItem: viewModel.items.last)

        XCTAssertEqual(viewModel.items.count, 3)
    }

    func testToggleFavorite_shouldRefreshFavoriteState() throws {
        let item = try repository.saveText("favorite from view model", sourceApp: nil, sourceBundleID: nil)
        viewModel.loadHistory()

        viewModel.toggleFavorite(item)

        XCTAssertEqual(viewModel.items.first?.isFavorite, true)
    }

    func testFavoritesOnlyFilter_shouldShowOnlyFavoriteItems() throws {
        let favorite = try repository.saveText("favorite", sourceApp: nil, sourceBundleID: nil)
        _ = try repository.saveText("ordinary", sourceApp: nil, sourceBundleID: nil)
        try repository.setFavorite(true, id: favorite.id)

        viewModel.isFavoritesOnly = true
        viewModel.loadHistory()

        XCTAssertEqual(viewModel.items.map(\.textContent), ["favorite"])
    }

    func testContentTypeFilter_whenImageSelected_shouldHideTextItems() throws {
        _ = try repository.saveText("text", sourceApp: nil, sourceBundleID: nil)

        viewModel.selectedContentType = .image
        viewModel.loadHistory()

        XCTAssertTrue(viewModel.items.isEmpty)
    }

    func testSourceFilter_shouldShowOnlySelectedSource() throws {
        _ = try repository.saveText("safari", sourceApp: "Safari", sourceBundleID: "com.apple.Safari")
        _ = try repository.saveText("notes", sourceApp: "Notes", sourceBundleID: "com.apple.Notes")
        viewModel.loadHistory()

        viewModel.selectedSourceOption = HistorySourceOption(appName: "Safari", bundleID: "com.apple.Safari")
        viewModel.loadHistory()

        XCTAssertEqual(viewModel.items.map(\.textContent), ["safari"])
    }

    func testLoadHistory_whenSelectedSourceWasDeleted_shouldClearInvalidSourceSelection() throws {
        let item = try repository.saveText("safari", sourceApp: "Safari", sourceBundleID: "com.apple.Safari")
        viewModel.selectedSourceOption = HistorySourceOption(appName: "Safari", bundleID: "com.apple.Safari")

        try repository.deleteItem(id: item.id)
        viewModel.loadHistory()

        XCTAssertNil(viewModel.selectedSourceOption)
    }

    func testRestore_whenItemIsImage_shouldWriteImageDataToPasteboard() throws {
        let pngData = try makePNGData()
        let item = try saveImageRecord(pngData: pngData)

        XCTAssertTrue(viewModel.restore(item))

        XCTAssertEqual(pasteboard.data(forType: .png), pngData)
    }

    func testRestore_whenTextWriteSucceeds_shouldReturnTrue() throws {
        let item = try repository.saveText("double click paste text", sourceApp: nil, sourceBundleID: nil)

        let didRestore = viewModel.restore(item)

        XCTAssertTrue(didRestore)
        XCTAssertEqual(pasteboard.string(forType: .string), "double click paste text")
        XCTAssertNil(viewModel.errorMessage)
    }

    func testRestore_whenTextWriteFails_shouldReturnFalseAndExposeError() throws {
        let item = try repository.saveText("unwritable text", sourceApp: nil, sourceBundleID: nil)
        pasteboard.shouldFailStringWrites = true

        let didRestore = viewModel.restore(item)

        XCTAssertFalse(didRestore)
        XCTAssertEqual(viewModel.errorMessage, NSLocalizedString("Failed to restore text to clipboard.", comment: ""))
    }

    func testPasteRequest_whenImageFileIsMissing_shouldPreserveImageSpecificFeedback() throws {
        let pngData = try makePNGData()
        let item = try saveImageRecord(pngData: pngData)
        try FileManager.default.removeItem(atPath: try XCTUnwrap(item.filePath))

        XCTAssertNil(viewModel.pasteRequest(for: item))
        XCTAssertEqual(viewModel.errorMessage, NSLocalizedString("Failed to restore image to clipboard.", comment: ""))
    }

    func testApplyPasteOutcome_whenImageWriteAlreadyFailed_shouldNotReplaceSpecificFeedback() throws {
        let pngData = try makePNGData()
        let item = try saveImageRecord(pngData: pngData)
        try FileManager.default.removeItem(atPath: try XCTUnwrap(item.filePath))
        XCTAssertNil(viewModel.pasteRequest(for: item))

        viewModel.applyPasteOutcome(.failed(.clipboardWrite))

        XCTAssertEqual(viewModel.errorMessage, NSLocalizedString("Failed to restore image to clipboard.", comment: ""))
    }

    func testCopyActionOutput_whenWriteSucceeds_shouldRecordReuseCopy() throws {
        let source = try repository.saveText("source", sourceApp: nil, sourceBundleID: nil)

        XCTAssertTrue(viewModel.copyActionOutput("result", sourceItem: source))

        XCTAssertEqual(try historyItem(id: source.id).reuseCopyCount, 1)
        XCTAssertEqual(try historyItem(id: source.id).pasteCount, 0)
        XCTAssertEqual(pasteboard.string(forType: .string), "result")
    }

    func testPasteActionOutput_whenDispatchSucceeds_shouldRecordPasteOnly() throws {
        let source = try repository.saveText("source", sourceApp: nil, sourceBundleID: nil)

        XCTAssertTrue(viewModel.pasteActionOutput("result", sourceItem: source, pasteCommandService: PasteCommandService(sender: TestPasteCommandSender(didDispatch: true))))

        XCTAssertEqual(try historyItem(id: source.id).reuseCopyCount, 0)
        XCTAssertEqual(try historyItem(id: source.id).pasteCount, 1)
    }

    func testPasteActionOutput_whenDispatchFails_shouldRecordManualCopyOnly() throws {
        let source = try repository.saveText("source", sourceApp: nil, sourceBundleID: nil)

        XCTAssertFalse(viewModel.pasteActionOutput("result", sourceItem: source, pasteCommandService: PasteCommandService(sender: TestPasteCommandSender(didDispatch: false))))

        XCTAssertEqual(try historyItem(id: source.id).reuseCopyCount, 1)
        XCTAssertEqual(try historyItem(id: source.id).pasteCount, 0)
        XCTAssertEqual(viewModel.errorMessage, NSLocalizedString("Paste was not sent. Press Command-V to paste manually.", comment: ""))
    }

    func testSaveDerivedActionOutput_shouldPersistMetadataWithoutUsageIncrement() throws {
        let source = try repository.saveText("source", sourceApp: nil, sourceBundleID: nil)
        let action = TextContentAction(kind: .uppercase)
        let result = try action.execute(input: source.textContent)
        var session = ActionSession(sourceItem: source)
        session.append(action: action, result: result, input: source.textContent)

        let saved = try XCTUnwrap(viewModel.saveDerivedActionOutput(from: session))

        XCTAssertEqual(saved.textContent, "SOURCE")
        XCTAssertEqual(saved.derivedFromHistoryID, source.id)
        XCTAssertEqual(saved.derivedActionID, action.id.rawValue)
        XCTAssertEqual(saved.derivedActionSummary, action.titleKey)
        XCTAssertEqual(viewModel.selectedItemID, saved.id)
        XCTAssertEqual(try historyItem(id: source.id).reuseCopyCount, 0)
        XCTAssertEqual(try historyItem(id: source.id).pasteCount, 0)
    }

    func testSaveDerivedActionOutput_afterMovingBackPersistsCurrentStepMetadata() throws {
        let source = try repository.saveText("source", sourceApp: nil, sourceBundleID: nil)
        let first = TextContentAction(kind: .uppercase)
        let second = TextContentAction(kind: .markdownCodeBlock)
        var session = ActionSession(sourceItem: source)
        session.append(action: first, result: try first.execute(input: "source"), input: "source")
        session.append(action: second, result: try second.execute(input: "SOURCE"), input: "SOURCE")
        session.moveBack()

        let saved = try XCTUnwrap(viewModel.saveDerivedActionOutput(from: session))

        XCTAssertEqual(saved.textContent, "SOURCE")
        XCTAssertEqual(saved.derivedActionID, first.id.rawValue)
        XCTAssertEqual(saved.derivedActionSummary, first.titleKey)
    }

    func testSaveDerivedActionOutput_withEmptyEditedOutputDoesNotCreateRecord() throws {
        let source = try repository.saveText("source", sourceApp: nil, sourceBundleID: nil)
        let action = TextContentAction(kind: .uppercase)
        var session = ActionSession(sourceItem: source)
        session.append(action: action, result: try action.execute(input: "source"), input: "source")
        session.updateEditedOutput(" \n\t")

        XCTAssertNil(viewModel.saveDerivedActionOutput(from: session))
        XCTAssertEqual(try repository.fetchHistory(query: HistoryQuery(contentType: .text)).map(\.id), [source.id])
    }

    func testDelete_whenItemIsImage_shouldRemoveDatabaseRecordAndImageFiles() throws {
        let item = try saveImageRecord(pngData: makePNGData())
        let filePath = try XCTUnwrap(item.filePath)
        let thumbnailPath = try XCTUnwrap(item.thumbnailPath)

        viewModel.delete(item)

        XCTAssertTrue(try repository.fetchHistory(query: HistoryQuery(contentType: .image)).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: filePath))
        XCTAssertFalse(FileManager.default.fileExists(atPath: thumbnailPath))
    }

    func testDelete_whenItemIsText_shouldRefreshVisibleList() throws {
        let item = try repository.saveText("delete me", sourceApp: nil, sourceBundleID: nil)
        _ = try repository.saveText("keep me", sourceApp: nil, sourceBundleID: nil)
        viewModel.loadHistory()

        viewModel.delete(item)

        XCTAssertEqual(viewModel.items.map(\.textContent), ["keep me"])
    }

    func testClearTextHistory_shouldRemoveTextAndKeepImage() throws {
        _ = try repository.saveText("clear me", sourceApp: nil, sourceBundleID: nil)
        let image = try saveImageRecord(pngData: makePNGData())
        viewModel.loadHistory()

        viewModel.clearTextHistory()

        XCTAssertEqual(viewModel.items.map(\.id), [image.id])
    }

    func testSetPanelVisible_whenHidden_shouldSuppressBackgroundReloadUntilVisibleAndTrimToFirstPage() async throws {
        let baseDate = Date(timeIntervalSince1970: 1_800_000_000)
        _ = try repository.saveText("first", sourceApp: nil, sourceBundleID: nil, capturedAt: baseDate)
        _ = try repository.saveText("second", sourceApp: nil, sourceBundleID: nil, capturedAt: baseDate.addingTimeInterval(1))
        _ = try repository.saveText("third", sourceApp: nil, sourceBundleID: nil, capturedAt: baseDate.addingTimeInterval(2))

        viewModel.loadHistory()
        viewModel.loadMoreIfNeeded(currentItem: viewModel.items.last)
        XCTAssertEqual(viewModel.items.count, 3)

        viewModel.setPanelVisible(false)
        XCTAssertEqual(viewModel.items.count, 2)

        _ = try repository.saveText(
            "captured while hidden",
            sourceApp: nil,
            sourceBundleID: nil,
            capturedAt: baseDate.addingTimeInterval(3)
        )
        NotificationCenter.default.post(name: .clipboardHistoryDidChange, object: nil)
        try await Task.sleep(for: .milliseconds(50))

        // While hidden, background clipboard notifications should not reload SQLite into UI state.
        XCTAssertFalse(viewModel.items.map(\.textContent).contains("captured while hidden"))

        viewModel.setPanelVisible(true)
        await Task.yield()

        XCTAssertEqual(viewModel.items.first?.textContent, "captured while hidden")
    }

    func testSetPanelVisible_whenHiddenDuringInFlightSearch_shouldResumeFullSearchOnReopen() async throws {
        let seedItem = try repository.saveText("seed match", sourceApp: nil, sourceBundleID: nil)
        let indexedItem = try repository.saveText("indexed deep match", sourceApp: nil, sourceBundleID: nil)
        let coordinator = GateableSearchCoordinator(
            immediateItems: [seedItem],
            fullItems: [seedItem, indexedItem]
        )
        viewModel = ClipboardHistoryViewModel(
            repository: repository,
            writer: ClipboardWriter(pasteboard: pasteboard, restorationState: ClipboardRestorationState()),
            pageSize: 2,
            searchCoordinator: coordinator
        )

        await coordinator.setBlockFullSearch(true)
        viewModel.updateSearchText("match")
        for _ in 0..<200 where viewModel.items.map(\.id) != [seedItem.id] {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(viewModel.items.map(\.id), [seedItem.id])
        XCTAssertTrue(viewModel.isSearchLoading)

        viewModel.setPanelVisible(false)
        await coordinator.setBlockFullSearch(false)
        viewModel.setPanelVisible(true)
        for _ in 0..<200 where viewModel.items.count != 2 {
            try await Task.sleep(for: .milliseconds(5))
        }

        XCTAssertEqual(viewModel.items.map(\.id), [seedItem.id, indexedItem.id])
    }

    func testSetPanelVisible_whenHiddenAfterScrollingRankedResultsPastFirstPage_shouldRestorePaginationOnReopen() async throws {
        let first = try repository.saveText("ranked one", sourceApp: nil, sourceBundleID: nil)
        let second = try repository.saveText("ranked two", sourceApp: nil, sourceBundleID: nil)
        let third = try repository.saveText("ranked three", sourceApp: nil, sourceBundleID: nil)
        let coordinator = GateableSearchCoordinator(
            immediateItems: [first, second, third],
            fullItems: [first, second, third]
        )
        viewModel = ClipboardHistoryViewModel(
            repository: repository,
            writer: ClipboardWriter(pasteboard: pasteboard, restorationState: ClipboardRestorationState()),
            pageSize: 2,
            searchCoordinator: coordinator
        )

        viewModel.updateSearchText("ranked")
        for _ in 0..<200 where viewModel.items.count != 2 || viewModel.isSearchLoading {
            try await Task.sleep(for: .milliseconds(5))
        }
        viewModel.loadMoreIfNeeded(currentItem: viewModel.items.last)
        XCTAssertEqual(viewModel.items.map(\.id), [first.id, second.id, third.id])

        viewModel.setPanelVisible(false)
        XCTAssertEqual(viewModel.items.count, 2)

        viewModel.setPanelVisible(true)
        for _ in 0..<200 where viewModel.isSearchLoading {
            try await Task.sleep(for: .milliseconds(5))
        }
        viewModel.loadMoreIfNeeded(currentItem: viewModel.items.last)

        XCTAssertEqual(viewModel.items.map(\.id), [first.id, second.id, third.id])
    }

    func testHistoryTimelineView_shouldTriggerLoadMoreOnlyForLastItemInLastSection() {
        XCTAssertFalse(
            HistoryTimelineView.shouldTriggerLoadMore(
                sectionIndex: 0,
                itemIndex: 2,
                sectionCount: 2,
                itemCount: 3
            )
        )
        XCTAssertFalse(
            HistoryTimelineView.shouldTriggerLoadMore(
                sectionIndex: 1,
                itemIndex: 1,
                sectionCount: 2,
                itemCount: 3
            )
        )
        XCTAssertTrue(
            HistoryTimelineView.shouldTriggerLoadMore(
                sectionIndex: 1,
                itemIndex: 2,
                sectionCount: 2,
                itemCount: 3
            )
        )
    }

    private func saveImageRecord(pngData: Data) throws -> ClipboardHistoryItem {
        let candidate = ClipboardImageCandidate(pngData: pngData, width: 8, height: 8, format: .png)
        let storedImage = try imageStorageService.storeImage(candidate)
        return try repository.saveImage(storedImage, sourceApp: nil, sourceBundleID: nil)
    }

    private func historyItem(id: Int64) throws -> ClipboardHistoryItem {
        try XCTUnwrap(repository.fetchHistory(query: HistoryQuery()).first { $0.id == id })
    }

    private func makePNGData() throws -> Data {
        let image = NSImage(size: NSSize(width: 8, height: 8))
        image.lockFocus()
        NSColor.systemPurple.setFill()
        NSRect(x: 0, y: 0, width: 8, height: 8).fill()
        image.unlockFocus()

        guard let tiffData = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData),
              let pngData = bitmap.representation(using: .png, properties: [:]) else {
            throw TestImageError.encodingFailed
        }
        return pngData
    }
}

private final class TestPasteCommandSender: PasteCommandSending {
    let didDispatch: Bool

    init(didDispatch: Bool) {
        self.didDispatch = didDispatch
    }

    func sendCommandVPaste() -> Bool {
        didDispatch
    }
}

private enum TestImageError: Error {
    case encodingFailed
}

private struct NoopSearchCoordinator: SearchCoordinating {
    func immediateResults(input: String, loadedItems: [ClipboardHistoryItem], filters: SearchUIFilters) async -> SearchResponse {
        SearchResponse(parsedQuery: SearchQueryParser().parse(input), results: [], isCurrent: true, errorDescription: nil)
    }

    func search(input: String, loadedItems: [ClipboardHistoryItem], filters: SearchUIFilters) async -> SearchResponse {
        SearchResponse(parsedQuery: SearchQueryParser().parse(input), results: [], isCurrent: true, errorDescription: nil)
    }

    func cancelCurrentSearch() async {}
}

private actor GateableSearchCoordinator: SearchCoordinating {
    private let immediateItems: [ClipboardHistoryItem]
    private let fullItems: [ClipboardHistoryItem]
    private var blockFullSearch = false

    init(immediateItems: [ClipboardHistoryItem], fullItems: [ClipboardHistoryItem]) {
        self.immediateItems = immediateItems
        self.fullItems = fullItems
    }

    func setBlockFullSearch(_ shouldBlock: Bool) {
        blockFullSearch = shouldBlock
    }

    func immediateResults(input: String, loadedItems: [ClipboardHistoryItem], filters: SearchUIFilters) async -> SearchResponse {
        makeResponse(input: input, items: immediateItems, isCurrent: true)
    }

    func search(input: String, loadedItems: [ClipboardHistoryItem], filters: SearchUIFilters) async -> SearchResponse {
        while blockFullSearch {
            if Task.isCancelled {
                return makeResponse(input: input, items: [], isCurrent: false)
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
        if Task.isCancelled {
            return makeResponse(input: input, items: [], isCurrent: false)
        }
        return makeResponse(input: input, items: fullItems, isCurrent: true)
    }

    func cancelCurrentSearch() async {}

    private func makeResponse(input: String, items: [ClipboardHistoryItem], isCurrent: Bool) -> SearchResponse {
        let parsed = SearchQueryParser().parse(input)
        let results = items.enumerated().map { offset, item in
            RankedSearchResult(
                item: item,
                score: Double(100 - offset),
                matchedTerms: parsed.terms
            )
        }
        return SearchResponse(parsedQuery: parsed, results: results, isCurrent: isCurrent, errorDescription: nil)
    }
}

private actor CancellationObservingHistorySnapshotLoader: HistoryListSnapshotLoading {
    private var loadCount = 0
    private var firstLoadStarted = false
    private var firstLoadCancelled = false

    func load(query: HistoryQuery) async throws -> HistoryListSnapshot {
        loadCount += 1
        if loadCount == 1 {
            firstLoadStarted = true
            while Task.isCancelled == false {
                await Task.yield()
            }
            firstLoadCancelled = true
            throw CancellationError()
        }
        return HistoryListSnapshot(items: [], sourceOptions: [])
    }

    func waitUntilFirstLoadStarts() async {
        while firstLoadStarted == false {
            await Task.yield()
        }
    }

    func waitUntilFirstLoadIsCancelled() async {
        while firstLoadCancelled == false {
            await Task.yield()
        }
    }

    func didObserveFirstLoadCancellation() -> Bool {
        firstLoadCancelled
    }
}

private final class FakePasteboard: PasteboardProviding {
    private var values: [NSPasteboard.PasteboardType: String] = [:]
    private var dataValues: [NSPasteboard.PasteboardType: Data] = [:]
    var shouldFailStringWrites = false
    private(set) var changeCount = 0

    func data(forType dataType: NSPasteboard.PasteboardType) -> Data? {
        dataValues[dataType]
    }

    func string(forType dataType: NSPasteboard.PasteboardType) -> String? {
        values[dataType]
    }

    func fileURLs() -> [URL] {
        []
    }

    func clearContents() -> Int {
        values.removeAll()
        dataValues.removeAll()
        changeCount += 1
        return changeCount
    }

    func setData(_ data: Data?, forType dataType: NSPasteboard.PasteboardType) -> Bool {
        guard let data else {
            return false
        }
        dataValues[dataType] = data
        changeCount += 1
        return true
    }

    func image() -> NSImage? {
        nil
    }

    func setString(_ string: String, forType dataType: NSPasteboard.PasteboardType) -> Bool {
        guard shouldFailStringWrites == false else {
            return false
        }
        values[dataType] = string
        changeCount += 1
        return true
    }
}
