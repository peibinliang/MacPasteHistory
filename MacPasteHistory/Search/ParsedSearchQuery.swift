import Foundation

struct ParsedSearchQuery: Equatable {
    let rawInput: String
    let terms: [String]
    let app: String?
    let type: DetectedContentType?
    let favorite: Bool?
    let before: Date?
    let after: Date?
    let tags: [UnicodeIdentity]
    let tokens: [SearchToken]
    let issues: [SearchParseIssue]

    init(
        rawInput: String,
        terms: [String],
        app: String?,
        type: DetectedContentType?,
        favorite: Bool?,
        before: Date?,
        after: Date?,
        tags: [UnicodeIdentity] = [],
        tokens: [SearchToken],
        issues: [SearchParseIssue]
    ) {
        self.rawInput = rawInput
        self.terms = terms
        self.app = app
        self.type = type
        self.favorite = favorite
        self.before = before
        self.after = after
        self.tags = tags
        self.tokens = tokens
        self.issues = issues
    }

    func replacingTerms(_ terms: [String]) -> ParsedSearchQuery {
        ParsedSearchQuery(
            rawInput: rawInput,
            terms: terms,
            app: app,
            type: type,
            favorite: favorite,
            before: before,
            after: after,
            tags: tags,
            tokens: tokens,
            issues: issues
        )
    }
}

struct SearchToken: Equatable {
    let kind: SearchTokenKind
    let range: Range<String.Index>
    let rawText: String

    init(kind: SearchTokenKind, range: Range<String.Index>, rawText: String = "") {
        self.kind = kind
        self.range = range
        self.rawText = rawText
    }

    static func == (lhs: SearchToken, rhs: SearchToken) -> Bool {
        lhs.kind == rhs.kind && lhs.range == rhs.range
    }

    func displayTitle(in currentText: String) -> String {
        if rawText.isEmpty == false {
            return rawText
        }
        guard range.lowerBound >= currentText.startIndex,
              range.upperBound <= currentText.endIndex,
              range.lowerBound.samePosition(in: currentText.unicodeScalars) != nil,
              range.upperBound.samePosition(in: currentText.unicodeScalars) != nil else {
            return ""
        }
        return String(currentText[range])
    }
}

enum SearchTokenKind: Equatable {
    case app(String)
    case type(DetectedContentType)
    case favorite(Bool)
    case before(Date)
    case after(Date)
    case tag(UnicodeIdentity)
    case invalid(prefix: String, value: String)

    var dimension: SearchTokenDimension? {
        switch self {
        case .app:
            return .app
        case .type:
            return .type
        case .favorite:
            return .favorite
        case .before:
            return .before
        case .after:
            return .after
        case .tag:
            return .tag
        case .invalid:
            return nil
        }
    }
}

struct SearchParseIssue: Equatable {
    enum Kind: Equatable {
        case invalidValue
        case unterminatedQuote
    }

    let kind: Kind
    let range: Range<String.Index>
}

enum SearchTokenDimension: Equatable {
    case app
    case type
    case favorite
    case before
    case after
    case tag
}
