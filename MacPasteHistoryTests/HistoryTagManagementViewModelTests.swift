import XCTest

@testable import MacPasteHistory

@MainActor
final class HistoryTagManagementViewModelTests: XCTestCase {
    private var temporary: TemporaryDatabase!
    private var historyRepository: ClipboardHistoryRepository!
    private var tagRepository: HistoryTagRepository!
    private var imageRoots: [URL] = []

    override func setUpWithError() throws {
        temporary = try TemporaryDatabase()
        try MigrationManager(database: temporary.connection).migrate()
        historyRepository = ClipboardHistoryRepository(database: temporary.connection)
        tagRepository = HistoryTagRepository(database: temporary.connection)
    }

    override func tearDown() {
        tagRepository = nil
        historyRepository = nil
        for root in imageRoots {
            try? FileManager.default.removeItem(at: root)
        }
        imageRoots = []
        temporary?.remove()
        temporary = nil
    }

    func testLoad_shouldExposeHydratedTagsForTextAndImageHistoryWithoutPayloadChanges() async throws {
        let text = try historyRepository.saveText("tagged text", sourceApp: nil, sourceBundleID: nil)
        let image = try saveImageHistory()
        let tag = try tagRepository.createOrReuseTag(named: "Visible")
        try tagRepository.attachTag(id: tag.id, toHistoryID: text.id)
        try tagRepository.attachTag(id: tag.id, toHistoryID: image.id)
        let textViewModel = makeViewModel(item: text)
        let imageViewModel = makeViewModel(item: image)

        await textViewModel.load()
        await imageViewModel.load()

        XCTAssertEqual(textViewModel.historyItem.tags, [tag])
        XCTAssertEqual(imageViewModel.historyItem.tags, [tag])
        XCTAssertEqual(textViewModel.historyItem.textContent, text.textContent)
        XCTAssertEqual(imageViewModel.historyItem.filePath, image.filePath)
        XCTAssertEqual(textViewModel.availableTags, [tag])
        XCTAssertNil(textViewModel.feedback)
    }

    func testCreateOrReuseAndAttach_shouldReuseEquivalentTagAndFeedHydratedSnapshotIntoHistorySeam() async throws {
        let history = try historyRepository.saveText("mutation seam", sourceApp: nil, sourceBundleID: nil)
        let existing = try tagRepository.createOrReuseTag(named: "Café")
        let historyViewModel = ClipboardHistoryViewModel(
            repository: historyRepository,
            writer: ClipboardWriter(restorationState: ClipboardRestorationState())
        )
        historyViewModel.loadHistory()
        let viewModel = makeViewModel(item: history) { items, revision in
            historyViewModel.applyTagMutation(affectedHistoryItems: items, revision: revision)
        }

        await viewModel.createOrReuseAndAttach(named: " ＣＡＦÉ ")

        XCTAssertEqual(viewModel.historyItem.tags, [existing])
        XCTAssertEqual(viewModel.availableTags, [existing])
        XCTAssertEqual(
            viewModel.feedback,
            .attached(tagID: existing.id, reusedExisting: true)
        )
        XCTAssertFalse(try XCTUnwrap(viewModel.feedback?.localizationKey).isEmpty)
        XCTAssertEqual(historyViewModel.items.first?.tags, [existing])
        XCTAssertEqual(historyViewModel.items.first?.tagRevision, tagRepository.currentTagRevision)
        XCTAssertEqual(try tagRepository.fetchAllTags(), [existing])
    }

    func testCreateOrReuseAndAttach_shouldCreateNewTagAndDistinguishFeedbackFromReuse() async throws {
        let history = try historyRepository.saveText("new tag", sourceApp: nil, sourceBundleID: nil)
        let viewModel = makeViewModel(item: history)

        await viewModel.createOrReuseAndAttach(named: "  New Tag  ")

        let tag = try XCTUnwrap(viewModel.historyItem.tags.first)
        XCTAssertEqual(tag.name, "New Tag")
        XCTAssertEqual(
            viewModel.feedback,
            .attached(tagID: tag.id, reusedExisting: false)
        )
        XCTAssertEqual(try tagRepository.fetchTags(forHistoryID: history.id), [tag])
    }

