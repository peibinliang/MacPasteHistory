import Foundation

struct HistoryTag: Hashable, Identifiable, Sendable {
    let id: Int64
    let name: String
    let normalizedKey: String
    let createdAt: Date
    let updatedAt: Date
}

enum HistoryTagRepositoryError: Error, Equatable {
    case historyNotFound
    case tagNotFound
    case nameConflict
    case associationLimitExceeded(maximum: Int)
}
