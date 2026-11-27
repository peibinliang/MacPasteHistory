import Foundation
import SQLite3

final class SmartCollectionRepository {
    private let database: DatabaseConnection
    private let dateCodec = SQLiteDateCodec()
    private let iso8601DateFormatter = ISO8601DateFormatter()
    private let now: () -> Date

    init(
        database: DatabaseConnection,
        now: @escaping () -> Date = Date.init
    ) {
        self.database = database
        self.now = now
    }

    func create(name: String, query: String) throws -> SmartCollection {
        let identity = try normalizedName(name)
        try validateQuery(query)

        return try database.inTransaction {
            guard try collectionCount() < SmartCollection.maximumCount else {
                throw SmartCollectionRepositoryError.collectionLimitReached
            }
            guard try fetchCollection(normalizedNameKey: identity.normalizedKey) == nil else {
                throw SmartCollectionRepositoryError.duplicateName
            }

            let timestamp = now()
            let sortOrder = try nextSortOrder()
            let statement = try database.prepare(
                """
                INSERT INTO smart_collections (
                    name, normalized_name_key, query, query_version, sort_order, created_at, updated_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?);
                """
            )
            defer { sqlite3_finalize(statement) }

            try bindText(identity.displayValue, to: statement, index: 1)
            try bindText(identity.normalizedKey, to: statement, index: 2)
            try bindText(query, to: statement, index: 3)
            try bindInt(SmartCollection.supportedQueryVersion, to: statement, index: 4)
            try bindInt(sortOrder, to: statement, index: 5)
            try bindDate(timestamp, to: statement, index: 6)
            try bindDate(timestamp, to: statement, index: 7)

            guard sqlite3_step(statement) == SQLITE_DONE else {
                throw mappedStepError()
            }
            guard let created = try fetchCollection(id: database.lastInsertedRowID) else {
                throw DatabaseError.stepFailed("Smart collection insert did not persist")
            }
            return created
        }
    }

    func fetchCollections() throws -> [SmartCollection] {
        try database.synchronized {
            let statement = try database.prepare(
                """
                SELECT id, name, normalized_name_key, query, query_version, sort_order, created_at, updated_at
                FROM smart_collections
                ORDER BY sort_order ASC;
                """
            )
            defer { sqlite3_finalize(statement) }

            var collections: [SmartCollection] = []
            while true {
                switch sqlite3_step(statement) {
                case SQLITE_ROW:
                    collections.append(try decodeCollection(statement))
                case SQLITE_DONE:
                    return collections
                default:
                    throw DatabaseError.stepFailed(database.lastErrorMessage)
                }
            }
        }
    }

    func fetchCollection(id: Int64) throws -> SmartCollection? {
        try database.synchronized {
            let statement = try database.prepare(
                """
                SELECT id, name, normalized_name_key, query, query_version, sort_order, created_at, updated_at
                FROM smart_collections
                WHERE id = ?
                LIMIT 1;
                """
            )
            defer { sqlite3_finalize(statement) }
            try bindInt64(id, to: statement, index: 1)
            return try optionalCollection(from: statement)
        }
    }

    func update(id: Int64, name: String, query: String) throws -> SmartCollection {
        let identity = try normalizedName(name)
        try validateQuery(query)

        return try database.inTransaction {
            guard try fetchCollection(id: id) != nil else {
                throw SmartCollectionRepositoryError.collectionNotFound(id)
            }
            if let owner = try fetchCollection(normalizedNameKey: identity.normalizedKey), owner.id != id {
                throw SmartCollectionRepositoryError.duplicateName
            }

            let statement = try database.prepare(
                """
                UPDATE smart_collections
                SET name = ?, normalized_name_key = ?, query = ?, query_version = ?, updated_at = ?
                WHERE id = ?;
                """
            )
            defer { sqlite3_finalize(statement) }

            try bindText(identity.displayValue, to: statement, index: 1)
            try bindText(identity.normalizedKey, to: statement, index: 2)
            try bindText(query, to: statement, index: 3)
            try bindInt(SmartCollection.supportedQueryVersion, to: statement, index: 4)
            try bindDate(now(), to: statement, index: 5)
            try bindInt64(id, to: statement, index: 6)

            guard sqlite3_step(statement) == SQLITE_DONE else {
                throw mappedStepError()
            }
            guard let updated = try fetchCollection(id: id) else {
                throw SmartCollectionRepositoryError.collectionNotFound(id)
            }
            return updated
        }
    }

