import Foundation

enum SearchError: LocalizedError, Equatable, Sendable {
    case invalidQuery
    case databasePrepare
    case databaseBind
    case databaseExecution
    case cancelled
    case unknown

    var errorDescription: String? {
        switch self {
        case .invalidQuery:
            return "Invalid search query."
        case .databasePrepare:
            return "Search database preparation failed."
        case .databaseBind:
            return "Search database binding failed."
        case .databaseExecution:
            return "Search index execution failed."
        case .cancelled:
            return "Search was cancelled."
        case .unknown:
            return "Search is temporarily unavailable."
        }
    }

    fileprivate var logCategory: String {
        switch self {
        case .invalidQuery:
            return "invalid_query"
        case .databasePrepare:
            return "database_prepare"
        case .databaseBind:
            return "database_bind"
        case .databaseExecution:
            return "database_execution"
        case .cancelled:
            return "cancelled"
        case .unknown:
            return "unknown"
        }
    }
}

protocol SearchErrorLogging: Sendable {
    func log(category: SearchError, candidateCount: Int) async
}

actor DefaultSearchErrorLogger: SearchErrorLogging {
    private let logger = Logger(category: "Search")

    func log(category: SearchError, candidateCount: Int) {
        logger.error(
            "Search failed, category: \(category.logCategory), candidate count: \(max(candidateCount, 0))"
        )
    }
}

private enum SearchCoordinatorCandidateSource: Sendable {
    case legacy(any SearchCandidateProviding)
    case phased(any SearchRecallCandidateProviding)
}

protocol SearchCoordinating: Sendable {
    func immediateResults(input: String, loadedItems: [ClipboardHistoryItem], filters: SearchUIFilters) async -> SearchResponse
    func immediateResults(
        input: String,
        loadedItems: [ClipboardHistoryItem],
        currentTagRevision: UInt64,
        filters: SearchUIFilters
    ) async -> SearchResponse
    func search(input: String, loadedItems: [ClipboardHistoryItem], filters: SearchUIFilters) async -> SearchResponse
    func cancelCurrentSearch() async
}

extension SearchCoordinating {
    func immediateResults(
        input: String,
        loadedItems: [ClipboardHistoryItem],
        currentTagRevision: UInt64,
        filters: SearchUIFilters
    ) async -> SearchResponse {
        await immediateResults(input: input, loadedItems: loadedItems, filters: filters)
    }
}

protocol SearchSleeping: Sendable {
    func sleep(for delay: TimeInterval) async throws
}

struct SearchResponse: Equatable {
    let parsedQuery: ParsedSearchQuery
    let results: [RankedSearchResult]
    let isCurrent: Bool
    let errorDescription: String?
}

struct DefaultSearchSleeper: SearchSleeping {
    func sleep(for delay: TimeInterval) async throws {
        try await Task.sleep(for: .seconds(delay))
    }
}