    func testDetach_shouldRefreshCurrentSnapshotAndPublishTypedFeedback() async throws {
        let history = try historyRepository.saveText("detach payload", sourceApp: nil, sourceBundleID: nil)
        let tag = try tagRepository.createOrReuseTag(named: "Detach")
        try tagRepository.attachTag(id: tag.id, toHistoryID: history.id)
        let mutations = RecordingHistoryTagMutations()
        let viewModel = makeViewModel(item: history, didMutate: mutations.record)
        await viewModel.load()

        await viewModel.detach(tag)

        XCTAssertTrue(viewModel.historyItem.tags.isEmpty)
        XCTAssertEqual(viewModel.feedback, .detached(tag.id))
        XCTAssertEqual(mutations.items.last?.first?.tags, [])
        XCTAssertEqual(mutations.revisions.last, tagRepository.currentTagRevision)
        XCTAssertEqual(try historyRepository.historyItem(id: history.id)?.textContent, history.textContent)
    }

    func testRename_shouldRefreshAttachedDisplayAndNormalizedIdentityWithoutChangingHistory() async throws {
        let history = try historyRepository.saveText("rename payload", sourceApp: nil, sourceBundleID: nil)
        let tag = try tagRepository.createOrReuseTag(named: "Before")
        try tagRepository.attachTag(id: tag.id, toHistoryID: history.id)
        let viewModel = makeViewModel(item: history)
        await viewModel.load()

        await viewModel.rename(tag, to: "  AfteR  ")

        let renamed = try XCTUnwrap(viewModel.historyItem.tags.first)
        XCTAssertEqual(renamed.id, tag.id)
        XCTAssertEqual(renamed.name, "AfteR")
        XCTAssertEqual(renamed.normalizedKey, "after")
        XCTAssertEqual(viewModel.feedback, .renamed(tag.id))
        XCTAssertEqual(try historyRepository.historyItem(id: history.id)?.textContent, history.textContent)
    }

    func testRenameSharedTag_shouldPublishHydratedSnapshotsForEveryLinkedHistory() async throws {
        let first = try historyRepository.saveText("first rename payload", sourceApp: nil, sourceBundleID: nil)
        let second = try historyRepository.saveText("second rename payload", sourceApp: nil, sourceBundleID: nil)
        let tag = try tagRepository.createOrReuseTag(named: "Shared before")
        try tagRepository.attachTag(id: tag.id, toHistoryID: first.id)
        try tagRepository.attachTag(id: tag.id, toHistoryID: second.id)
        let mutations = RecordingHistoryTagMutations()
        let viewModel = makeViewModel(item: first, didMutate: mutations.record)
        await viewModel.load()

        await viewModel.rename(tag, to: "Shared after")

        let affectedItems = try XCTUnwrap(mutations.items.last)
        XCTAssertEqual(Set(affectedItems.map(\.id)), Set([first.id, second.id]))
        XCTAssertEqual(affectedItems.count, 2)
        for item in affectedItems {
            XCTAssertEqual(item.tags.map(\.name), ["Shared after"])
            XCTAssertEqual(item.tags.map(\.normalizedKey), ["shared after"])
        }
        XCTAssertEqual(mutations.revisions.last, tagRepository.currentTagRevision)
    }