    func delete(id: Int64) throws {
        try database.inTransaction {
            guard let existing = try fetchCollection(id: id) else {
                throw SmartCollectionRepositoryError.collectionNotFound(id)
            }

            let statement = try database.prepare("DELETE FROM smart_collections WHERE id = ?;")
            defer { sqlite3_finalize(statement) }
            try bindInt64(id, to: statement, index: 1)
            guard sqlite3_step(statement) == SQLITE_DONE else {
                throw DatabaseError.stepFailed(database.lastErrorMessage)
            }

            try compactSortOrders(afterRemoving: existing.sortOrder)
        }
    }

    func reorder(ids: [Int64]) throws {
        try database.inTransaction {
            let current = try fetchCollections()
            guard ids.count == current.count,
                  Set(ids) == Set(current.map(\.id)) else {
                throw SmartCollectionRepositoryError.invalidReorder
            }

            try assignTemporarySortOrders(ids: ids)
            try assignFinalSortOrders(ids: ids)
        }
    }

    private func fetchCollection(normalizedNameKey: String) throws -> SmartCollection? {
        let statement = try database.prepare(
            """
            SELECT id, name, normalized_name_key, query, query_version, sort_order, created_at, updated_at
            FROM smart_collections
            WHERE normalized_name_key = ?
            LIMIT 1;
            """
        )
        defer { sqlite3_finalize(statement) }
        try bindText(normalizedNameKey, to: statement, index: 1)
        return try optionalCollection(from: statement)
    }

    private func optionalCollection(from statement: OpaquePointer?) throws -> SmartCollection? {
        switch sqlite3_step(statement) {
        case SQLITE_ROW:
            return try decodeCollection(statement)
        case SQLITE_DONE:
            return nil
        default:
            throw DatabaseError.stepFailed(database.lastErrorMessage)
        }
    }

    private func decodeCollection(_ statement: OpaquePointer?) throws -> SmartCollection {
        guard let name = stringValue(statement, column: 1),
              let normalizedNameKey = stringValue(statement, column: 2),
              let query = stringValue(statement, column: 3),
              let createdValue = stringValue(statement, column: 6),
              let updatedValue = stringValue(statement, column: 7),
              let createdAt = dateValue(createdValue),
              let updatedAt = dateValue(updatedValue) else {
            throw DatabaseError.invalidInput("Smart collection row contains invalid persisted metadata")
        }

        let queryVersion = Int(sqlite3_column_int64(statement, 4))
        guard queryVersion == SmartCollection.supportedQueryVersion else {
            throw SmartCollectionRepositoryError.unsupportedQueryVersion(queryVersion)
        }

        return SmartCollection(
            id: sqlite3_column_int64(statement, 0),
            name: name,
            normalizedNameKey: normalizedNameKey,
            query: query,
            queryVersion: queryVersion,
            sortOrder: Int(sqlite3_column_int64(statement, 5)),
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }

    private func collectionCount() throws -> Int {
        let statement = try database.prepare("SELECT COUNT(*) FROM smart_collections;")
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else {
            throw DatabaseError.stepFailed(database.lastErrorMessage)
        }
        return Int(sqlite3_column_int64(statement, 0))
    }

    private func nextSortOrder() throws -> Int {
        let statement = try database.prepare("SELECT COALESCE(MAX(sort_order) + 1, 0) FROM smart_collections;")
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else {
            throw DatabaseError.stepFailed(database.lastErrorMessage)
        }
        return Int(sqlite3_column_int64(statement, 0))
    }

    private func compactSortOrders(afterRemoving removedSortOrder: Int) throws {
        try updateSortOrders(
            sql: "UPDATE smart_collections SET sort_order = sort_order + ? WHERE sort_order > ?;",
            firstValue: temporarySortOrderBase,
            secondValue: removedSortOrder
        )
        try updateSortOrders(
            sql: "UPDATE smart_collections SET sort_order = sort_order - ? WHERE sort_order >= ?;",
            firstValue: temporarySortOrderBase + 1,
            secondValue: temporarySortOrderBase
        )
    }

    private func assignTemporarySortOrders(ids: [Int64]) throws {
        for (index, id) in ids.enumerated() {
            try updateSortOrder(id: id, sortOrder: temporarySortOrderBase + index)
        }
    }

    private func assignFinalSortOrders(ids: [Int64]) throws {
        for (index, id) in ids.enumerated() {
            try updateSortOrder(id: id, sortOrder: index)
        }
    }

    private func updateSortOrder(id: Int64, sortOrder: Int) throws {
        let statement = try database.prepare(
            "UPDATE smart_collections SET sort_order = ?, updated_at = ? WHERE id = ?;"
        )
        defer { sqlite3_finalize(statement) }
        try bindInt(sortOrder, to: statement, index: 1)
        try bindDate(now(), to: statement, index: 2)
        try bindInt64(id, to: statement, index: 3)
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw DatabaseError.stepFailed(database.lastErrorMessage)
        }
        guard sqlite3_changes(database.handle) == 1 else {
            throw SmartCollectionRepositoryError.invalidReorder
        }
    }

