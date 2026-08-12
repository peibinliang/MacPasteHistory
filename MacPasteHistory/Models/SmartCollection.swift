import Foundation

struct SmartCollection: Equatable, Sendable {
    static let maximumCount = 100
    static let supportedQueryVersion = 1

    let id: Int64
    let name: String
    let normalizedNameKey: String
    let query: String
    let queryVersion: Int
    let sortOrder: Int
    let createdAt: Date
    let updatedAt: Date
}

enum SmartCollectionRepositoryError: Error, Equatable {
    case invalidName
    case invalidQuery
    case duplicateName
    case collectionLimitReached
    case unsupportedQueryVersion(Int)
    case collectionNotFound(Int64)
    case invalidReorder
}