    func testDetachSharedTag_shouldPublishOnlyTheCurrentHistorySnapshot() async throws {
        let first = try historyRepository.saveText("first detach payload", sourceApp: nil, sourceBundleID: nil)
        let second = try historyRepository.saveText("second detach payload", sourceApp: nil, sourceBundleID: nil)
        let tag = try tagRepository.createOrReuseTag(named: "Shared detach")
        try tagRepository.attachTag(id: tag.id, toHistoryID: first.id)
        try tagRepository.attachTag(id: tag.id, toHistoryID: second.id)
        let mutations = RecordingHistoryTagMutations()
        let viewModel = makeViewModel(item: first, didMutate: mutations.record)
        await viewModel.load()

        await viewModel.detach(tag)

        let affectedItems = try XCTUnwrap(mutations.items.last)
        XCTAssertEqual(affectedItems.map(\.id), [first.id])
        XCTAssertTrue(try XCTUnwrap(affectedItems.first).tags.isEmpty)
        XCTAssertEqual(try tagRepository.fetchTags(forHistoryID: second.id), [tag])
    }

    func testDelete_shouldRequireConfirmationAndCancelShouldLeaveTagAndAssociationUnchanged() async throws {
        let history = try historyRepository.saveText("delete confirmation", sourceApp: nil, sourceBundleID: nil)
        let tag = try tagRepository.createOrReuseTag(named: "Confirm delete")
        try tagRepository.attachTag(id: tag.id, toHistoryID: history.id)
        let viewModel = makeViewModel(item: history)
        await viewModel.load()

        viewModel.requestDelete(tag)

        XCTAssertEqual(viewModel.pendingDeletion?.tag, tag)
        XCTAssertEqual(try tagRepository.fetchTags(forHistoryID: history.id), [tag])

        viewModel.cancelPendingDelete()

        XCTAssertNil(viewModel.pendingDeletion)
        XCTAssertEqual(viewModel.feedback, .deleteCancelled(tag.id))
        XCTAssertEqual(try tagRepository.fetchTags(forHistoryID: history.id), [tag])
    }

    func testConfirmDelete_shouldDeleteReusableTagButPreserveHistoryPayload() async throws {
        let history = try historyRepository.saveText("preserve after tag delete", sourceApp: nil, sourceBundleID: nil)
        let tag = try tagRepository.createOrReuseTag(named: "Delete globally")
        try tagRepository.attachTag(id: tag.id, toHistoryID: history.id)
        let viewModel = makeViewModel(item: history)
        await viewModel.load()
        viewModel.requestDelete(tag)

        await viewModel.confirmPendingDelete()

        XCTAssertNil(viewModel.pendingDeletion)
        XCTAssertTrue(viewModel.historyItem.tags.isEmpty)
        XCTAssertFalse(viewModel.availableTags.contains(tag))
        XCTAssertEqual(viewModel.feedback, .deleted(tag.id))
        XCTAssertEqual(try historyRepository.historyItem(id: history.id)?.textContent, history.textContent)
    }

    func testConfirmDeleteSharedTag_shouldPublishHydratedSnapshotsForEveryFormerlyLinkedHistory() async throws {
        let first = try historyRepository.saveText("first delete payload", sourceApp: nil, sourceBundleID: nil)
        let second = try historyRepository.saveText("second delete payload", sourceApp: nil, sourceBundleID: nil)
        let tag = try tagRepository.createOrReuseTag(named: "Shared delete")
        try tagRepository.attachTag(id: tag.id, toHistoryID: first.id)
        try tagRepository.attachTag(id: tag.id, toHistoryID: second.id)
        let mutations = RecordingHistoryTagMutations()
        let viewModel = makeViewModel(item: first, didMutate: mutations.record)
        await viewModel.load()
        viewModel.requestDelete(tag)

        await viewModel.confirmPendingDelete()

        let affectedItems = try XCTUnwrap(mutations.items.last)
        XCTAssertEqual(Set(affectedItems.map(\.id)), Set([first.id, second.id]))
        XCTAssertEqual(affectedItems.count, 2)
        XCTAssertTrue(affectedItems.allSatisfy(\.tags.isEmpty))
        XCTAssertEqual(mutations.revisions.last, tagRepository.currentTagRevision)
        XCTAssertEqual(try historyRepository.historyItem(id: first.id)?.textContent, first.textContent)
        XCTAssertEqual(try historyRepository.historyItem(id: second.id)?.textContent, second.textContent)
    }