actor SearchCoordinator: SearchCoordinating {
    private static let debounceDelay: TimeInterval = 0.15

    private let candidateSource: SearchCoordinatorCandidateSource
    private let parser: any SearchQueryParsing
    private let merger: SearchFilterMerger
    private let ranker: SearchRanker
    private let sleeper: any SearchSleeping
    private let errorLogger: any SearchErrorLogging
    private let queryAnalyzer: FTSQueryAnalyzer
    private let recallPlanner: SearchRecallPlanner
    private var generation = 0

    init(
        provider: any SearchCandidateProviding,
        parser: any SearchQueryParsing = SearchQueryParser(),
        merger: SearchFilterMerger = SearchFilterMerger(),
        ranker: SearchRanker = SearchRanker(),
        sleeper: any SearchSleeping = DefaultSearchSleeper(),
        errorLogger: any SearchErrorLogging = DefaultSearchErrorLogger()
    ) {
        self.candidateSource = .legacy(provider)
        self.parser = parser
        self.merger = merger
        self.ranker = ranker
        self.sleeper = sleeper
        self.errorLogger = errorLogger
        self.queryAnalyzer = FTSQueryAnalyzer()
        self.recallPlanner = SearchRecallPlanner()
    }

    init(
        recallProvider: any SearchRecallCandidateProviding,
        parser: any SearchQueryParsing = SearchQueryParser(),
        merger: SearchFilterMerger = SearchFilterMerger(),
        ranker: SearchRanker = SearchRanker(),
        sleeper: any SearchSleeping = DefaultSearchSleeper(),
        queryAnalyzer: FTSQueryAnalyzer = FTSQueryAnalyzer(),
        recallPlanner: SearchRecallPlanner = SearchRecallPlanner(),
        errorLogger: any SearchErrorLogging = DefaultSearchErrorLogger()
    ) {
        self.candidateSource = .phased(recallProvider)
        self.parser = parser
        self.merger = merger
        self.ranker = ranker
        self.sleeper = sleeper
        self.errorLogger = errorLogger
        self.queryAnalyzer = queryAnalyzer
        self.recallPlanner = recallPlanner
    }

    func immediateResults(
        input: String,
        loadedItems: [ClipboardHistoryItem],
        filters: SearchUIFilters
    ) async -> SearchResponse {
        await immediateResults(
            input: input,
            loadedItems: loadedItems,
            currentTagRevision: nil,
            filters: filters
        )
    }

    func immediateResults(
        input: String,
        loadedItems: [ClipboardHistoryItem],
        currentTagRevision: UInt64,
        filters: SearchUIFilters
    ) async -> SearchResponse {
        await immediateResults(
            input: input,
            loadedItems: loadedItems,
            currentTagRevision: Optional(currentTagRevision),
            filters: filters
        )
    }

    private func immediateResults(
        input: String,
        loadedItems: [ClipboardHistoryItem],
        currentTagRevision: UInt64?,
        filters: SearchUIFilters
    ) async -> SearchResponse {
        generation += 1
        let capturedGeneration = generation
        let parsedQuery: ParsedSearchQuery
        do {
            parsedQuery = try parser.parse(input)
        } catch {
            return await parserFailureResponse(error: error, generation: capturedGeneration)
        }
        let mergedFilters = merger.merge(parsedQuery: parsedQuery, controls: filters)
        if isInvalidTagOnly(parsedQuery) {
            return SearchResponse(
                parsedQuery: parsedQuery,
                results: [],
                isCurrent: true,
                errorDescription: "Invalid tag filter"
            )
        }
        if parsedQuery.tags.isEmpty == false,
           let currentTagRevision,
           loadedItems.contains(where: { $0.tagRevision != currentTagRevision }) {
            return SearchResponse(
                parsedQuery: parsedQuery,
                results: [],
                isCurrent: true,
                errorDescription: nil
            )
        }
        return SearchResponse(
            parsedQuery: parsedQuery,
            results: ranker.rank(
                items: loadedItems.filter { matches($0, parsedQuery: parsedQuery, filters: mergedFilters) },
                terms: parsedQuery.terms
            ),
            isCurrent: true,
            errorDescription: nil
        )
    }

    func search(
        input: String,
        loadedItems: [ClipboardHistoryItem],
        filters: SearchUIFilters
    ) async -> SearchResponse {
        generation += 1
        let capturedGeneration = generation
        let parsedQuery: ParsedSearchQuery
        do {
            parsedQuery = try parser.parse(input)
        } catch {
            return await parserFailureResponse(error: error, generation: capturedGeneration)
        }

        do {
            try await sleeper.sleep(for: Self.debounceDelay)
        } catch {
            return staleResponse(for: parsedQuery)
        }
        guard isCurrent(capturedGeneration) else {
            return staleResponse(for: parsedQuery)
        }

        do {
            let candidates: [ClipboardHistoryItem]
            switch candidateSource {
            case .legacy(let provider):
                let request = candidateRequest(
                    parsedQuery: parsedQuery,
                    filters: filters,
                    limit: SearchRecallPlanner.maximumCompatibilityLimit
                )
                candidates = try await provider.candidates(for: request)
                guard isCurrent(capturedGeneration) else {
                    return staleResponse(for: parsedQuery)
                }
            case .phased(let provider):
                let request = candidateRequest(
                    parsedQuery: parsedQuery,
                    filters: filters,
                    limit: Int(Int32.max)
                )
                let analysis = queryAnalyzer.analyze(terms: parsedQuery.terms)
                let plan = recallPlanner.plan(
                    for: analysis,
                    includeFuzzyCompatibility: true
                )
                candidates = try await phasedCandidates(
                    provider: provider,
                    request: request,
                    plan: plan,
                    generation: capturedGeneration
                )
                guard isCurrent(capturedGeneration) else {
                    return staleResponse(for: parsedQuery)
                }
            }
            guard isCurrent(capturedGeneration) else {
                return staleResponse(for: parsedQuery)
            }
            let results = ranker.rank(items: candidates, terms: parsedQuery.terms)
            guard isCurrent(capturedGeneration) else {
                return staleResponse(for: parsedQuery)
            }
            return SearchResponse(
                parsedQuery: parsedQuery,
                results: results,
                isCurrent: true,
                errorDescription: nil
            )
        } catch {
            guard isCurrent(capturedGeneration) else {
                return staleResponse(for: parsedQuery)
            }
            let searchError = mappedProviderError(error)
            await errorLogger.log(category: searchError, candidateCount: 0)
            guard isCurrent(capturedGeneration) else {
                return staleResponse(for: parsedQuery)
            }
            return SearchResponse(
                parsedQuery: parsedQuery,
                results: [],
                isCurrent: true,
                errorDescription: searchError.errorDescription
            )
        }
    }

    func cancelCurrentSearch() {
        generation += 1
    }

    private func candidateRequest(
        parsedQuery: ParsedSearchQuery,
        filters: SearchUIFilters,
        limit: Int
    ) -> SearchCandidateRequest {
        let mergedFilters = merger.merge(parsedQuery: parsedQuery, controls: filters)
        return SearchCandidateRequest(
            parsedQuery: parsedQuery,
            storageContentType: mergedFilters.storageContentType,
            sourceFilter: mergedFilters.sourceFilter,
            timeRange: mergedFilters.timeRange,
            favoritesOnly: mergedFilters.favoritesOnly,
            limit: limit
        )
    }

    private func phasedCandidates(
        provider: any SearchRecallCandidateProviding,
        request: SearchCandidateRequest,
        plan: SearchRecallPlan,
        generation capturedGeneration: Int
    ) async throws -> [ClipboardHistoryItem] {
        var indexedCandidates: [ClipboardHistoryItem] = []
        var compatibilityCandidates: [ClipboardHistoryItem] = []

        for phase in plan.phases {
            guard isCurrent(capturedGeneration) else {
                return []
            }
            switch phase {
            case .indexed(let terms):
                let indexedRequest = SearchCandidateRequest(
                    parsedQuery: request.parsedQuery.replacingTerms(terms),
                    storageContentType: request.storageContentType,
                    sourceFilter: request.sourceFilter,
                    timeRange: request.timeRange,
                    favoritesOnly: request.favoritesOnly,
                    limit: request.limit
                )
                indexedCandidates = try await pagedIndexedCandidates(
                    provider: provider,
                    request: indexedRequest,
                    generation: capturedGeneration
                )
            case .compatibility(let limit):
                let compatibilityRequest = SearchCandidateRequest(
                    parsedQuery: request.parsedQuery.replacingTerms([]),
                    storageContentType: request.storageContentType,
                    sourceFilter: request.sourceFilter,
                    timeRange: request.timeRange,
                    favoritesOnly: request.favoritesOnly,
                    limit: request.limit
                )
                compatibilityCandidates = try await provider.compatibilityCandidates(
                    for: compatibilityRequest,
                    limit: limit
                )
            }
            guard isCurrent(capturedGeneration) else {
                return []
            }
        }
        return recallPlanner.union(
            indexedCandidates: indexedCandidates,
            compatibilityCandidates: compatibilityCandidates
        )
    }

    private func pagedIndexedCandidates(
        provider: any SearchRecallCandidateProviding,
        request: SearchCandidateRequest,
        generation capturedGeneration: Int
    ) async throws -> [ClipboardHistoryItem] {
        var candidates: [ClipboardHistoryItem] = []
        var cursor: SearchCandidateCursor?
        repeat {
            guard isCurrent(capturedGeneration) else { return [] }
            let page = try await provider.indexedCandidatePage(
                for: request,
                after: cursor,
                pageSize: SearchCandidatePage.defaultPageSize
            )
            guard isCurrent(capturedGeneration) else { return [] }
            candidates.append(contentsOf: page.items)
            cursor = page.nextCursor
        } while cursor != nil
        return candidates
    }

    private func isCurrent(_ capturedGeneration: Int) -> Bool {
        Task.isCancelled == false && capturedGeneration == generation
    }

    private func staleResponse(for parsedQuery: ParsedSearchQuery) -> SearchResponse {
        SearchResponse(parsedQuery: parsedQuery, results: [], isCurrent: false, errorDescription: nil)
    }

    private func parserFailureResponse(error: Error, generation capturedGeneration: Int) async -> SearchResponse {
        let parsedQuery = emptyParsedQuery()
        guard isCurrent(capturedGeneration) else {
            return staleResponse(for: parsedQuery)
        }
        let searchError: SearchError = error is CancellationError ? .cancelled : .invalidQuery
        await errorLogger.log(category: searchError, candidateCount: 0)
        guard isCurrent(capturedGeneration) else {
            return staleResponse(for: parsedQuery)
        }
        return SearchResponse(
            parsedQuery: parsedQuery,
            results: [],
            isCurrent: true,
            errorDescription: searchError.errorDescription
        )
    }

    private func mappedProviderError(_ error: Error) -> SearchError {
        if error is CancellationError {
            return .cancelled
        }
        guard let databaseError = error as? DatabaseError else {
            return .unknown
        }
        switch databaseError {
        case .prepareFailed:
            return .databasePrepare
        case .bindFailed:
            return .databaseBind
        case .executeFailed, .stepFailed:
            return .databaseExecution
        case .openFailed, .invalidDate, .invalidInput:
            return .unknown
        }
    }

    private func emptyParsedQuery() -> ParsedSearchQuery {
        ParsedSearchQuery(
            rawInput: "",
            terms: [],
            app: nil,
            type: nil,
            favorite: nil,
            before: nil,
            after: nil,
            tokens: [],
            issues: []
        )
    }

    private func matches(
        _ item: ClipboardHistoryItem,
        parsedQuery: ParsedSearchQuery,
        filters: MergedSearchFilters
    ) -> Bool {
        guard filters.storageContentType == nil || item.contentType == filters.storageContentType else {
            return false
        }
        guard parsedQuery.type == nil || item.effectiveDetectedType == parsedQuery.type else {
            return false
        }
        if let favoriteFilter = filters.favoriteFilter, item.isFavorite != favoriteFilter {
            return false
        }
        guard sourceMatches(item, filter: filters.sourceFilter) else {
            return false
        }
        let itemTagKeys = Set(item.tags.map(\.normalizedKey))
        guard parsedQuery.tags.allSatisfy({ itemTagKeys.contains($0.normalizedKey) }) else {
            return false
        }

        let capturedAt = item.lastCapturedAt ?? item.createdAt
        if let after = parsedQuery.after, capturedAt < after {
            return false
        }
        if let before = parsedQuery.before, capturedAt > before {
            return false
        }
        guard parsedQuery.before == nil, parsedQuery.after == nil,
              let startDate = filters.timeRange.startDate else {
            return true
        }
        return capturedAt >= startDate
    }

    private func sourceMatches(_ item: ClipboardHistoryItem, filter: HistoryQuery.SourceFilter) -> Bool {
        guard filter.isAll == false else { return true }
        let sourceApp = item.sourceApp?.lowercased() ?? ""
        let sourceBundleID = item.sourceBundleID?.lowercased() ?? ""
        if let appName = filter.appName?.lowercased(), appName.isEmpty == false,
           sourceApp.contains(appName) == false, sourceBundleID.contains(appName) == false {
            return false
        }
        if let bundleID = filter.bundleID?.lowercased(), bundleID.isEmpty == false,
           sourceBundleID.contains(bundleID) == false {
            return false
        }
        return true
    }

    private func isInvalidTagOnly(_ query: ParsedSearchQuery) -> Bool {
        let hasInvalidTag = query.tokens.contains { token in
            guard case .invalid(prefix: "tag", value: _) = token.kind else { return false }
            return true
        }
        return hasInvalidTag
            && query.terms.isEmpty
            && query.tags.isEmpty
            && query.app == nil
            && query.type == nil
            && query.favorite == nil
            && query.before == nil
            && query.after == nil
    }
}
