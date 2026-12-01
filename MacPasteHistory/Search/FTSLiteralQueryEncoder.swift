import Foundation

enum FTSLiteralQueryEncoderError: Error, Equatable {
    case emptyTerms
}

enum FTSLiteralQueryEncoder {
    static func encode(terms: [String]) throws -> String {
        let literals = terms.compactMap { term -> String? in
            guard term.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else {
                return nil
            }
            return "\"\(term.replacingOccurrences(of: "\"", with: "\"\""))\""
        }
        guard literals.isEmpty == false else {
            throw FTSLiteralQueryEncoderError.emptyTerms
        }
        return literals.joined(separator: " AND ")
    }
}
