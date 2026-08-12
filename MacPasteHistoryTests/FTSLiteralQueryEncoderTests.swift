import XCTest
@testable import MacPasteHistory

final class FTSLiteralQueryEncoderTests: XCTestCase {
    func testEncode_shouldQuoteEveryTermDoubleEmbeddedQuotesAndJoinInternalAND() throws {
        let encoded = try FTSLiteralQueryEncoder.encode(
            terms: ["alpha", "say \"hello\"", "OR", "title:secret", "a*b", "(near)"]
        )

        XCTAssertEqual(
            encoded,
            #""alpha" AND "say ""hello""" AND "OR" AND "title:secret" AND "a*b" AND "(near)""#
        )
    }

    func testEncode_shouldTreatSQLAndFTSMetacharactersAsLiteralText() throws {
        let hostile = #"'); DROP TABLE clipboard_history; -- NEAR(foo) {searchable_text}:*"#

        let encoded = try FTSLiteralQueryEncoder.encode(terms: [hostile])

        XCTAssertEqual(encoded, "\"\(hostile)\"")
        XCTAssertFalse(encoded.contains(" AND "))
    }

    func testEncode_shouldRejectEmptyOrWhitespaceOnlyTermsRatherThanGenerateMatchAll() {
        XCTAssertThrowsError(try FTSLiteralQueryEncoder.encode(terms: []))
        XCTAssertThrowsError(try FTSLiteralQueryEncoder.encode(terms: ["  ", "\n"]))
    }
}
