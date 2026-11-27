import Foundation

struct SearchCandidateSQLBuilderV2 {
    private let now: () -> Date

    init(now: @escaping () -> Date = Date.init) {
        self.now = now
    }

    func buildIndexed(request: SearchCandidateRequest) throws -> SearchCandidateSQL {
        try buildIndexed(request: request, cursor: nil, fetchLimit: nil)
    }

    func buildIndexedPage(
        request: SearchCandidateRequest,
        after cursor: SearchCandidateCursor?,
        pageSize: Int
    ) throws -> SearchCandidateSQL {
        let clampedPageSize = SearchCandidatePage.clampedPageSize(pageSize)
        return try buildIndexed(
            request: request,
            cursor: cursor,
            fetchLimit: clampedPageSize + 1
        )
    }

    private func buildIndexed(
        request: SearchCandidateRequest,
        cursor: SearchCandidateCursor?,
        fetchLimit: Int?
    ) throws -> SearchCandidateSQL {
        var conditions = [
            "id IN (SELECT rowid FROM clipboard_history_fts WHERE clipboard_history_fts MATCH ?)"
        ]
        var bindings: [SearchCandidateSQLBinding] = [
            .text(try FTSLiteralQueryEncoder.encode(terms: request.parsedQuery.terms))
        ]

        if let storageContentType = request.storageContentType {
            conditions.append("content_type = ?")
            bindings.append(.text(storageContentType.rawValue))
        }
        if let type = request.parsedQuery.type, type != .image {
            conditions.append("\(Self.effectiveTypeExpression) = ?")
            bindings.append(.text(type.rawValue))
        }
        if let favoriteFilter = request.favoriteFilter {
            conditions.append("is_favorite = \(favoriteFilter ? 1 : 0)")
        }
        appendDateConditions(for: request, to: &conditions, bindings: &bindings)
        appendSourceCondition(for: request, to: &conditions, bindings: &bindings)
        appendTagConditions(for: request.parsedQuery.tags, to: &conditions, bindings: &bindings)
        appendCursorCondition(cursor, to: &conditions, bindings: &bindings)

        let limitClause: String
        if let fetchLimit {
            limitClause = "LIMIT ?"
            bindings.append(.integer(fetchLimit))
        } else {
            limitClause = ""
        }

        return SearchCandidateSQL(
            sql: """
            \(ClipboardHistoryRepository.selectHistorySQL)
            WHERE \(conditions.joined(separator: " AND "))
            ORDER BY last_captured_at DESC, id DESC
            \(limitClause);
            """,
            bindings: bindings
        )
    }

    private func appendCursorCondition(
        _ cursor: SearchCandidateCursor?,
        to conditions: inout [String],
        bindings: inout [SearchCandidateSQLBinding]
    ) {
        guard let cursor else { return }
        conditions.append("(last_captured_at < ? OR (last_captured_at = ? AND id < ?))")
        if let rawLastCapturedAt = cursor.rawLastCapturedAt {
            bindings.append(.text(rawLastCapturedAt))
            bindings.append(.text(rawLastCapturedAt))
        } else {
            bindings.append(.date(cursor.lastCapturedAt))
            bindings.append(.date(cursor.lastCapturedAt))
        }
        bindings.append(.integer(Int(cursor.id)))
    }

    private func appendDateConditions(
        for request: SearchCandidateRequest,
        to conditions: inout [String],
        bindings: inout [SearchCandidateSQLBinding]
    ) {
        if let after = request.parsedQuery.after {
            conditions.append("julianday(last_captured_at) >= julianday(?)")
            bindings.append(.date(after))
        }
        if let before = request.parsedQuery.before {
            conditions.append("julianday(last_captured_at) <= julianday(?)")
            bindings.append(.date(before))
        }
        guard request.parsedQuery.before == nil,
              request.parsedQuery.after == nil,
              let startDate = timeRangeStartDate(for: request.timeRange) else {
            return
        }
        conditions.append("julianday(last_captured_at) >= julianday(?)")
        bindings.append(.date(startDate))
    }

    private func appendSourceCondition(
        for request: SearchCandidateRequest,
        to conditions: inout [String],
        bindings: inout [SearchCandidateSQLBinding]
    ) {
        guard request.sourceFilter.isAll == false else { return }
        var sourceConditions: [String] = []
        if let appName = request.sourceFilter.appName, appName.isEmpty == false {
            sourceConditions.append("LOWER(COALESCE(source_app, '')) LIKE LOWER(?)")
            sourceConditions.append("LOWER(COALESCE(source_bundle_id, '')) LIKE LOWER(?)")
            bindings.append(.text("%\(appName)%"))
            bindings.append(.text("%\(appName)%"))
        }
        if let bundleID = request.sourceFilter.bundleID, bundleID.isEmpty == false {
            sourceConditions.append("LOWER(COALESCE(source_bundle_id, '')) LIKE LOWER(?)")
            bindings.append(.text("%\(bundleID)%"))
        }
        if sourceConditions.isEmpty == false {
            conditions.append("(\(sourceConditions.joined(separator: " OR ")))")
        }
    }

    private func appendTagConditions(
        for tags: [UnicodeIdentity],
        to conditions: inout [String],
        bindings: inout [SearchCandidateSQLBinding]
    ) {
        for tag in tags {
            conditions.append(
                """
                EXISTS (
                    SELECT 1 FROM history_tags
                    JOIN tags ON tags.id = history_tags.tag_id
                    WHERE history_tags.history_id = clipboard_history.id
                      AND tags.normalized_key = ?
                )
                """
            )
            bindings.append(.text(tag.normalizedKey))
        }
    }

    private func timeRangeStartDate(for range: HistoryQuery.TimeRange) -> Date? {
        let calendar = Calendar.current
        switch range {
        case .all:
            return nil
        case .today:
            return calendar.startOfDay(for: now())
        case .last7Days:
            return calendar.date(byAdding: .day, value: -7, to: now())
        case .last30Days:
            return calendar.date(byAdding: .day, value: -30, to: now())
        }
    }

    private static let effectiveTypeExpression =
        "COALESCE(user_override_type, detected_type, CASE WHEN content_type = 'image' THEN 'image' ELSE 'plainText' END)"
}