    private func updateSortOrders(
        sql: String,
        firstValue: Int,
        secondValue: Int
    ) throws {
        let statement = try database.prepare(sql)
        defer { sqlite3_finalize(statement) }
        try bindInt(firstValue, to: statement, index: 1)
        try bindInt(secondValue, to: statement, index: 2)
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw DatabaseError.stepFailed(database.lastErrorMessage)
        }
    }

    private func normalizedName(_ name: String) throws -> UnicodeIdentity {
        do {
            return try UnicodeIdentityNormalizer.collectionName(name)
        } catch {
            throw SmartCollectionRepositoryError.invalidName
        }
    }

    private func validateQuery(_ query: String) throws {
        let canonicalOriginal = query.precomposedStringWithCanonicalMapping
        guard canonicalOriginal.count <= 512 else {
            throw SmartCollectionRepositoryError.invalidQuery
        }
        do {
            _ = try UnicodeIdentityNormalizer.collectionQuery(query)
        } catch {
            throw SmartCollectionRepositoryError.invalidQuery
        }
        guard SearchQueryParser().parse(query).issues.isEmpty else {
            throw SmartCollectionRepositoryError.invalidQuery
        }
    }

    private func stringValue(_ statement: OpaquePointer?, column: Int32) -> String? {
        sqlite3_column_text(statement, column).map { String(cString: $0) }
    }

    private func dateValue(_ value: String) -> Date? {
        dateCodec.date(from: value) ?? iso8601DateFormatter.date(from: value)
    }

    private func bindText(_ value: String, to statement: OpaquePointer?, index: Int32) throws {
        guard sqlite3_bind_text(statement, index, value, -1, SQLITE_TRANSIENT) == SQLITE_OK else {
            throw DatabaseError.bindFailed(database.lastErrorMessage)
        }
    }

    private func bindDate(_ value: Date, to statement: OpaquePointer?, index: Int32) throws {
        try bindText(dateCodec.string(from: value), to: statement, index: index)
    }

    private func bindInt(_ value: Int, to statement: OpaquePointer?, index: Int32) throws {
        guard sqlite3_bind_int64(statement, index, sqlite3_int64(value)) == SQLITE_OK else {
            throw DatabaseError.bindFailed(database.lastErrorMessage)
        }
    }

    private func bindInt64(_ value: Int64, to statement: OpaquePointer?, index: Int32) throws {
        guard sqlite3_bind_int64(statement, index, sqlite3_int64(value)) == SQLITE_OK else {
            throw DatabaseError.bindFailed(database.lastErrorMessage)
        }
    }

    private func mappedStepError() -> Error {
        let message = database.lastErrorMessage
        if message.contains("smart_collections.normalized_name_key") {
            return SmartCollectionRepositoryError.duplicateName
        }
        return DatabaseError.stepFailed(message)
    }
}

private let temporarySortOrderBase = 1_000_000
private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
