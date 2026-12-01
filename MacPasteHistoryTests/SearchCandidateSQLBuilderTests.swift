import XCTest

@testable import MacPasteHistory

final class SearchCandidateSQLBuilderTests: XCTestCase {
    func testBuild_usesBoundValuesAndEffectiveTypeForStructuredFilters() {
        let referenceDate = Date(timeIntervalSince1970: 1_750_000_000)
        let request = request(
            input: "alpha O'Brien type:jwt app:Terminal fav:true before:7d after:30d",
            now: referenceDate,
            storageContentType: .text,
            sourceFilter: HistoryQuery.SourceFilter(appName: "Terminal", bundleID: "com.apple.Terminal"),
            timeRange: .last7Days,
            favoritesOnly: true,
            limit: 900
        )

        let query = SearchCandidateSQLBuilder(now: { referenceDate }).build(request: request)

        XCTAssertTrue(query.sql.contains("COALESCE(user_override_type, detected_type, CASE WHEN content_type = 'image' THEN 'image' ELSE 'plainText' END)"))
        XCTAssertTrue(query.sql.contains("last_captured_at"))
        XCTAssertTrue(query.sql.contains("LOWER(COALESCE(source_app, ''))"))
        XCTAssertTrue(query.sql.contains("LOWER(COALESCE(source_bundle_id, ''))"))
        XCTAssertTrue(query.sql.contains("CASE WHEN"))
        XCTAssertTrue(query.sql.contains("LIMIT ?"))
        XCTAssertFalse(query.sql.contains("O'Brien"))
        XCTAssertEqual(query.bindings.last, .integer(500))
        XCTAssertTrue(query.bindings.contains(.text("%O'Brien%")))
        XCTAssertTrue(query.bindings.contains(.text("jwt")))
        XCTAssertTrue(query.bindings.contains(.text("%Terminal%")))
    }

    func testBuild_ordersKeywordBucketsBeforeRecencyAndCapsRequestedLimit() throws {
        let query = SearchCandidateSQLBuilder().build(
            request: request(input: "needle", limit: 501)
        )

        let keywordBucketIndex = try XCTUnwrap(query.sql.range(of: "ORDER BY keyword_bucket ASC")).lowerBound
        let recencyIndex = try XCTUnwrap(query.sql.range(of: "last_captured_at DESC")).lowerBound

        XCTAssertLessThan(keywordBucketIndex, recencyIndex)
        XCTAssertEqual(query.bindings.last, .integer(500))
    }

    func testBuild_favoriteFalseFiltersOutFavorites() {
        let query = SearchCandidateSQLBuilder().build(
            request: request(input: "fav:false")
        )

        XCTAssertTrue(query.sql.contains("is_favorite = 0"))
    }

    func testBuild_tagFiltersUseOneBoundExistencePredicatePerDistinctNormalizedKey() {
        let query = SearchCandidateSQLBuilder().build(
            request: request(input: "tag:Cafe\u{301} tag:ＣＡＦÉ tag:中文")
        )

        XCTAssertEqual(query.sql.components(separatedBy: "EXISTS (").count - 1, 2)
        XCTAssertEqual(query.sql.components(separatedBy: "tags.normalized_key = ?").count - 1, 2)
        XCTAssertTrue(query.sql.contains("history_tags.history_id = clipboard_history.id"))
        XCTAssertTrue(query.bindings.contains(.text("café")))
        XCTAssertTrue(query.bindings.contains(.text("中文")))
        XCTAssertFalse(query.sql.contains("Café"))
        XCTAssertFalse(query.sql.contains("中文"))
    }

    func testBuild_invalidTagOnlyShouldFailClosedInsteadOfReturningUnfilteredHistory() {
        let query = SearchCandidateSQLBuilder().build(request: request(input: "tag:"))

        XCTAssertTrue(query.sql.contains("1 = 0"))
        XCTAssertEqual(query.bindings, [.integer(50)])
    }

    func testBuild_unterminatedQuotedTagShouldFailClosed() {
        let query = SearchCandidateSQLBuilder().build(request: request(input: "tag:\"unterminated"))

        XCTAssertTrue(query.sql.contains("1 = 0"))
        XCTAssertEqual(query.bindings, [.integer(50)])
    }

    func testBuildPage_withCursor_shouldUseCompositeKeysetAndClampFetchLimit() {
        let cursorDate = Date(timeIntervalSince1970: 1_740_000_000)
        let cursor = SearchCandidateCursor(lastCapturedAt: cursorDate, id: 42)

        let query = SearchCandidateSQLBuilder().buildPage(
            request: request(input: ""),
            after: cursor,
            pageSize: Int.max
        )

        XCTAssertTrue(query.sql.contains("last_captured_at < ? OR (last_captured_at = ? AND id < ?)"))
        XCTAssertEqual(
            query.bindings,
            [.date(cursorDate), .date(cursorDate), .integer(42), .integer(SearchCandidatePage.maximumPageSize + 1)]
        )
    }

    func testBuild_shouldBindStartDateForEachNonAllTimeRange() throws {
        let referenceDate = Date(timeIntervalSince1970: 1_750_000_000)
        let calendar = Calendar.current
        let cases: [(HistoryQuery.TimeRange, Date?)] = [
            (.today, calendar.startOfDay(for: referenceDate)),
            (.last7Days, calendar.date(byAdding: .day, value: -7, to: referenceDate)),
            (.last30Days, calendar.date(byAdding: .day, value: -30, to: referenceDate))
        ]

        for (timeRange, expectedStartDate) in cases {
            let query = SearchCandidateSQLBuilder(now: { referenceDate }).build(
                request: request(input: "", now: referenceDate, timeRange: timeRange)
            )

            XCTAssertTrue(query.sql.contains("julianday(last_captured_at) >= julianday(?)"))
            XCTAssertEqual(query.bindings, [.date(try XCTUnwrap(expectedStartDate)), .integer(50)])
        }

        let allTimeQuery = SearchCandidateSQLBuilder(now: { referenceDate }).build(
            request: request(input: "", now: referenceDate, timeRange: .all)
        )
        XCTAssertFalse(allTimeQuery.sql.contains("julianday(last_captured_at) >= julianday(?)"))
        XCTAssertEqual(allTimeQuery.bindings, [.integer(50)])
    }

    private func request(
        input: String,
        now: Date = Date(timeIntervalSince1970: 1_750_000_000),
        storageContentType: ClipboardContentType? = nil,
        sourceFilter: HistoryQuery.SourceFilter = .all,
        timeRange: HistoryQuery.TimeRange = .all,
        favoritesOnly: Bool = false,
        limit: Int = 50
    ) -> SearchCandidateRequest {
        SearchCandidateRequest(
            parsedQuery: SearchQueryParser(now: { now }).parse(input),
            storageContentType: storageContentType,
            sourceFilter: sourceFilter,
            timeRange: timeRange,
            favoritesOnly: favoritesOnly,
            limit: limit
        )
    }
}
