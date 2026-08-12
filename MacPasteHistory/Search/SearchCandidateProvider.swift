import Foundation

protocol SearchCandidateProviding: Sendable {
    func candidates(for request: SearchCandidateRequest) async throws -> [ClipboardHistoryItem]
}

protocol SearchRecallCandidateProviding: Sendable {
    func indexedCandidates(for request: SearchCandidateRequest) async throws -> [ClipboardHistoryItem]
    func compatibilityCandidates(
        for request: SearchCandidateRequest,
        limit: Int
    ) async throws -> [ClipboardHistoryItem]
}

actor SearchCandidateProvider: SearchCandidateProviding, SearchRecallCandidateProviding {
    private let databaseURL: URL

    init(databaseURL: URL) {
        self.databaseURL = databaseURL
    }

    func candidates(for request: SearchCandidateRequest) throws -> [ClipboardHistoryItem] {
        try indexedCandidates(for: request)
    }

    func indexedCandidates(for request: SearchCandidateRequest) throws -> [ClipboardHistoryItem] {
        let readConnection = try DatabaseConnection(databaseURL: databaseURL, mode: .readOnly)
        defer { try? readConnection.close() }
        let repository = ClipboardHistoryRepository(database: readConnection)
        return try repository.fetchIndexedSearchCandidates(request: request)
    }

    func compatibilityCandidates(
        for request: SearchCandidateRequest,
        limit: Int
    ) throws -> [ClipboardHistoryItem] {
        let compatibilityRequest = SearchCandidateRequest(
            parsedQuery: request.parsedQuery,
            storageContentType: request.storageContentType,
            sourceFilter: request.sourceFilter,
            timeRange: request.timeRange,
            favoritesOnly: request.favoritesOnly,
            limit: min(max(limit, 1), 500)
        )
        let readConnection = try DatabaseConnection(databaseURL: databaseURL, mode: .readOnly)
        defer { try? readConnection.close() }
        let repository = ClipboardHistoryRepository(database: readConnection)
        return try repository.fetchSearchCandidates(request: compatibilityRequest)
    }
}
