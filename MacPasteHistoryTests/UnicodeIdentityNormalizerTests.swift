import XCTest
@testable import MacPasteHistory

final class UnicodeIdentityNormalizerTests: XCTestCase {
    func testTagName_shouldTrimUnicodeWhitespaceComposeDisplayAndBuildCompatibilityCaseFoldedKey() throws {
        let composed = try UnicodeIdentityNormalizer.tagName("\u{3000}Cafe\u{301}\u{00A0}")
        let compatibility = try UnicodeIdentityNormalizer.tagName("ＣＡＦÉ")

        XCTAssertEqual(composed.displayValue, "Café")
        XCTAssertEqual(composed.normalizedKey, "café")
        XCTAssertEqual(compatibility.normalizedKey, composed.normalizedKey)
    }

    func testTagName_shouldTreatNonASCIICaseVariantsAsOneLocaleIndependentIdentity() throws {
        let uppercase = try UnicodeIdentityNormalizer.tagName("ТЕГ")
        let lowercase = try UnicodeIdentityNormalizer.tagName("тег")

        XCTAssertEqual(uppercase.normalizedKey, lowercase.normalizedKey)
    }

    func testTagName_shouldPreserveChineseTraditionalChineseAndEmojiDisplayValues() throws {
        let fixtures = ["中文", "繁體標籤", "👩🏽‍💻"]

        for fixture in fixtures {
            let identity = try UnicodeIdentityNormalizer.tagName(fixture)
            XCTAssertEqual(identity.displayValue, fixture)
            XCTAssertFalse(identity.normalizedKey.isEmpty)
        }
    }

    func testTagName_shouldAcceptOneAndThirtyTwoGraphemesButRejectThirtyThree() throws {
        XCTAssertEqual(try UnicodeIdentityNormalizer.tagName("👨‍👩‍👧‍👦").displayValue.count, 1)
        XCTAssertEqual(
            try UnicodeIdentityNormalizer.tagName(String(repeating: "標", count: 32)).displayValue.count,
            32
        )
        XCTAssertThrowsError(try UnicodeIdentityNormalizer.tagName(String(repeating: "標", count: 33))) {
            XCTAssertEqual($0 as? UnicodeIdentityValidationError, .tooLong(maximum: 32))
        }
    }

    func testCollectionName_shouldAcceptSixtyFourGraphemesButRejectSixtyFive() throws {
        XCTAssertEqual(
            try UnicodeIdentityNormalizer.collectionName(String(repeating: "📌", count: 64)).displayValue.count,
            64
        )
        XCTAssertThrowsError(
            try UnicodeIdentityNormalizer.collectionName(String(repeating: "📌", count: 65))
        ) {
            XCTAssertEqual($0 as? UnicodeIdentityValidationError, .tooLong(maximum: 64))
        }
    }

    func testCollectionName_shouldShareTagUnicodeIdentityContract() throws {
        let composed = try UnicodeIdentityNormalizer.collectionName(" Café ")
        let decomposedFullwidth = try UnicodeIdentityNormalizer.collectionName("Ｃafe\u{301}")

        XCTAssertEqual(composed.displayValue, "Café")
        XCTAssertEqual(decomposedFullwidth.displayValue, "Ｃafé")
        XCTAssertEqual(composed.normalizedKey, decomposedFullwidth.normalizedKey)
    }

    func testCollectionQuery_shouldTrimComposeAndEnforceOneToFiveHundredTwelveGraphemes() throws {
        XCTAssertEqual(try UnicodeIdentityNormalizer.collectionQuery("  tag:Cafe\u{301}  "), "tag:Café")
        XCTAssertEqual(
            try UnicodeIdentityNormalizer.collectionQuery(String(repeating: "查", count: 512)).count,
            512
        )
        XCTAssertThrowsError(
            try UnicodeIdentityNormalizer.collectionQuery(String(repeating: "查", count: 513))
        ) {
            XCTAssertEqual($0 as? UnicodeIdentityValidationError, .tooLong(maximum: 512))
        }
    }

    func testAllInputs_shouldRejectEmptyAndEmbeddedControlCharacters() {
        let emptyValues: [() throws -> Any] = [
            { try UnicodeIdentityNormalizer.tagName("\u{3000}\n") },
            { try UnicodeIdentityNormalizer.collectionName(" \t ") },
            { try UnicodeIdentityNormalizer.collectionQuery("\n") }
        ]
        for operation in emptyValues {
            XCTAssertThrowsError(try operation()) {
                XCTAssertEqual($0 as? UnicodeIdentityValidationError, .empty)
            }
        }

        let controlledValues: [() throws -> Any] = [
            { try UnicodeIdentityNormalizer.tagName("work\u{0000}secret") },
            { try UnicodeIdentityNormalizer.collectionName("saved\u{0007}search") },
            { try UnicodeIdentityNormalizer.collectionQuery("tag:work\napp:editor") }
        ]
        for operation in controlledValues {
            XCTAssertThrowsError(try operation()) {
                XCTAssertEqual($0 as? UnicodeIdentityValidationError, .containsControlCharacter)
            }
        }
    }
}