    func testAttachAtTwentyTagLimit_shouldKeepSnapshotAndExposeLocalizedPayloadFreeFailure() async throws {
        let secretPayload = "history-secret-that-must-not-appear"
        let secretInput = "private-tag-that-must-not-appear"
        let history = try historyRepository.saveText(secretPayload, sourceApp: nil, sourceBundleID: nil)
        for index in 1...20 {
            let tag = try tagRepository.createOrReuseTag(named: "Existing \(index)")
            try tagRepository.attachTag(id: tag.id, toHistoryID: history.id)
        }
        let viewModel = makeViewModel(item: history)
        await viewModel.load()
        let original = viewModel.historyItem

        await viewModel.createOrReuseAndAttach(named: secretInput)

        XCTAssertEqual(viewModel.historyItem, original)
        XCTAssertEqual(viewModel.feedback, .failed(.associationLimitExceeded(maximum: 20)))
        let localizationKey = try XCTUnwrap(viewModel.feedback?.localizationKey)
        XCTAssertFalse(localizationKey.isEmpty)
        XCTAssertFalse(localizationKey.contains(secretPayload))
        XCTAssertFalse(localizationKey.contains(secretInput))
        XCTAssertFalse(String(reflecting: viewModel.feedback).contains(secretPayload))
        XCTAssertFalse(String(reflecting: viewModel.feedback).contains(secretInput))
    }

    func testInvalidName_shouldNotMutateAndExposeTypedLocalizedFailureWithoutInput() async throws {
        let history = try historyRepository.saveText("invalid name payload", sourceApp: nil, sourceBundleID: nil)
        let secretInput = "secret\u{0000}tag"
        let viewModel = makeViewModel(item: history)

        await viewModel.createOrReuseAndAttach(named: secretInput)

        XCTAssertTrue(viewModel.historyItem.tags.isEmpty)
        XCTAssertEqual(
            viewModel.feedback,
            .failed(.invalidName(.containsControlCharacter))
        )
        XCTAssertFalse(try XCTUnwrap(viewModel.feedback?.localizationKey).contains("secret"))
        XCTAssertFalse(String(reflecting: viewModel.feedback).contains("secret"))
    }

    private func makeViewModel(
        item: ClipboardHistoryItem,
        didMutate: @escaping ([ClipboardHistoryItem], UInt64) -> Void = { _, _ in }
    ) -> HistoryTagManagementViewModel {
        HistoryTagManagementViewModel(
            tagRepository: tagRepository,
            historyRepository: historyRepository,
            historyItem: item,
            didMutate: didMutate
        )
    }

    private func saveImageHistory() throws -> ClipboardHistoryItem {
        let root = temporary.url.deletingLastPathComponent()
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        imageRoots.append(root)
        let original = root.appendingPathComponent("original.png")
        let thumbnail = root.appendingPathComponent("thumbnail.png")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data([1, 2, 3]).write(to: original)
        try Data([4, 5]).write(to: thumbnail)
        return try historyRepository.saveImage(
            StoredClipboardImage(
                fileURL: original,
                thumbnailURL: thumbnail,
                contentHash: UUID().uuidString,
                fileSize: 3,
                width: 1,
                height: 1,
                format: .png
            ),
            sourceApp: nil,
            sourceBundleID: nil
        )
    }
}

@MainActor
private final class RecordingHistoryTagMutations {
    private(set) var items: [[ClipboardHistoryItem]] = []
    private(set) var revisions: [UInt64] = []

    func record(items: [ClipboardHistoryItem], revision: UInt64) {
        self.items.append(items)
        revisions.append(revision)
    }
}
