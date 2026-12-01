import Foundation
import SQLite3

final class HistoryTagRepository {
    static let maximumTagsPerHistory = 20

    private let database: DatabaseConnection
    private let dateCodec = SQLiteDateCodec()
    private let now: () -> Date

    var currentTagRevision: UInt64 {
        TagRevisionRegistry.shared.currentRevision(for: database.databaseURL)
    }

    init(
        database: DatabaseConnection,
        now: @escaping () -> Date = Date.init
    ) {
        self.database = database
        self.now = now
    }

    func createOrReuseTag(named name: String) throws -> HistoryTag {
        let identity = try UnicodeIdentityNormalizer.tagName(name)
        return try database.inTransaction {
            if let existing = try fetchTag(normalizedKey: identity.normalizedKey) {
                return existing
            }

            let timestamp = now()
            let statement = try database.prepare(
                """
                INSERT INTO tags (name, normalized_key, created_at, updated_at)
                VALUES (?, ?, ?, ?);
                """
            )
            defer { sqlite3_finalize(statement) }
            try bindText(identity.displayValue, to: statement, index: 1)
            try bindText(identity.normalizedKey, to: statement, index: 2)
            try bindDate(timestamp, to: statement, index: 3)
            try bindDate(timestamp, to: statement, index: 4)
            guard sqlite3_step(statement) == SQLITE_DONE else {
                throw DatabaseError.stepFailed(database.lastErrorMessage)
            }
            guard let created = try fetchTag(id: database.lastInsertedRowID) else {
                throw DatabaseError.stepFailed("Tag insert did not persist")
            }
            return created
        }
    }

    func renameTag(id: Int64, to name: String) throws -> HistoryTag {
        let identity = try UnicodeIdentityNormalizer.tagName(name)
        return try database.synchronized {
            let result = try database.inTransaction {
                guard let existing = try fetchTag(id: id) else {
                    throw HistoryTagRepositoryError.tagNotFound
                }
                if let owner = try fetchTag(normalizedKey: identity.normalizedKey), owner.id != id {
                    throw HistoryTagRepositoryError.nameConflict
                }
                guard existing.name != identity.displayValue
                        || existing.normalizedKey != identity.normalizedKey else {
                    return (value: existing, changed: false)
                }

                let statement = try database.prepare(
                    """
                    UPDATE tags
                    SET name = ?, normalized_key = ?, updated_at = ?
                    WHERE id = ?;
                    """
                )
                defer { sqlite3_finalize(statement) }
                try bindText(identity.displayValue, to: statement, index: 1)
                try bindText(identity.normalizedKey, to: statement, index: 2)
                try bindDate(now(), to: statement, index: 3)
                try bindInt64(id, to: statement, index: 4)
                guard sqlite3_step(statement) == SQLITE_DONE else {
                    throw DatabaseError.stepFailed(database.lastErrorMessage)
                }
                guard let renamed = try fetchTag(id: id) else {
                    throw HistoryTagRepositoryError.tagNotFound
                }
                return (value: renamed, changed: true)
            }
            if result.changed {
                _ = TagRevisionRegistry.shared.advance(for: database.databaseURL)
            }
            return result.value
        }
    }

    func deleteTag(id: Int64) throws {
        try database.synchronized {
            try database.inTransaction {
                guard try fetchTag(id: id) != nil else {
                    throw HistoryTagRepositoryError.tagNotFound
                }
                let statement = try database.prepare("DELETE FROM tags WHERE id = ?;")
                defer { sqlite3_finalize(statement) }
                try bindInt64(id, to: statement, index: 1)
                guard sqlite3_step(statement) == SQLITE_DONE else {
                    throw DatabaseError.stepFailed(database.lastErrorMessage)
                }
            }
            _ = TagRevisionRegistry.shared.advance(for: database.databaseURL)
        }
    }

    @discardableResult
    func attachTag(id tagID: Int64, toHistoryID historyID: Int64) throws -> ClipboardHistoryItem {
        try database.synchronized {
            let result = try database.inTransaction {
                guard try historyExists(id: historyID) else {
                    throw HistoryTagRepositoryError.historyNotFound
                }
                guard try fetchTag(id: tagID) != nil else {
                    throw HistoryTagRepositoryError.tagNotFound
                }
                let changed: Bool
                if try associationExists(historyID: historyID, tagID: tagID) {
                    changed = false
                } else {
                    guard try associationCount(historyID: historyID) < Self.maximumTagsPerHistory else {
                        throw HistoryTagRepositoryError.associationLimitExceeded(
                            maximum: Self.maximumTagsPerHistory
                        )
                    }
                    try insertAssociation(historyID: historyID, tagID: tagID)
                    changed = true
                }
                return (value: try affectedHistoryItem(id: historyID), changed: changed)
            }
            let revision = result.changed
                ? TagRevisionRegistry.shared.advance(for: database.databaseURL)
                : TagRevisionRegistry.shared.currentRevision(for: database.databaseURL)
            return result.value.withTagSnapshot(
                tags: result.value.tags,
                revision: revision
            )
        }
    }

