import Combine
import Foundation

enum PinnedSlotsFeedback: Equatable {
    case assigned(PinnedSlotNumber)
    case cleared(PinnedSlotNumber)
    case replacementCancelled(PinnedSlotNumber)
    case failed(PinnedSlotsFailure)
}

enum PinnedSlotsFailure: Equatable {
    case invalidCustomText
    case invalidHistoryItem
    case imageTooLarge
    case invalidImage
    case storageUnavailable
    case staleReplacement(PinnedSlotNumber)
    case operationFailed
}

struct PendingPinnedSlotReplacement {
    let number: PinnedSlotNumber
    let expectedRevision: Int
    fileprivate let assignment: PinnedSlotAssignment
}

private enum PinnedSlotAssignment: Sendable {
    case snapshot(PinnedSlotSnapshot)
    case image(StoredClipboardImage, sourceHistoryID: Int64)
}

@MainActor
final class PinnedSlotsViewModel: ObservableObject {
    @Published private(set) var slots: [PinnedSlot] = []
    @Published private(set) var pendingReplacement: PendingPinnedSlotReplacement?
    @Published private(set) var feedback: PinnedSlotsFeedback?

    private let repository: PinnedSlotRepository
    private let imageAssignmentService: PinnedSlotImageAssignmentService
    private let requestFactory: PinnedSlotPasteRequestFactory

    init(
        repository: PinnedSlotRepository,
        imageAssignmentService: PinnedSlotImageAssignmentService,
        requestFactory: PinnedSlotPasteRequestFactory
    ) {
        self.repository = repository
        self.imageAssignmentService = imageAssignmentService
        self.requestFactory = requestFactory
    }

    func load() async {
        do {
            slots = try await Task.detached { [repository] in
                try repository.makeIndependentRepository().fetchSlots()
            }.value
            feedback = nil
        } catch {
            feedback = .failed(.operationFailed)
        }
    }

    func assign(historyItem item: ClipboardHistoryItem, to number: PinnedSlotNumber) async {
        let assignment: PinnedSlotAssignment
        switch item.contentType {
        case .text:
            guard item.textContent.isEmpty == false else {
                feedback = .failed(.invalidHistoryItem)
                return
            }
            assignment = .snapshot(.text(item.textContent, sourceHistoryID: item.id))
        case .image:
            guard let image = storedImage(from: item) else {
                feedback = .failed(.invalidHistoryItem)
                return
            }
            assignment = .image(image, sourceHistoryID: item.id)
        }
        await prepare(assignment, for: number)
    }

    func assignCustomText(_ text: String, to number: PinnedSlotNumber) async {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.isEmpty == false,
              value.count <= PinnedSlotSnapshot.maximumCustomTextCharacterCount else {
            pendingReplacement = nil
            feedback = .failed(.invalidCustomText)
            return
        }
        await prepare(.snapshot(.customText(value)), for: number)
    }

    func cancelPendingReplacement() {
        guard let pendingReplacement else { return }
        self.pendingReplacement = nil
        feedback = .replacementCancelled(pendingReplacement.number)
    }

    func confirmPendingReplacement() async {
        guard let pendingReplacement else { return }
        self.pendingReplacement = nil
        await execute(
            pendingReplacement.assignment,
            for: pendingReplacement.number,
            expecting: .occupied(revision: pendingReplacement.expectedRevision)
        )
    }

    func clear(_ number: PinnedSlotNumber) async {
        do {
            slots = try await Task.detached { [repository, imageAssignmentService] in
                let isolatedRepository = try repository.makeIndependentRepository()
                try imageAssignmentService.using(repository: isolatedRepository).clear(number)
                return try isolatedRepository.fetchSlots()
            }.value
            feedback = .cleared(number)
        } catch {
            feedback = .failed(.operationFailed)
        }
    }

    func pasteRequest(for number: PinnedSlotNumber) async throws -> PasteRequest {
        try await Task.detached { [repository, requestFactory] in
            let isolatedRepository = try repository.makeIndependentRepository()
            return try requestFactory.using(repository: isolatedRepository).request(for: number)
        }.value
    }

    private func prepare(_ assignment: PinnedSlotAssignment, for number: PinnedSlotNumber) async {
        do {
            let current = try await Task.detached { [repository] in
                try repository.makeIndependentRepository().fetchSlot(number)
            }.value
            if let current {
                pendingReplacement = PendingPinnedSlotReplacement(
                    number: number,
                    expectedRevision: current.revision,
                    assignment: assignment
                )
                feedback = nil
                return
            }
            await execute(assignment, for: number, expecting: .empty)
        } catch {
            feedback = .failed(.operationFailed)
        }
    }

    private func execute(
        _ assignment: PinnedSlotAssignment,
        for number: PinnedSlotNumber,
        expecting expectedState: PinnedSlotExpectedState
    ) async {
        do {
            slots = try await Task.detached { [repository, imageAssignmentService] in
                let isolatedRepository = try repository.makeIndependentRepository()
                let isolatedImageService = imageAssignmentService.using(repository: isolatedRepository)
                switch assignment {
                case .snapshot(let snapshot):
                    _ = try isolatedImageService.assignSnapshot(
                        snapshot,
                        to: number,
                        expecting: expectedState
                    )
                case .image(let image, let sourceHistoryID):
                    _ = try isolatedImageService.assignHistoryImage(
                        image,
                        sourceHistoryID: sourceHistoryID,
                        to: number,
                        expecting: expectedState
                    )
                }
                return try isolatedRepository.fetchSlots()
            }.value
            feedback = .assigned(number)
        } catch PinnedSlotRepositoryError.staleExpectedState {
            feedback = .failed(.staleReplacement(number))
        } catch {
            feedback = .failed(failure(for: error))
        }
    }

    private func failure(for error: Error) -> PinnedSlotsFailure {
        guard let storageError = error as? PinnedSlotImageStorageError else {
            return .operationFailed
        }
        switch storageError {
        case .imageTooLarge:
            return .imageTooLarge
        case .invalidSource, .invalidImage:
            return .invalidImage
        case .invalidManagedPath, .rollbackFailed, .storageUnavailable:
            return .storageUnavailable
        }
    }

    private func storedImage(from item: ClipboardHistoryItem) -> StoredClipboardImage? {
        guard let filePath = item.filePath,
              let thumbnailPath = item.thumbnailPath,
              let fileSize = item.fileSize,
              let width = item.imageWidth,
              let height = item.imageHeight,
              let format = item.imageFormat else {
            return nil
        }
        return StoredClipboardImage(
            fileURL: URL(fileURLWithPath: filePath),
            thumbnailURL: URL(fileURLWithPath: thumbnailPath),
            contentHash: item.contentHash,
            fileSize: fileSize,
            width: width,
            height: height,
            format: format
        )
    }
}
