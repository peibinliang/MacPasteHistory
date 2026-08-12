import XCTest
@testable import MacPasteHistory

final class SearchCandidateSQLBuilderV2Tests: XCTestCase {
    func testBuildIndexed_shouldBindMATCHExpressionAndNeverInterpolateKeywordOrTag() throws {
        let keyword = #"say "hello" OR searchable_text:*"#
        let tag = #"'); DROP TABLE tags; --"#
        let request = SearchCandidateRequest(
            parsedQuery: SearchQueryParser().parse("\(quoted(keyword)) tag:\(quoted(tag))"),
            storageContentType: .text,
            sourceFilter: .all,
            timeRange: .all,
            favoritesOnly: false,
            limit: 500
        )

        let query = try SearchCandidateSQLBuilderV2().buildIndexed(request: request)

        XCTAssertTrue(query.sql.contains("clipboard_history_fts MATCH ?"))
        XCTAssertTrue(query.sql.contains("tags.normalized_key = ?"))
        XCTAssertFalse(query.sql.contains(keyword))
        XCTAssertFalse(query.sql.contains(tag))
        XCTAssertTrue(query.bindings.contains(.text(try FTSLiteralQueryEncoder.encode(terms: [keyword]))))
        XCTAssertTrue(query.bindings.contains(.text(try UnicodeIdentityNormalizer.tagName(tag).normalizedKey)))
    }

    func testBuildIndexed_shouldKeepAllStructuredFiltersAsRelationalIntersections() throws {
        let referenceDate = Date(timeIntervalSince1970: 1_800_000_000)
        let request = SearchCandidateRequest(
            parsedQuery: SearchQueryParser(now: { referenceDate }).parse(
                "needle type:json app:Terminal fav:true after:30d before:1d tag:Work"
            ),
            storageContentType: .text,
            sourceFilter: HistoryQuery.SourceFilter(appName: "Terminal", bundleID: "com.apple.Terminal"),
            timeRange: .all,
            favoritesOnly: true,
            limit: 500
        )

        let query = try SearchCandidateSQLBuilderV2(now: { referenceDate }).buildIndexed(request: request)

        XCTAssertTrue(query.sql.contains("clipboard_history_fts MATCH ?"))
        XCTAssertTrue(query.sql.contains("content_type = ?"))
        XCTAssertTrue(query.sql.contains("effective_type") || query.sql.contains("user_override_type"))
        XCTAssertTrue(query.sql.contains("source_app"))
        XCTAssertTrue(query.sql.contains("source_bundle_id"))
        XCTAssertTrue(query.sql.contains("is_favorite = 1"))
        XCTAssertTrue(query.sql.contains("julianday(last_captured_at)"))
        XCTAssertTrue(query.sql.contains("history_tags"))
        XCTAssertTrue(query.sql.contains("tags.normalized_key = ?"))
    }

    func testBuildIndexed_shouldNotReintroduceFormerFiveHundredCandidateLimit() throws {
        let request = SearchCandidateRequest(
            parsedQuery: SearchQueryParser().parse("complete-recall"),
            storageContentType: nil,
            sourceFilter: .all,
            timeRange: .all,
            favoritesOnly: false,
            limit: 500
        )

        let query = try SearchCandidateSQLBuilderV2().buildIndexed(request: request)

        XCTAssertFalse(query.sql.contains("LIMIT ?"))
        XCTAssertFalse(query.bindings.contains(.integer(500)))
    }

    private func quoted(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }
}
