import Foundation

struct UnicodeIdentity: Equatable, Sendable {
    let displayValue: String
    let normalizedKey: String
}

enum UnicodeIdentityValidationError: Error, Equatable {
    case empty
    case tooLong(maximum: Int)
    case containsControlCharacter
}

enum UnicodeIdentityNormalizer {
    static func tagName(_ value: String) throws -> UnicodeIdentity {
        try identity(value, maximum: 32)
    }

    static func collectionName(_ value: String) throws -> UnicodeIdentity {
        try identity(value, maximum: 64)
    }

    static func collectionQuery(_ value: String) throws -> String {
        try displayValue(value, maximum: 512)
    }

    private static func identity(_ value: String, maximum: Int) throws -> UnicodeIdentity {
        let display = try displayValue(value, maximum: maximum)
        let key = display
            .precomposedStringWithCompatibilityMapping
            .folding(options: [.caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased(with: Locale(identifier: "en_US_POSIX"))
            .precomposedStringWithCanonicalMapping
        guard key.isEmpty == false else { throw UnicodeIdentityValidationError.empty }
        return UnicodeIdentity(displayValue: display, normalizedKey: key)
    }

    private static func displayValue(_ value: String, maximum: Int) throws -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else { throw UnicodeIdentityValidationError.empty }
        guard trimmed.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) == false else {
            throw UnicodeIdentityValidationError.containsControlCharacter
        }
        let display = trimmed.precomposedStringWithCanonicalMapping
        guard display.count <= maximum else {
            throw UnicodeIdentityValidationError.tooLong(maximum: maximum)
        }
        return display
    }
}
