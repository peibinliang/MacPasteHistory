import XCTest

@testable import MacPasteHistory

final class FTSQueryAnalyzerTests: XCTestCase {
    private let analyzer = FTSQueryAnalyzer()

    func testOneAndTwoCharacterTerms_shouldRequireFallbackWithoutIndexedRecall() {
        for term in ["a", "ab", "中", "中文"] {
            let analysis = analyzer.analyze(terms: [term])

            XCTAssertFalse(analysis.canUseIndexedRecall, term)
            XCTAssertTrue(analysis.requiresCompatibilityFallback, term)
            XCTAssertTrue(analysis.reasons.contains(.tooShort), term)
        }
    }

    func testPlainLatinTrigrams_shouldBeClassifiedAsCompleteIndexedLiterals() {
        for term in ["abc", "alphabet", "ABC123"] {
            let analysis = analyzer.analyze(terms: [term])

            XCTAssertTrue(analysis.canUseIndexedRecall, term)
            XCTAssertFalse(analysis.requiresCompatibilityFallback, term)
            XCTAssertTrue(analysis.compatibilityTerms.isEmpty, term)
            XCTAssertEqual(analysis.indexedTerms.count, 1, term)
        }
    }

    func testChineseAndMixedScriptTerms_shouldUnionIndexedRecallWithFallback() {
        let fixtures: [(String, FTSCompatibilityReason)] = [
            ("中文搜索", .scriptUncertain),
            ("abc中文", .mixedScript),
            ("中文abc", .mixedScript)
        ]

        for (term, reason) in fixtures {
            let analysis = analyzer.analyze(terms: [term])

            XCTAssertTrue(analysis.canUseIndexedRecall, term)
            XCTAssertTrue(analysis.requiresCompatibilityFallback, term)
            XCTAssertTrue(analysis.reasons.contains(reason), term)
        }
    }

    func testEmojiAndSymbols_shouldUseFallbackWithoutAssumingTokenizerCompleteness() {
        for term in ["👨‍👩‍👧‍👦", "😀😀😀", "✅done"] {
            let analysis = analyzer.analyze(terms: [term])

            XCTAssertTrue(analysis.requiresCompatibilityFallback, term)
            XCTAssertTrue(analysis.reasons.contains(.emojiOrSymbol), term)
        }
    }

    func testNormalizationSensitiveTerms_shouldPreserveMatcherNormalizationViaFallback() {
        for term in ["Cafe\u{301}", "Café", "Ａlpha"] {
            let analysis = analyzer.analyze(terms: [term])

            XCTAssertTrue(analysis.requiresCompatibilityFallback, term)
            XCTAssertTrue(analysis.reasons.contains(.normalizationSensitive), term)
            XCTAssertFalse(analysis.normalizedTerms.first?.isEmpty ?? true, term)
            XCTAssertTrue(analysis.indexedTerms.isEmpty, term)
            XCTAssertFalse(analysis.canUseIndexedRecall, term)
        }
    }

    func testNormalizationSensitiveTermAlongsideSafeTerm_shouldIndexOnlySafeTerm() {
        for sensitiveTerm in ["Cafe\u{301}", "Café", "Ａlpha"] {
            let analysis = analyzer.analyze(terms: [sensitiveTerm, "archive"])

            XCTAssertEqual(analysis.indexedTerms, ["archive"], sensitiveTerm)
            XCTAssertTrue(analysis.canUseIndexedRecall, sensitiveTerm)
            XCTAssertTrue(analysis.requiresCompatibilityFallback, sensitiveTerm)
        }
    }

    func testAnyUncertainTerm_shouldMakeTheWholeANDQueryUseCompatibilityUnion() {
        let analysis = analyzer.analyze(terms: ["indexed", "中文", "xy"])

        XCTAssertTrue(analysis.canUseIndexedRecall)
        XCTAssertTrue(analysis.requiresCompatibilityFallback)
        XCTAssertEqual(analysis.normalizedTerms.count, 3)
        XCTAssertEqual(analysis.indexedTerms, ["indexed"])
        XCTAssertEqual(analysis.compatibilityTerms.count, 2)
    }
}
