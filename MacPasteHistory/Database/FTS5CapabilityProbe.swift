import Foundation

enum SearchV2Capability: Equatable, Sendable {
    case available
    case unavailable
}

struct FTS5Capabilities: Equatable {
    let supportsFTS5: Bool
    let supportsTrigramTokenizer: Bool

    var isSearchV2Supported: Bool {
        supportsFTS5 && supportsTrigramTokenizer
    }
}

final class FTS5CapabilityProbe {
    private let database: DatabaseConnection

    init(database: DatabaseConnection) {
        self.database = database
    }

    func probe() throws -> FTS5Capabilities {
        let suffix = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let fts5Table = "fts5_probe_\(suffix)"
        let trigramTable = "fts5_trigram_probe_\(suffix)"
        let supportsFTS5 = supportsVirtualTable(
            named: fts5Table,
            definition: "fts5(probe_text)"
        )
        let supportsTrigram = supportsFTS5 && supportsVirtualTable(
            named: trigramTable,
            definition: "fts5(probe_text, tokenize='trigram')"
        )
        return FTS5Capabilities(
            supportsFTS5: supportsFTS5,
            supportsTrigramTokenizer: supportsTrigram
        )
    }

    private func supportsVirtualTable(named name: String, definition: String) -> Bool {
        do {
            try database.execute("CREATE VIRTUAL TABLE temp.\(name) USING \(definition);")
            try database.execute("DROP TABLE temp.\(name);")
            return true
        } catch {
            try? database.execute("DROP TABLE IF EXISTS temp.\(name);")
            return false
        }
    }
}
