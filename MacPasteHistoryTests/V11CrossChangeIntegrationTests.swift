import Foundation
import XCTest

@testable import MacPasteHistory

final class V11CrossChangeIntegrationTests: XCTestCase {
    func testV11Workflow_shouldPreserveSavedQueryParityAcrossIndexedAndFallbackRecall() async throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        _ = try MigrationManager(database: temporary.connection).migrate()

        let suiteName = "V11CrossChangeIntegrationTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        var config = UserDefaultsConfig(defaults: defaults)
        config.applicationRules = [
            try ApplicationRule(
                bundleID: "COM.EXAMPLE.EDITOR",
                displayName: "Editor",
                action: .record
            )
        ]
        let privacyService = PrivacyService(config: config)
        let sourceBundleID = "com.example.editor"
        let decision = CapturePolicy().decide(
            isRecordingPaused: privacyService.recordingPaused,
            applicationAction: privacyService.applicationAction(for: sourceBundleID),
            normalizedBundleID: sourceBundleID,
            sensitiveContentEvaluation: { false },
            isNormalCaptureEnabled: true
        )
        XCTAssertEqual(decision, .allow)

        let historyRepository = ClipboardHistoryRepository(database: temporary.connection)
        let pinnedRepository = PinnedSlotRepository(database: temporary.connection)
        let tagRepository = HistoryTagRepository(database: temporary.connection)
        let collectionRepository = SmartCollectionRepository(database: temporary.connection)
        let pinnedSource = try persistAllowedCapture(
            decision: decision,
            text: "stable pinned integration payload",
            capturedAt: Date().addingTimeInterval(-120),
            sourceBundleID: sourceBundleID,
            repository: historyRepository
        )
        let slotNumber = try PinnedSlotNumber(validating: 4)
        let assignedSlot = try pinnedRepository.assign(
            .text(pinnedSource.textContent, sourceHistoryID: pinnedSource.id),
            to: slotNumber,
            expecting: .empty
        )
        try historyRepository.deleteItem(id: pinnedSource.id)
        XCTAssertNil(try historyRepository.historyItem(id: pinnedSource.id))
        XCTAssertEqual(try pinnedRepository.fetchSlot(slotNumber), assignedSlot)

        let now = Date()
        let older = try persistAllowedCapture(
            decision: decision,
            text: "integration needle older",
            capturedAt: now.addingTimeInterval(-60),
            sourceBundleID: sourceBundleID,
            repository: historyRepository
        )
        let newer = try persistAllowedCapture(
            decision: decision,
            text: "integration needle newer",
            capturedAt: now,
            sourceBundleID: sourceBundleID,
            repository: historyRepository
        )
        try historyRepository.setFavorite(true, id: older.id)
        try historyRepository.setFavorite(true, id: newer.id)

        let workTag = try tagRepository.createOrReuseTag(named: "Work")
        let releaseTag = try tagRepository.createOrReuseTag(named: "Release Ready")
        for historyID in [older.id, newer.id] {
            try tagRepository.attachTag(id: workTag.id, toHistoryID: historyID)
            try tagRepository.attachTag(id: releaseTag.id, toHistoryID: historyID)
        }

        let directQuery = "integration needle app:Editor type:text fav:true tag:Work tag:\"Release Ready\""
        let saved = try collectionRepository.create(name: "Integration", query: directQuery)
        let reopenedSavedQuery = try XCTUnwrap(
            try collectionRepository.fetchCollection(id: saved.id)
        ).query

        let indexedDirect = await execute(
            query: directQuery,
            databaseURL: temporary.url,
            capability: .available
        )
        let indexedSaved = await execute(
            query: reopenedSavedQuery,
            databaseURL: temporary.url,
            capability: .available
        )
        let fallbackDirect = await execute(
            query: directQuery,
            databaseURL: temporary.url,
            capability: .unavailable
        )
        let fallbackSaved = await execute(
            query: reopenedSavedQuery,
            databaseURL: temporary.url,
            capability: .unavailable
        )

