import Foundation
import SQLite3

final class PinnedSlotRepository {
    private let database: DatabaseConnection
    private let dateCodec = SQLiteDateCodec()

    init(database: DatabaseConnection) {
        self.database = database
    }

    func fetchSlots() throws -> [PinnedSlot] {
        var populated: [PinnedSlotNumber: PinnedSlot] = [:]
        let statement = try database.prepare(
            """
            SELECT slot_number, snapshot_kind, text_content, source_history_id,
                   revision, created_at, updated_at
            FROM pinned_slots ORDER BY slot_number ASC;
            """
        )
        defer { sqlite3_finalize(statement) }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW:
                let slot = try decodeSlot(statement)
                populated[slot.number] = slot
            case SQLITE_DONE:
                return try (1...9).map { rawValue in
                    let number = try PinnedSlotNumber(validating: rawValue)
                    return populated[number] ?? PinnedSlot(
                        number: number,
                        snapshot: nil,
                        revision: 0,
                        createdAt: nil,
                        updatedAt: nil
                    )
                }
            default:
                throw DatabaseError.stepFailed(database.lastErrorMessage)
            }
        }
    }

    func fetchSlot(_ number: PinnedSlotNumber) throws -> PinnedSlot? {
        let statement = try database.prepare(
            """
            SELECT slot_number, snapshot_kind, text_content, source_history_id,
                   revision, created_at, updated_at
            FROM pinned_slots WHERE slot_number = ? LIMIT 1;
            """
        )
        defer { sqlite3_finalize(statement) }
        try bindInt(number.rawValue, to: statement, index: 1)
        switch sqlite3_step(statement) {
        case SQLITE_ROW:
            return try decodeSlot(statement)
        case SQLITE_DONE:
            return nil
        default:
            throw DatabaseError.stepFailed(database.lastErrorMessage)
        }
    }

    @discardableResult
    func assign(
        _ snapshot: PinnedSlotSnapshot,
        to number: PinnedSlotNumber,
        expecting expectedState: PinnedSlotExpectedState
    ) throws -> PinnedSlot {
        let normalized = try normalizedSnapshot(snapshot)
        return try database.inTransaction {
            let current = try fetchSlot(number)
            switch (expectedState, current) {
            case (.empty, .some):
                throw PinnedSlotRepositoryError.replacementRequired(number)
            case (.empty, .none):
                break
            case (.occupied(let expectedRevision), .some(let slot))
                where slot.revision == expectedRevision:
                break
            case (.occupied, _):
                throw PinnedSlotRepositoryError.staleExpectedState(number)
            }

            let now = Date()
            let revision = (current?.revision ?? 0) + 1
            let createdAt = current?.createdAt ?? now
            try write(
                normalized,
                number: number,
                revision: revision,
                createdAt: createdAt,
                updatedAt: now
            )
            guard let stored = try fetchSlot(number) else {
                throw DatabaseError.stepFailed("Pinned slot write did not persist")
            }
            return stored
        }
    }

    func clear(_ number: PinnedSlotNumber) throws {
        let statement = try database.prepare("DELETE FROM pinned_slots WHERE slot_number = ?;")
        defer { sqlite3_finalize(statement) }
        try bindInt(number.rawValue, to: statement, index: 1)
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw DatabaseError.stepFailed(database.lastErrorMessage)
        }
    }

    func clearAll() throws {
        try database.execute("DELETE FROM pinned_slots;")
    }

    private func normalizedSnapshot(_ snapshot: PinnedSlotSnapshot) throws -> PinnedSlotSnapshot {
        switch snapshot {
        case .text(let text, let sourceHistoryID):
            guard text.isEmpty == false else { throw PinnedSlotRepositoryError.invalidSnapshot }
            return .text(text, sourceHistoryID: sourceHistoryID)
        case .customText(let text):
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard value.isEmpty == false,
                  value.count <= PinnedSlotSnapshot.maximumCustomTextCharacterCount else {
                throw PinnedSlotRepositoryError.invalidSnapshot
            }
            return .customText(value)
        }
    }

    private func write(
        _ snapshot: PinnedSlotSnapshot,
        number: PinnedSlotNumber,
        revision: Int,
        createdAt: Date,
        updatedAt: Date
    ) throws {
        let statement = try database.prepare(
            """
            INSERT INTO pinned_slots (
                slot_number, snapshot_kind, text_content, source_kind, source_history_id,
                revision, created_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(slot_number) DO UPDATE SET
                snapshot_kind = excluded.snapshot_kind,
                text_content = excluded.text_content,
                source_kind = excluded.source_kind,
                source_history_id = excluded.source_history_id,
                file_path = NULL,
                thumbnail_path = NULL,
                image_format = NULL,
                file_size = NULL,
                image_width = NULL,
                image_height = NULL,
                revision = excluded.revision,
                updated_at = excluded.updated_at;
            """
        )
        defer { sqlite3_finalize(statement) }

        let stored: (kind: String, text: String, sourceKind: String, historyID: Int64?)
        switch snapshot {
        case .text(let text, let sourceHistoryID):
            stored = ("text", text, "history", sourceHistoryID)
        case .customText(let text):
            stored = ("customText", text, "custom", nil)
        }
        try bindInt(number.rawValue, to: statement, index: 1)
        try bindText(stored.kind, to: statement, index: 2)
        try bindText(stored.text, to: statement, index: 3)
        try bindText(stored.sourceKind, to: statement, index: 4)
        if let historyID = stored.historyID {
            guard sqlite3_bind_int64(statement, 5, historyID) == SQLITE_OK else {
                throw DatabaseError.bindFailed(database.lastErrorMessage)
            }
        } else {
            guard sqlite3_bind_null(statement, 5) == SQLITE_OK else {
                throw DatabaseError.bindFailed(database.lastErrorMessage)
            }
        }
        try bindInt(revision, to: statement, index: 6)
        try bindText(dateCodec.string(from: createdAt), to: statement, index: 7)
        try bindText(dateCodec.string(from: updatedAt), to: statement, index: 8)
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw DatabaseError.stepFailed(database.lastErrorMessage)
        }
    }

    private func decodeSlot(_ statement: OpaquePointer?) throws -> PinnedSlot {
        let number = try PinnedSlotNumber(validating: Int(sqlite3_column_int(statement, 0)))
        guard let kindText = sqlite3_column_text(statement, 1),
              let contentText = sqlite3_column_text(statement, 2) else {
            throw PinnedSlotRepositoryError.invalidSnapshot
        }
        let kind = String(cString: kindText)
        let content = String(cString: contentText)
        let snapshot: PinnedSlotSnapshot
        switch kind {
        case "text":
            let historyID = sqlite3_column_type(statement, 3) == SQLITE_NULL
                ? nil
                : sqlite3_column_int64(statement, 3)
            snapshot = .text(content, sourceHistoryID: historyID)
        case "customText":
            snapshot = .customText(content)
        default:
            throw PinnedSlotRepositoryError.invalidSnapshot
        }
        return PinnedSlot(
            number: number,
            snapshot: snapshot,
            revision: Int(sqlite3_column_int64(statement, 4)),
            createdAt: decodeDate(statement, column: 5),
            updatedAt: decodeDate(statement, column: 6)
        )
    }

    private func decodeDate(_ statement: OpaquePointer?, column: Int32) -> Date? {
        guard let value = sqlite3_column_text(statement, column) else { return nil }
        return dateCodec.date(from: String(cString: value))
    }

    private func bindText(_ value: String, to statement: OpaquePointer?, index: Int32) throws {
        guard sqlite3_bind_text(statement, index, value, -1, SQLITE_TRANSIENT) == SQLITE_OK else {
            throw DatabaseError.bindFailed(database.lastErrorMessage)
        }
    }

    private func bindInt(_ value: Int, to statement: OpaquePointer?, index: Int32) throws {
        guard sqlite3_bind_int64(statement, index, sqlite3_int64(value)) == SQLITE_OK else {
            throw DatabaseError.bindFailed(database.lastErrorMessage)
        }
    }
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
