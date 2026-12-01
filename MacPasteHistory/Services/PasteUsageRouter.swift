import Foundation

@MainActor
final class PasteUsageRouter: PasteUsageRecording {
    private let historyRepository: ClipboardHistoryRepository
    private let pinnedSlotRepository: PinnedSlotRepository

    init(
        historyRepository: ClipboardHistoryRepository,
        pinnedSlotRepository: PinnedSlotRepository
    ) {
        self.historyRepository = historyRepository
        self.pinnedSlotRepository = pinnedSlotRepository
    }

    func recordReuseCopy(source: PasteUsageSource, at date: Date) throws {
        switch source {
        case .history(let historyID):
            try historyRepository.recordReuseCopy(historyID: historyID, at: date)
        case .pinnedSlot(let number):
            try pinnedSlotRepository.recordReuseCopy(slotNumber: number, at: date)
        }
    }

    func recordPaste(source: PasteUsageSource, at date: Date) throws {
        switch source {
        case .history(let historyID):
            try historyRepository.recordPaste(historyID: historyID, at: date)
        case .pinnedSlot(let number):
            try pinnedSlotRepository.recordPaste(slotNumber: number, at: date)
        }
    }
}