        for response in [indexedDirect, indexedSaved, fallbackDirect, fallbackSaved] {
            XCTAssertTrue(response.isCurrent)
            XCTAssertNil(response.errorDescription)
        }
        let expectedOrder = [newer.id, older.id]
        XCTAssertEqual(indexedDirect.results.map(\.id), expectedOrder)
        XCTAssertEqual(searchSnapshots(indexedSaved), searchSnapshots(indexedDirect))
        XCTAssertEqual(searchSnapshots(fallbackDirect), searchSnapshots(indexedDirect))
        XCTAssertEqual(searchSnapshots(fallbackSaved), searchSnapshots(indexedDirect))
        XCTAssertTrue(indexedDirect.results.allSatisfy {
            $0.item.tagRevision == historyRepository.currentTagRevision
        })
        XCTAssertEqual(try pinnedRepository.fetchSlot(slotNumber), assignedSlot)
        XCTAssertEqual(try pinnedRepository.fetchSlots().count, 9)
    }

    @MainActor
    func testHiddenPanelLifecycle_whenActiveSmartCollectionReceivesTaggedCapture_shouldRefreshCollectionOnReopen() async throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        _ = try MigrationManager(database: temporary.connection).migrate()

        let historyRepository = ClipboardHistoryRepository(database: temporary.connection)
        let tagRepository = HistoryTagRepository(database: temporary.connection)
        let collectionRepository = SmartCollectionRepository(database: temporary.connection)
        let workTag = try tagRepository.createOrReuseTag(named: "Work")

        let initial = try historyRepository.saveText(
            "initial tagged item",
            sourceApp: "Editor",
            sourceBundleID: "com.example.editor"
        )
        try tagRepository.attachTag(id: workTag.id, toHistoryID: initial.id)
        let collection = try collectionRepository.create(name: "Work Items", query: "tag:Work")

        let coordinator = SearchCoordinator(
            recallProvider: SearchCandidateProvider(
                databaseURL: temporary.url,
                searchV2Capability: .available
            ),
            sleeper: V11CrossChangeImmediateSleeper()
        )
        let viewModel = ClipboardHistoryViewModel(
            repository: historyRepository,
            writer: ClipboardWriter(restorationState: ClipboardRestorationState()),
            tagRepository: tagRepository,
            searchCoordinator: coordinator,
            smartCollectionRepository: collectionRepository,
            historySnapshotLoader: DatabaseHistoryListSnapshotLoader(databaseURL: temporary.url)
        )

        viewModel.openSmartCollection(id: collection.id)
        for _ in 0..<400 where viewModel.items.map(\.id) != [initial.id] {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(viewModel.items.map(\.id), [initial.id])
        XCTAssertEqual(viewModel.activeSmartCollection?.id, collection.id)

        viewModel.setPanelVisible(false)
        let second = try historyRepository.saveText(
            "second tagged item while hidden",
            sourceApp: "Editor",
            sourceBundleID: "com.example.editor"
        )
        try tagRepository.attachTag(id: workTag.id, toHistoryID: second.id)
        NotificationCenter.default.post(name: .clipboardHistoryDidChange, object: nil)
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(viewModel.items.map(\.id), [initial.id])

        viewModel.setPanelVisible(true)
        for _ in 0..<400 where viewModel.items.count != 2 {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(viewModel.activeSmartCollection?.id, collection.id)
        XCTAssertEqual(Set(viewModel.items.map(\.id)), Set([initial.id, second.id]))
        XCTAssertEqual(viewModel.timelineSections.flatMap(\.items).count, 2)
        viewModel.setPanelVisible(false)
    }

    private func persistAllowedCapture(
        decision: CapturePolicyDecision,
        text: String,
        capturedAt: Date,
        sourceBundleID: String,
        repository: ClipboardHistoryRepository
    ) throws -> ClipboardHistoryItem {
        guard decision == .allow else {
            throw V11CrossChangeIntegrationTestError.captureRejected
        }
        return try repository.saveText(
            text,
            sourceApp: "Editor",
            sourceBundleID: sourceBundleID,
            capturedAt: capturedAt
        )
    }

    private func execute(
        query: String,
        databaseURL: URL,
        capability: SearchV2Capability
    ) async -> SearchResponse {
        let provider = SearchCandidateProvider(
            databaseURL: databaseURL,
            searchV2Capability: capability
        )
        let coordinator = SearchCoordinator(
            recallProvider: provider,
            sleeper: V11CrossChangeImmediateSleeper()
        )
        return await coordinator.search(
            input: query,
            loadedItems: [],
            filters: SearchUIFilters()
        )
    }

    private func searchSnapshots(_ response: SearchResponse) -> [V11CrossChangeSearchSnapshot] {
        response.results.map { result in
            V11CrossChangeSearchSnapshot(
                id: result.id,
                tagNames: result.item.tags.map(\.name),
                tagKeys: result.item.tags.map(\.normalizedKey),
                tagRevision: result.item.tagRevision
            )
        }
    }
}

private struct V11CrossChangeSearchSnapshot: Equatable {
    let id: Int64
    let tagNames: [String]
    let tagKeys: [String]
    let tagRevision: UInt64
}

private struct V11CrossChangeImmediateSleeper: SearchSleeping {
    func sleep(for delay: TimeInterval) async throws {}
}

private enum V11CrossChangeIntegrationTestError: Error {
    case captureRejected
}
