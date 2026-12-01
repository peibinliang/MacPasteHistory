import XCTest

@testable import MacPasteHistory

final class SearchSuggestionProviderTests: XCTestCase {
    private let provider = SearchSuggestionProvider(
        sourceOptions: [
            HistorySourceOption(appName: "Terminal", bundleID: "com.apple.Terminal"),
            HistorySourceOption(appName: "Visual Studio Code", bundleID: "com.microsoft.VSCode")
        ]
    )

    func testSuggestions_offerStructuredPrefixesTypesAndFavoriteValues() {
        XCTAssertEqual(provider.suggestions(for: "a").map(\.replacement), ["app:"])
        XCTAssertEqual(provider.suggestions(for: "ap").map(\.replacement), ["app:"])
        XCTAssertEqual(
            provider.suggestions(for: "type:").map(\.replacement),
            ["type:text", "type:image", "type:json", "type:url", "type:base64", "type:jwt", "type:timestamp", "type:sql", "type:shell"]
        )
        XCTAssertEqual(provider.suggestions(for: "fav:").map(\.replacement), ["fav:true", "fav:false"])
    }

    func testSuggestions_filterSourcesOfferDateValuesAndApplyOnlyTheActiveRange() throws {
        XCTAssertEqual(provider.suggestions(for: "app:v").map(\.replacement), ["app:\"Visual Studio Code\""])
        let sourceSuggestion = try XCTUnwrap(provider.suggestions(for: "app:v").first)
        let parsed = SearchQueryParser().parse(sourceSuggestion.applying(to: "app:v").text)
        XCTAssertEqual(parsed.app, "Visual Studio Code")
        XCTAssertTrue(parsed.terms.isEmpty)
        XCTAssertEqual(
            provider.suggestions(for: "before:").map(\.replacement),
            ["before:1d", "before:7d", "before:30d", "before:YYYY-MM-DD"]
        )

        let suggestion = try XCTUnwrap(provider.suggestions(for: "docker ap").first)
        let accepted = suggestion.applying(to: "docker ap")
        XCTAssertEqual(accepted.text, "docker app:")
        XCTAssertEqual(accepted.cursorOffset, 11)
    }

    func testSuggestions_sortSourcesCaseInsensitivelyAndLimitVisibleResults() {
        let manySources = (0..<12).map {
            HistorySourceOption(appName: "App \(12 - $0)", bundleID: "com.example.\($0)")
        }
        let limitedProvider = SearchSuggestionProvider(sourceOptions: manySources)

        let suggestions = limitedProvider.suggestions(for: "app:")

        XCTAssertEqual(suggestions.count, 10)
        XCTAssertEqual(suggestions.first?.replacement, "app:\"App 1\"")
    }

    func testSuggestions_offerTagPrefixAndPersistedUnicodeTagNamesWithSafeQuoting() throws {
        let provider = SearchSuggestionProvider(
            sourceOptions: [],
            tagNames: ["繁體", "Team \"Alpha\"\\Docs", "ＣＡＦÉ"]
        )

        XCTAssertEqual(provider.suggestions(for: "t").map(\.replacement), ["tag:"])
        XCTAssertEqual(provider.suggestions(for: "ta").map(\.replacement), ["tag:"])
        XCTAssertEqual(provider.suggestions(for: "tag:繁").map(\.replacement), ["tag:繁體"])
        XCTAssertEqual(
            provider.suggestions(for: "tag:team").map(\.replacement),
            [#"tag:"Team \"Alpha\"\\Docs""#]
        )

        let suggestion = try XCTUnwrap(provider.suggestions(for: "docker tag:team").first)
        let accepted = suggestion.applying(to: "docker tag:team")
        XCTAssertEqual(accepted.text, #"docker tag:"Team \"Alpha\"\\Docs""#)
        XCTAssertEqual(SearchQueryParser().parse(accepted.text).tags.map(\.displayValue), ["Team \"Alpha\"\\Docs"])
    }
}
