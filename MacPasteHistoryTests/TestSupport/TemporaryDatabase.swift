import Foundation

@testable import MacPasteHistory

final class TemporaryDatabase {
    let url: URL
    let connection: DatabaseConnection

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("sqlite")
        connection = try DatabaseConnection(databaseURL: url)
    }

    func remove() {
        try? connection.close()
        let fileManager = FileManager.default
        for candidate in [
            url,
            URL(fileURLWithPath: url.path + "-shm"),
            URL(fileURLWithPath: url.path + "-wal")
        ] where fileManager.fileExists(atPath: candidate.path) {
            try? fileManager.removeItem(at: candidate)
        }
    }
}
