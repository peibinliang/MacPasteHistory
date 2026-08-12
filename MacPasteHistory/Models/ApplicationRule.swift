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

    private enum CodingKeys: String, CodingKey {
        case bundleID
        case displayName
        case action
        case isEnabled
        case createdAt
        case updatedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            bundleID: container.decode(String.self, forKey: .bundleID),
            displayName: container.decode(String.self, forKey: .displayName),
            action: container.decode(ApplicationRuleAction.self, forKey: .action),
            isEnabled: container.decode(Bool.self, forKey: .isEnabled),
            createdAt: container.decode(Date.self, forKey: .createdAt),
            updatedAt: container.decode(Date.self, forKey: .updatedAt)
        )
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

    private enum CodingKeys: String, CodingKey {
        case version
        case rules
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(Int.self, forKey: .version)
        let decodedRules = try container.decode([DecodableApplicationRule].self, forKey: .rules)
        rules = decodedRules.compactMap(\.rule)
    }
}

private struct DecodableApplicationRule: Decodable {
    let rule: ApplicationRule?

    init(from decoder: Decoder) throws {
        rule = try? ApplicationRule(from: decoder)
    }
}
