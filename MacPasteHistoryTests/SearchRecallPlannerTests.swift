import XCTest

@testable import MacPasteHistory

final class SearchRecallPlannerTests: XCTestCase {
    func testPlanner_shouldChooseFallbackOnlyWhenNoStableTrigramExists() {
        let planner = SearchRecallPlanner(compatibilityLimit: 50)
        let analysis = FTSQueryAnalyzer().analyze(terms: ["xy"])

        let plan = planner.plan(for: analysis, includeFuzzyCompatibility: true)

        XCTAssertEqual(plan.phases, [.compatibility(limit: 50)])
    }

    func testPlanner_shouldUseIndexedOnlyForCompleteLatinWhenFuzzyCompatibilityIsDisabled() {
        let planner = SearchRecallPlanner(compatibilityLimit: 50)
        let analysis = FTSQueryAnalyzer().analyze(terms: ["alphabet"])

        let plan = planner.plan(for: analysis, includeFuzzyCompatibility: false)

        XCTAssertEqual(plan.phases, [.indexed(terms: analysis.indexedTerms)])
    }

    func testPlanner_shouldAddBoundedFallbackForFuzzyOnlyMatches() {
        let planner = SearchRecallPlanner(compatibilityLimit: 50)
        let analysis = FTSQueryAnalyzer().analyze(terms: ["alphabet"])

        let plan = planner.plan(for: analysis, includeFuzzyCompatibility: true)

        XCTAssertEqual(
            plan.phases,
            [.indexed(terms: analysis.indexedTerms), .compatibility(limit: 50)]
        )
    }

    func testPlanner_shouldUnionIndexedAndFallbackForUnicodeUncertainty() {
        let planner = SearchRecallPlanner(compatibilityLimit: 50)
        let analysis = FTSQueryAnalyzer().analyze(terms: ["中文搜索"])

        let plan = planner.plan(for: analysis, includeFuzzyCompatibility: false)

        XCTAssertEqual(
            plan.phases,
            [.indexed(terms: analysis.indexedTerms), .compatibility(limit: 50)]
        )
    }

    func testCompatibilityLimit_shouldBePositiveAndNeverExceedFrozenMaximum() {
        XCTAssertEqual(SearchRecallPlanner(compatibilityLimit: 0).compatibilityLimit, 1)
        XCTAssertEqual(
            SearchRecallPlanner(compatibilityLimit: 50_000).compatibilityLimit,
            SearchRecallPlanner.maximumCompatibilityLimit
        )
        XCTAssertEqual(SearchRecallPlanner.maximumCompatibilityLimit, 500)
    }

    func testUnion_shouldDeduplicateByHistoryIDAndBoundOnlyFallbackCandidates() {
        let planner = SearchRecallPlanner(compatibilityLimit: 3)
        let indexed = (1...600).map { item(id: Int64($0), text: "indexed \($0)") }
        let fallback = [
            item(id: 600, text: "duplicate"),
            item(id: 601, text: "fallback one"),
            item(id: 602, text: "fallback two"),
            item(id: 603, text: "outside fallback bound")
        ]

        let union = planner.union(indexedCandidates: indexed, compatibilityCandidates: fallback)

        XCTAssertEqual(union.count, 602)
        XCTAssertEqual(union.filter { $0.id == 600 }.count, 1)
        XCTAssertEqual(union.suffix(2).map(\.id), [601, 602])
        XCTAssertFalse(union.contains { $0.id == 603 })
    }

    func testUnionThenExistingRanker_shouldPreserveMatcherAndVisibleOrdering() {
        let planner = SearchRecallPlanner(compatibilityLimit: 10)
        let ranker = SearchRanker(now: { Date(timeIntervalSince1970: 1_750_000_000) })
        let exact = item(id: 1, text: "alpha")
        let prefix = item(id: 2, text: "alphabet")
        let fuzzy = item(id: 3, text: "alphi")
        let unrelated = item(id: 4, text: "unrelated")

        let union = planner.union(
            indexedCandidates: [prefix, exact],
            compatibilityCandidates: [exact, fuzzy, unrelated]
        )
        let actual = ranker.rank(items: union, terms: ["alpha"])
        let unchangedBaseline = ranker.rank(
            items: [prefix, exact, fuzzy, unrelated],
            terms: ["alpha"]
        )

        XCTAssertEqual(actual, unchangedBaseline)
        XCTAssertEqual(actual.map(\.item.id), [exact.id, prefix.id, fuzzy.id])
    }

    private func item(id: Int64, text: String) -> ClipboardHistoryItem {
        ClipboardHistoryItem(
            id: id,
            contentType: .text,
            textContent: text,
            filePath: nil,
            thumbnailPath: nil,
            sourceApp: nil,
            sourceBundleID: nil,
            contentHash: "recall-\(id)",
            textLength: text.count,
            fileSize: nil,
            imageWidth: nil,
            imageHeight: nil,
            imageFormat: nil,
            isFavorite: false,
            isSensitive: false,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000),
            searchableText: text
        )
    }
}
