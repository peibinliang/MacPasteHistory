import Foundation

protocol SearchCandidateProviding: Sendable {
    func candidates(for request: SearchCandidateRequest) async throws -> [ClipboardHistoryItem]
}

protocol SearchRecallCandidateProviding: Sendable {
    func indexedCandidates(for request: SearchCandidateRequest) async throws -> [ClipboardHistoryItem]
    func indexedCandidatePage(
        for request: SearchCandidateRequest,
        after cursor: SearchCandidateCursor?,
        pageSize: Int
    ) async throws -> SearchCandidatePage
    func compatibilityCandidates(
        for request: SearchCandidateRequest,
        limit: Int
    ) async throws -> [ClipboardHistoryItem]
}

extension SearchRecallCandidateProviding {
    func indexedCandidatePage(
        for request: SearchCandidateRequest,
        after cursor: SearchCandidateCursor?,
        pageSize: Int
    ) async throws -> SearchCandidatePage {
        guard cursor == nil else {
            return SearchCandidatePage(items: [], nextCursor: nil)
        }
        return SearchCandidatePage(
            items: try await indexedCandidates(for: request),
            nextCursor: nil
        )
    }
}

actor SearchCandidateProvider: SearchCandidateProviding, SearchRecallCandidateProviding {
    private let databaseURL: URL

    init(databaseURL: URL) {
        self.databaseURL = databaseURL
    }

    func candidates(for request: SearchCandidateRequest) async throws -> [ClipboardHistoryItem] {
        try await indexedCandidates(for: request)
    }

    func indexedCandidates(for request: SearchCandidateRequest) async throws -> [ClipboardHistoryItem] {
        guard request.parsedQuery.terms.isEmpty == false else {
            let readConnection = try DatabaseConnection(databaseURL: databaseURL, mode: .readOnly)
            defer { try? readConnection.close() }
            let repository = ClipboardHistoryRepository(database: readConnection)
            return try repository.fetchIndexedSearchCandidates(request: request)
        }

        var candidates: [ClipboardHistoryItem] = []
        var cursor: SearchCandidateCursor?
        repeat {
            try Task.checkCancellation()
            let page = try await indexedCandidatePage(
                for: request,
                after: cursor,
                pageSize: SearchCandidatePage.defaultPageSize
            )
            candidates.append(contentsOf: page.items)
            cursor = page.nextCursor
        } while cursor != nil
        return candidates
    }

    func indexedCandidatePage(
        for request: SearchCandidateRequest,
        after cursor: SearchCandidateCursor?,
        pageSize: Int
    ) async throws -> SearchCandidatePage {
        let readConnection = try DatabaseConnection(databaseURL: databaseURL, mode: .readOnly)
        defer { try? readConnection.close() }
        let repository = ClipboardHistoryRepository(database: readConnection)
        return try repository.fetchIndexedSearchCandidatePage(
            request: request,
            after: cursor,
            pageSize: pageSize
        )
    }

    func compatibilityCandidates(
        for request: SearchCandidateRequest,
        limit: Int
    ) async throws -> [ClipboardHistoryItem] {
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
