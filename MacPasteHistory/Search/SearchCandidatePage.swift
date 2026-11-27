import Foundation

struct SearchCandidateCursor: Equatable {
    let lastCapturedAt: Date
    let id: Int64
    let rawLastCapturedAt: String?

    init(lastCapturedAt: Date, id: Int64, rawLastCapturedAt: String? = nil) {
        self.lastCapturedAt = lastCapturedAt
        self.id = id
        self.rawLastCapturedAt = rawLastCapturedAt
    }
}

struct SearchCandidatePage: Equatable {
    static let defaultPageSize = maximumPageSize
    static let minimumPageSize = 100
    static let maximumPageSize = 2_000

    let items: [ClipboardHistoryItem]
    let nextCursor: SearchCandidateCursor?

    static func clampedPageSize(_ requestedPageSize: Int) -> Int {
        min(max(requestedPageSize, minimumPageSize), maximumPageSize)
    }
}