    @discardableResult
    func detachTag(id tagID: Int64, fromHistoryID historyID: Int64) throws -> ClipboardHistoryItem {
        try database.synchronized {
            let result = try database.inTransaction {
                guard try historyExists(id: historyID) else {
                    throw HistoryTagRepositoryError.historyNotFound
                }
                guard try fetchTag(id: tagID) != nil else {
                    throw HistoryTagRepositoryError.tagNotFound
                }

                let statement = try database.prepare(
                    "DELETE FROM history_tags WHERE history_id = ? AND tag_id = ?;"
                )
                defer { sqlite3_finalize(statement) }
                try bindInt64(historyID, to: statement, index: 1)
                try bindInt64(tagID, to: statement, index: 2)
                guard sqlite3_step(statement) == SQLITE_DONE else {
                    throw DatabaseError.stepFailed(database.lastErrorMessage)
                }
                guard let handle = database.handle else {
                    throw DatabaseError.stepFailed("Database is closed")
                }
                let changed = sqlite3_changes(handle) > 0
                return (value: try affectedHistoryItem(id: historyID), changed: changed)
            }
            let revision = result.changed
                ? TagRevisionRegistry.shared.advance(for: database.databaseURL)
                : TagRevisionRegistry.shared.currentRevision(for: database.databaseURL)
            return result.value.withTagSnapshot(
                tags: result.value.tags,
                revision: revision
            )
        }
    }

    func fetchAllTags() throws -> [HistoryTag] {
        try database.synchronized {
            let statement = try database.prepare(
                """
                SELECT id, name, normalized_key, created_at, updated_at
                FROM tags
                ORDER BY id ASC;
                """
            )
            defer { sqlite3_finalize(statement) }
            return try collectTags(from: statement)
        }
    }

    func fetchTags(forHistoryID historyID: Int64) throws -> [HistoryTag] {
        try database.synchronized {
            guard try historyExists(id: historyID) else {
                throw HistoryTagRepositoryError.historyNotFound
            }
            let statement = try database.prepare(
                """
                SELECT t.id, t.name, t.normalized_key, t.created_at, t.updated_at
                FROM tags t
                INNER JOIN history_tags ht ON ht.tag_id = t.id
                WHERE ht.history_id = ?
                ORDER BY t.id ASC;
                """
            )
            defer { sqlite3_finalize(statement) }
            try bindInt64(historyID, to: statement, index: 1)
            return try collectTags(from: statement)
        }
    }

    func fetchHistoryIDs(forTagID tagID: Int64) throws -> [Int64] {
        try database.synchronized {
            let statement = try database.prepare(
                "SELECT history_id FROM history_tags WHERE tag_id = ? ORDER BY history_id ASC;"
            )
            defer { sqlite3_finalize(statement) }
            try bindInt64(tagID, to: statement, index: 1)
            var historyIDs: [Int64] = []
            while true {
                switch sqlite3_step(statement) {
                case SQLITE_ROW:
                    historyIDs.append(sqlite3_column_int64(statement, 0))
                case SQLITE_DONE:
                    return historyIDs
                default:
                    throw DatabaseError.stepFailed(database.lastErrorMessage)
                }
            }
        }
    }

    private func fetchTag(id: Int64) throws -> HistoryTag? {
        let statement = try database.prepare(
            """
            SELECT id, name, normalized_key, created_at, updated_at
            FROM tags WHERE id = ? LIMIT 1;
            """
        )
        defer { sqlite3_finalize(statement) }
        try bindInt64(id, to: statement, index: 1)
        return try optionalTag(from: statement)
    }

    private func fetchTag(normalizedKey: String) throws -> HistoryTag? {
        let statement = try database.prepare(
            """
            SELECT id, name, normalized_key, created_at, updated_at
            FROM tags WHERE normalized_key = ? LIMIT 1;
            """
        )
        defer { sqlite3_finalize(statement) }
        try bindText(normalizedKey, to: statement, index: 1)
        return try optionalTag(from: statement)
    }

    private func optionalTag(from statement: OpaquePointer?) throws -> HistoryTag? {
        switch sqlite3_step(statement) {
        case SQLITE_ROW:
            return try decodeTag(statement)
        case SQLITE_DONE:
            return nil
        default:
            throw DatabaseError.stepFailed(database.lastErrorMessage)
        }
    }

