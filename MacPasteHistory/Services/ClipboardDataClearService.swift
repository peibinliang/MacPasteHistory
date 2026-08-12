import Foundation

protocol AITokenUsageDeleting {
    func deleteAll() throws
}

extension AITokenUsageRepository: AITokenUsageDeleting {}

protocol PinnedSlotDataDeleting {
    func deleteAll() throws
}

struct PinnedSlotDataClearService: PinnedSlotDataDeleting {
    let repository: PinnedSlotRepository
    let imageStorage: PinnedSlotImageStorage

    func deleteAll() throws {
        var firstError: (any Error)?
        do {
            try imageStorage.deleteAllManagedFiles()
        } catch {
            firstError = error
        }
        do {
            try repository.clearAll()
        } catch {
            firstError = firstError ?? error
        }
        if let firstError { throw firstError }
    }
}

struct ClipboardDataClearService {
    private let repository: ClipboardHistoryRepository
    private let imageStorageService: ImageStorageService
    private let aiTokenUsageRepository: (any AITokenUsageDeleting)?
    private let pinnedSlotDataDeleter: (any PinnedSlotDataDeleting)?

    init(
        repository: ClipboardHistoryRepository,
        imageStorageService: ImageStorageService,
        aiTokenUsageRepository: (any AITokenUsageDeleting)? = nil,
        pinnedSlotDataDeleter: (any PinnedSlotDataDeleting)? = nil
    ) {
        self.repository = repository
        self.imageStorageService = imageStorageService
        self.aiTokenUsageRepository = aiTokenUsageRepository
        self.pinnedSlotDataDeleter = pinnedSlotDataDeleter
    }

    func clearAllData() throws {
        var firstError: (any Error)?
        var didDeleteAITokenUsage = false

        do {
            try pinnedSlotDataDeleter?.deleteAll()
        } catch {
            firstError = error
        }

        do {
            try repository.clearAllHistoryAndOrganizationData()
        } catch {
            firstError = error
        }
        do {
            if let aiTokenUsageRepository {
                try aiTokenUsageRepository.deleteAll()
                didDeleteAITokenUsage = true
            }
        } catch {
            firstError = firstError ?? error
        }
        do {
            try imageStorageService.deleteAllFiles()
        } catch {
            firstError = firstError ?? error
        }

        if didDeleteAITokenUsage {
            NotificationCenter.default.post(name: .aiTokenUsageDidChange, object: nil)
        }

        if let firstError {
            throw firstError
        }
    }
}
