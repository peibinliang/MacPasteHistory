import Foundation

enum ApplicationRuleAction: String, Codable, CaseIterable, Equatable, Sendable {
    case record
    case dontRecord
}

enum ApplicationRuleError: Error, Equatable {
    case invalidBundleIdentifier
}

struct ApplicationRule: Codable, Equatable, Identifiable, Sendable {
    var id: String { bundleID }

    let bundleID: String
    var displayName: String
    var action: ApplicationRuleAction
    var isEnabled: Bool
    let createdAt: Date
    var updatedAt: Date

    init(
        bundleID: String,
        displayName: String,
        action: ApplicationRuleAction,
        isEnabled: Bool = true,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) throws {
        guard let normalizedBundleID = Self.normalizedBundleIdentifier(bundleID) else {
            throw ApplicationRuleError.invalidBundleIdentifier
        }
        self.bundleID = normalizedBundleID
        self.displayName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.action = action
        self.isEnabled = isEnabled
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    static func normalizedBundleIdentifier(_ value: String?) -> String? {
        guard let value else { return nil }
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard BlockedAppEntry.isValidBundleID(normalized) else { return nil }
        return normalized
    }
}

struct ApplicationRulesEnvelope: Codable, Equatable, Sendable {
    static let currentVersion = 1

    let version: Int
    let rules: [ApplicationRule]

    init(version: Int = currentVersion, rules: [ApplicationRule]) {
        self.version = version
        self.rules = rules
    }
}