    private func collectTags(from statement: OpaquePointer?) throws -> [HistoryTag] {
        var tags: [HistoryTag] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW:
                tags.append(try decodeTag(statement))
            case SQLITE_DONE:
                return tags
            default:
                throw DatabaseError.stepFailed(database.lastErrorMessage)
            }
        }
    }

    private func decodeTag(_ statement: OpaquePointer?) throws -> HistoryTag {
        guard let name = stringValue(statement, column: 1),
              let normalizedKey = stringValue(statement, column: 2),
              let createdValue = stringValue(statement, column: 3),
              let updatedValue = stringValue(statement, column: 4),
              let createdAt = dateCodec.date(from: createdValue),
              let updatedAt = dateCodec.date(from: updatedValue) else {
            throw DatabaseError.invalidInput("Tag row contains invalid persisted metadata")
        }
        return HistoryTag(
            id: sqlite3_column_int64(statement, 0),
            name: name,
            normalizedKey: normalizedKey,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }

    private func historyExists(id: Int64) throws -> Bool {
        let statement = try database.prepare(
            "SELECT 1 FROM clipboard_history WHERE id = ? LIMIT 1;"
        )
        defer { sqlite3_finalize(statement) }
        try bindInt64(id, to: statement, index: 1)
        switch sqlite3_step(statement) {
        case SQLITE_ROW:
            return true
        case SQLITE_DONE:
            return false
        default:
            throw DatabaseError.stepFailed(database.lastErrorMessage)
        }
    }

    private func associationExists(historyID: Int64, tagID: Int64) throws -> Bool {
        let statement = try database.prepare(
            "SELECT 1 FROM history_tags WHERE history_id = ? AND tag_id = ? LIMIT 1;"
        )
        defer { sqlite3_finalize(statement) }
        try bindInt64(historyID, to: statement, index: 1)
        try bindInt64(tagID, to: statement, index: 2)
        switch sqlite3_step(statement) {
        case SQLITE_ROW:
            return true
        case SQLITE_DONE:
            return false
        default:
            throw DatabaseError.stepFailed(database.lastErrorMessage)
        }
    }

    private func associationCount(historyID: Int64) throws -> Int {
        let statement = try database.prepare(
            "SELECT COUNT(*) FROM history_tags WHERE history_id = ?;"
        )
        defer { sqlite3_finalize(statement) }
        try bindInt64(historyID, to: statement, index: 1)
        guard sqlite3_step(statement) == SQLITE_ROW else {
            throw DatabaseError.stepFailed(database.lastErrorMessage)
        }
        return Int(sqlite3_column_int64(statement, 0))
    }

    private func insertAssociation(historyID: Int64, tagID: Int64) throws {
        let statement = try database.prepare(
            """
            INSERT INTO history_tags (history_id, tag_id, created_at)
            VALUES (?, ?, ?);
            """
        )
        defer { sqlite3_finalize(statement) }
        try bindInt64(historyID, to: statement, index: 1)
        try bindInt64(tagID, to: statement, index: 2)
        try bindDate(now(), to: statement, index: 3)
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw DatabaseError.stepFailed(database.lastErrorMessage)
        }
    }

    private func affectedHistoryItem(id: Int64) throws -> ClipboardHistoryItem {
        let repository = ClipboardHistoryRepository(database: database)
        guard let item = try repository.historyItem(id: id) else {
            throw HistoryTagRepositoryError.historyNotFound
        }
        return item
    }

    private func stringValue(_ statement: OpaquePointer?, column: Int32) -> String? {
        sqlite3_column_text(statement, column).map { String(cString: $0) }
    }

    private func bindText(_ value: String, to statement: OpaquePointer?, index: Int32) throws {
        guard sqlite3_bind_text(statement, index, value, -1, SQLITE_TRANSIENT) == SQLITE_OK else {
            throw DatabaseError.bindFailed(database.lastErrorMessage)
        }
    }

    private func bindDate(_ value: Date, to statement: OpaquePointer?, index: Int32) throws {
        try bindText(dateCodec.string(from: value), to: statement, index: index)
    }

    private func bindInt64(_ value: Int64, to statement: OpaquePointer?, index: Int32) throws {
        guard sqlite3_bind_int64(statement, index, value) == SQLITE_OK else {
            throw DatabaseError.bindFailed(database.lastErrorMessage)
        }
    }
}

final class TagRevisionRegistry: @unchecked Sendable {
    static let shared = TagRevisionRegistry()

    private let lock = NSRecursiveLock()
    private var revisions: [String: UInt64] = [:]

    private init() {}

    func currentRevision(for databaseURL: URL) -> UInt64 {
        lock.withLock {
            revisions[key(for: databaseURL), default: 0]
        }
    }

    @discardableResult
    func advance(for databaseURL: URL) -> UInt64 {
        lock.withLock {
            let databaseKey = key(for: databaseURL)
            let next = revisions[databaseKey, default: 0] &+ 1
            revisions[databaseKey] = next
            return next
        }
    }

    func performMutation<Value>(
        for databaseURL: URL,
        operation: () throws -> (value: Value, changed: Bool)
    ) rethrows -> (value: Value, revision: UInt64) {
        lock.lock()
        defer { lock.unlock() }

        let result = try operation()
        let databaseKey = key(for: databaseURL)
        if result.changed {
            revisions[databaseKey, default: 0] &+= 1
        }
        return (result.value, revisions[databaseKey, default: 0])
    }

    private func key(for databaseURL: URL) -> String {
        databaseURL.standardizedFileURL.path
    }
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
