import Combine
import Foundation

enum HistoryTagManagementFeedback: Equatable {
    case attached(tagID: Int64, reusedExisting: Bool)
    case detached(Int64)
    case renamed(Int64)
    case deleted(Int64)
    case deleteCancelled(Int64)
    case failed(HistoryTagManagementFailure)

    var localizationKey: String {
        switch self {
        case .attached(_, let reusedExisting):
            return reusedExisting ? "Existing tag attached." : "Tag created and attached."
        case .detached:
            return "Tag removed from history."
        case .renamed:
            return "Tag renamed."
        case .deleted:
            return "Tag deleted."
        case .deleteCancelled:
            return "Tag deletion cancelled."
        case .failed(let failure):
            return failure.localizationKey
        }
    }
}

enum HistoryTagManagementFailure: Equatable {
    case invalidName(UnicodeIdentityValidationError)
    case associationLimitExceeded(maximum: Int)
    case nameConflict
    case historyNotFound
    case tagNotFound
    case operationFailed

    var localizationKey: String {
        switch self {
        case .invalidName(.empty):
            return "Tag name cannot be empty."
        case .invalidName(.tooLong):
            return "Tag name is too long."
        case .invalidName(.containsControlCharacter):
            return "Tag name contains unsupported characters."
        case .associationLimitExceeded:
            return "This history item has reached its tag limit."
        case .nameConflict:
            return "A tag with the same name already exists."
        case .historyNotFound:
            return "This history item no longer exists."
        case .tagNotFound:
            return "This tag no longer exists."
        case .operationFailed:
            return "Tag operation failed. Please try again."
        }
    }
}

struct PendingHistoryTagDeletion: Equatable {
    let tag: HistoryTag
}

@MainActor
final class HistoryTagManagementViewModel: ObservableObject {
    @Published private(set) var historyItem: ClipboardHistoryItem
    @Published private(set) var availableTags: [HistoryTag] = []
    @Published private(set) var feedback: HistoryTagManagementFeedback?
    @Published private(set) var pendingDeletion: PendingHistoryTagDeletion?

    private let tagRepository: HistoryTagRepository
    private let historyRepository: ClipboardHistoryRepository
    private let didMutate: ([ClipboardHistoryItem], UInt64) -> Void

    init(
        tagRepository: HistoryTagRepository,
        historyRepository: ClipboardHistoryRepository,
        historyItem: ClipboardHistoryItem,
        didMutate: @escaping ([ClipboardHistoryItem], UInt64) -> Void
    ) {
        self.tagRepository = tagRepository
        self.historyRepository = historyRepository
        self.historyItem = historyItem
        self.didMutate = didMutate
    }

    func load() async {
        do {
            try reloadState(publishMutation: false)
            feedback = nil
        } catch {
            feedback = .failed(failure(for: error))
        }
    }

    func createOrReuseAndAttach(named name: String) async {
        do {
            let identity = try UnicodeIdentityNormalizer.tagName(name)
            let tags = try tagRepository.fetchAllTags()
            let existing = tags.first { $0.normalizedKey == identity.normalizedKey }
            let alreadyAttached = historyItem.tags.contains { $0.id == existing?.id }

            if historyItem.tags.count >= HistoryTagRepository.maximumTagsPerHistory,
               alreadyAttached == false {
                throw HistoryTagRepositoryError.associationLimitExceeded(
                    maximum: HistoryTagRepository.maximumTagsPerHistory
                )
            }

            let tag = try tagRepository.createOrReuseTag(named: name)
            try tagRepository.attachTag(id: tag.id, toHistoryID: historyItem.id)
            try reloadState(publishMutation: true)
            feedback = .attached(tagID: tag.id, reusedExisting: existing != nil)
        } catch {
            feedback = .failed(failure(for: error))
        }
    }

    func detach(_ tag: HistoryTag) async {
        do {
            try tagRepository.detachTag(id: tag.id, fromHistoryID: historyItem.id)
            try reloadState(publishMutation: true)
            feedback = .detached(tag.id)
        } catch {
            feedback = .failed(failure(for: error))
        }
    }

    func rename(_ tag: HistoryTag, to name: String) async {
        do {
            let affectedHistoryIDs = try historyIDsLinked(to: tag.id)
            _ = try tagRepository.renameTag(id: tag.id, to: name)
            try reloadState(publishMutation: false)
            try publishMutation(forHistoryIDs: affectedHistoryIDs)
            feedback = .renamed(tag.id)
        } catch {
            feedback = .failed(failure(for: error))
        }
    }

    func requestDelete(_ tag: HistoryTag) {
        pendingDeletion = PendingHistoryTagDeletion(tag: tag)
        feedback = nil
    }

    func cancelPendingDelete() {
        guard let pendingDeletion else { return }
        self.pendingDeletion = nil
        feedback = .deleteCancelled(pendingDeletion.tag.id)
    }

    func confirmPendingDelete() async {
        guard let pendingDeletion else { return }
        do {
            let affectedHistoryIDs = try historyIDsLinked(to: pendingDeletion.tag.id)
            try tagRepository.deleteTag(id: pendingDeletion.tag.id)
            try reloadState(publishMutation: false)
            try publishMutation(forHistoryIDs: affectedHistoryIDs)
            self.pendingDeletion = nil
            feedback = .deleted(pendingDeletion.tag.id)
        } catch {
            feedback = .failed(failure(for: error))
        }
    }

    private func reloadState(publishMutation: Bool) throws {
        guard let refreshedItem = try historyRepository.historyItem(id: historyItem.id) else {
            throw HistoryTagRepositoryError.historyNotFound
        }
        let refreshedTags = try tagRepository.fetchAllTags()
        historyItem = refreshedItem
        availableTags = refreshedTags
        if publishMutation {
            didMutate([refreshedItem], tagRepository.currentTagRevision)
        }
    }

    private func historyIDsLinked(to tagID: Int64) throws -> [Int64] {
        try historyRepository.fetchHistory(
            query: HistoryQuery(limit: Int(Int32.max), offset: 0)
        )
        .filter { item in item.tags.contains { $0.id == tagID } }
        .map(\.id)
    }

    private func publishMutation(forHistoryIDs historyIDs: [Int64]) throws {
        let affectedItems = try historyIDs.compactMap { historyID in
            try historyRepository.historyItem(id: historyID)
        }
        didMutate(affectedItems, tagRepository.currentTagRevision)
    }

    private func failure(for error: Error) -> HistoryTagManagementFailure {
        if let validationError = error as? UnicodeIdentityValidationError {
            return .invalidName(validationError)
        }
        guard let repositoryError = error as? HistoryTagRepositoryError else {
            return .operationFailed
        }
        switch repositoryError {
        case .historyNotFound:
            return .historyNotFound
        case .tagNotFound:
            return .tagNotFound
        case .nameConflict:
            return .nameConflict
        case .associationLimitExceeded(let maximum):
            return .associationLimitExceeded(maximum: maximum)
        }
    }
}
