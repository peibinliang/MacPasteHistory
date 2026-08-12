import Foundation

@MainActor
final class HistoryPasteUsageRecorder: PasteUsageRecording {
    private let viewModel: ClipboardHistoryViewModel

    init(viewModel: ClipboardHistoryViewModel) {
        self.viewModel = viewModel
    }

    func recordReuseCopy(source: PasteUsageSource, at date: Date) throws {
        guard case .history(let historyID) = source else {
            throw HistoryPasteUsageRecorderError.unsupportedSource
        }
        try viewModel.recordReuseCopy(historyID: historyID, at: date)
    }

    func recordPaste(source: PasteUsageSource, at date: Date) throws {
        guard case .history(let historyID) = source else {
            throw HistoryPasteUsageRecorderError.unsupportedSource
        }
        try viewModel.recordPaste(historyID: historyID, at: date)
    }
}

private enum HistoryPasteUsageRecorderError: Error {
    case unsupportedSource
}
