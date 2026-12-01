import Foundation

enum SearchRecallPhase: Equatable, Sendable {
    case indexed(terms: [String])
    case compatibility(limit: Int)
}

struct SearchRecallPlan: Equatable, Sendable {
    let phases: [SearchRecallPhase]
}

struct SearchRecallPlanner: Sendable {
    static let maximumCompatibilityLimit = 500

    let compatibilityLimit: Int

    init(compatibilityLimit: Int = Self.maximumCompatibilityLimit) {
        self.compatibilityLimit = min(
            Self.maximumCompatibilityLimit,
            max(1, compatibilityLimit)
        )
    }

    func plan(
        for analysis: FTSQueryAnalysis,
        includeFuzzyCompatibility: Bool
    ) -> SearchRecallPlan {
        var phases: [SearchRecallPhase] = []
        if analysis.canUseIndexedRecall {
            phases.append(.indexed(terms: analysis.indexedTerms))
        }
        if analysis.normalizedTerms.isEmpty
            || analysis.requiresCompatibilityFallback
            || includeFuzzyCompatibility {
            phases.append(.compatibility(limit: compatibilityLimit))
        }
        return SearchRecallPlan(phases: phases)
    }

    func union(
        indexedCandidates: [ClipboardHistoryItem],
        compatibilityCandidates: [ClipboardHistoryItem]
    ) -> [ClipboardHistoryItem] {
        var seenIDs: Set<Int64> = []
        var result: [ClipboardHistoryItem] = []
        result.reserveCapacity(indexedCandidates.count + min(compatibilityCandidates.count, compatibilityLimit))

        for item in indexedCandidates where seenIDs.insert(item.id).inserted {
            result.append(item)
        }
        for item in compatibilityCandidates.prefix(compatibilityLimit)
            where seenIDs.insert(item.id).inserted {
            result.append(item)
        }
        return result
    }
}
