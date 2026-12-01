import Foundation

enum FTSCompatibilityReason: Hashable, Sendable {
    case tooShort
    case scriptUncertain
    case mixedScript
    case emojiOrSymbol
    case normalizationSensitive
}

struct FTSQueryAnalysis: Equatable, Sendable {
    let normalizedTerms: [String]
    let indexedTerms: [String]
    let compatibilityTerms: [String]
    let reasons: Set<FTSCompatibilityReason>
    let canUseIndexedRecall: Bool

    var requiresCompatibilityFallback: Bool {
        compatibilityTerms.isEmpty == false
    }
}

struct FTSQueryAnalyzer: Sendable {
    private let locale = Locale(identifier: "en_US_POSIX")

    func analyze(terms: [String]) -> FTSQueryAnalysis {
        var normalizedTerms: [String] = []
        var indexedTerms: [String] = []
        var compatibilityTerms: [String] = []
        var reasons: Set<FTSCompatibilityReason> = []
        var hasStableIndexedTerm = false

        for rawTerm in terms {
            let trimmed = rawTerm.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.isEmpty == false else { continue }
            let normalized = normalize(trimmed)
            guard normalized.isEmpty == false else { continue }
            normalizedTerms.append(normalized)

            let termReasons = compatibilityReasons(for: trimmed, normalized: normalized)
            reasons.formUnion(termReasons)
            let canFormTrigram = canFormStableTrigram(normalized)
            let isIndexSafe = canFormTrigram
                && termReasons.contains(.normalizationSensitive) == false
            if isIndexSafe {
                indexedTerms.append(normalized)
            }
            hasStableIndexedTerm = hasStableIndexedTerm || isIndexSafe
            if termReasons.isEmpty == false {
                compatibilityTerms.append(normalized)
            }
        }

        return FTSQueryAnalysis(
            normalizedTerms: normalizedTerms,
            indexedTerms: indexedTerms,
            compatibilityTerms: compatibilityTerms,
            reasons: reasons,
            canUseIndexedRecall: hasStableIndexedTerm
        )
    }

    private func compatibilityReasons(
        for original: String,
        normalized: String
    ) -> Set<FTSCompatibilityReason> {
        var reasons: Set<FTSCompatibilityReason> = []
        if normalized.count < 3 {
            reasons.insert(.tooShort)
        }

        let hasASCIIWord = normalized.unicodeScalars.contains { scalar in
            scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar))
        }
        let hasCJK = normalized.unicodeScalars.contains(where: isCJK)
        let hasNonWordSymbol = normalized.unicodeScalars.contains { scalar in
            CharacterSet.letters.contains(scalar) == false
                && CharacterSet.decimalDigits.contains(scalar) == false
                && CharacterSet.whitespacesAndNewlines.contains(scalar) == false
        }

        if hasASCIIWord && hasCJK {
            reasons.insert(.mixedScript)
        } else if hasCJK {
            reasons.insert(.scriptUncertain)
        }
        if hasNonWordSymbol {
            reasons.insert(.emojiOrSymbol)
        }
        if isNormalizationSensitive(original) {
            reasons.insert(.normalizationSensitive)
        }
        return reasons
    }

    private func canFormStableTrigram(_ term: String) -> Bool {
        guard term.count >= 3 else { return false }
        return term.unicodeScalars.allSatisfy { scalar in
            CharacterSet.letters.contains(scalar)
                || CharacterSet.decimalDigits.contains(scalar)
        }
    }

    private func normalize(_ value: String) -> String {
        value
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: locale)
            .lowercased(with: locale)
            .precomposedStringWithCanonicalMapping
    }

    private func isNormalizationSensitive(_ value: String) -> Bool {
        let canonical = value.precomposedStringWithCanonicalMapping
        let canonicalLower = canonical.lowercased(with: locale)
        let compatibilityLower = value
            .precomposedStringWithCompatibilityMapping
            .lowercased(with: locale)
        let diacriticFolded = canonicalLower.folding(
            options: .diacriticInsensitive,
            locale: locale
        )
        return value != canonical
            || canonicalLower != compatibilityLower
            || canonicalLower != diacriticFolded
    }

    private func isCJK(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3400...0x4DBF,
             0x4E00...0x9FFF,
             0xF900...0xFAFF,
             0x20000...0x2FA1F:
            return true
        default:
            return false
        }
    }
}
