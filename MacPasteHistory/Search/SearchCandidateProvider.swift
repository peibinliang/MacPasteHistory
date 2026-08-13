import Foundation
import SQLite3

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
    private let configuredSearchV2Capability: SearchV2Capability?

    init(
        databaseURL: URL,
        searchV2Capability: SearchV2Capability? = nil
    ) {
        self.databaseURL = databaseURL
        configuredSearchV2Capability = searchV2Capability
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
        guard try searchV2Capability(database: readConnection) == .available else {
            let candidates = try repository.fetchSearchCandidates(
                request: boundedCompatibilityRequest(for: request, limit: request.limit)
            )
            return relationalPage(from: candidates, after: cursor, pageSize: pageSize)
        }
        guard request.parsedQuery.terms.isEmpty == false else {
            return try repository.fetchSearchCandidatePage(
                request: request,
                after: cursor,
                pageSize: pageSize
            )
        }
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
        let compatibilityRequest = boundedCompatibilityRequest(for: request, limit: limit)
        let readConnection = try DatabaseConnection(databaseURL: databaseURL, mode: .readOnly)
        defer { try? readConnection.close() }
        let repository = ClipboardHistoryRepository(database: readConnection)
        return try repository.fetchSearchCandidates(request: compatibilityRequest)
    }

    private func boundedCompatibilityRequest(
        for request: SearchCandidateRequest,
        limit: Int
    ) -> SearchCandidateRequest {
        SearchCandidateRequest(
            parsedQuery: request.parsedQuery,
            storageContentType: request.storageContentType,
            sourceFilter: request.sourceFilter,
            timeRange: request.timeRange,
            favoritesOnly: request.favoritesOnly,
            limit: min(max(limit, 1), 500)
        )
    }

    private func searchV2Capability(database: DatabaseConnection) throws -> SearchV2Capability {
        if let configuredSearchV2Capability {
            return configuredSearchV2Capability
        }

        let statement = try database.prepare(
            """
            SELECT 1
            FROM schema_migrations
            WHERE version = 7
              AND EXISTS (
                  SELECT 1
                  FROM sqlite_schema
                  WHERE type = 'table' AND name = 'clipboard_history_fts'
              )
            LIMIT 1;
            """
        )
        defer { sqlite3_finalize(statement) }

        switch sqlite3_step(statement) {
        case SQLITE_ROW:
            return .available
        case SQLITE_DONE:
            return .unavailable
        default:
            throw DatabaseError.stepFailed(database.lastErrorMessage)
        }
    }

    private func relationalPage(
        from candidates: [ClipboardHistoryItem],
        after cursor: SearchCandidateCursor?,
        pageSize: Int
    ) -> SearchCandidatePage {
        let startIndex: Int
        if let cursor {
            guard let cursorIndex = candidates.firstIndex(where: { item in
                item.id == cursor.id && item.displayDate == cursor.lastCapturedAt
            }) else {
                return SearchCandidatePage(items: [], nextCursor: nil)
            }
            startIndex = candidates.index(after: cursorIndex)
        } else {
            startIndex = candidates.startIndex
        }
        let clampedPageSize = SearchCandidatePage.clampedPageSize(pageSize)
        let pageItems = Array(candidates[startIndex...].prefix(clampedPageSize))
        guard candidates.distance(from: startIndex, to: candidates.endIndex) > clampedPageSize,
              let lastItem = pageItems.last else {
            return SearchCandidatePage(items: pageItems, nextCursor: nil)
        }
        return SearchCandidatePage(
            items: pageItems,
            nextCursor: SearchCandidateCursor(
                lastCapturedAt: lastItem.displayDate,
                id: lastItem.id
            )
        )
    }
}
