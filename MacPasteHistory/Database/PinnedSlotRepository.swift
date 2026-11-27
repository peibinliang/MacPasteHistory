import Foundation
import SQLite3

final class PinnedSlotRepository: @unchecked Sendable {
    private let database: DatabaseConnection
    private let dateCodec = SQLiteDateCodec()

    init(database: DatabaseConnection) {
        self.database = database
    }

    func makeIndependentRepository() throws -> PinnedSlotRepository {
        PinnedSlotRepository(database: try DatabaseConnection(databaseURL: database.databaseURL))
    }

    func fetchSlots() throws -> [PinnedSlot] {
        try database.synchronized {
            var populated: [PinnedSlotNumber: PinnedSlot] = [:]
            let statement = try database.prepare(
                """
                SELECT slot_number, snapshot_kind, text_content, source_history_id,
                       file_path, thumbnail_path, image_format, file_size,
                       image_width, image_height, revision, reuse_copy_count, paste_count,
                       last_reuse_copied_at, last_pasted_at, created_at, updated_at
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
                            usage: .zero,
                            createdAt: nil,
                            updatedAt: nil
                        )
                    }
                default:
                    throw DatabaseError.stepFailed(database.lastErrorMessage)
                }
            }
        }
    }

    func fetchSlot(_ number: PinnedSlotNumber) throws -> PinnedSlot? {
        try database.synchronized {
            let statement = try database.prepare(
                """
                SELECT slot_number, snapshot_kind, text_content, source_history_id,
                       file_path, thumbnail_path, image_format, file_size,
                       image_width, image_height, revision, reuse_copy_count, paste_count,
                       last_reuse_copied_at, last_pasted_at, created_at, updated_at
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

            return try persist(normalized, to: number, replacing: current)
        }
    }

    @discardableResult
    func assign(
        _ snapshot: PinnedSlotSnapshot,
        to number: PinnedSlotNumber,
        ifUnchangedFrom expected: PinnedSlot?
    ) throws -> PinnedSlot {
        let normalized = try normalizedSnapshot(snapshot)
        return try database.inTransaction {
            let current = try fetchSlot(number)
            guard slotState(current, matches: expected) else {
                throw PinnedSlotRepositoryError.staleExpectedState(number)
            }
            return try persist(normalized, to: number, replacing: current)
        }
    }

    func clear(_ number: PinnedSlotNumber) throws {
        try database.synchronized {
            let statement = try database.prepare("DELETE FROM pinned_slots WHERE slot_number = ?;")
            defer { sqlite3_finalize(statement) }
            try bindInt(number.rawValue, to: statement, index: 1)
            guard sqlite3_step(statement) == SQLITE_DONE else {
                throw DatabaseError.stepFailed(database.lastErrorMessage)
            }
        }
    }

    func clear(_ number: PinnedSlotNumber, ifUnchangedFrom expected: PinnedSlot?) throws {
        try database.inTransaction {
            let current = try fetchSlot(number)
            guard slotState(current, matches: expected) else {
                throw PinnedSlotRepositoryError.staleExpectedState(number)
            }
            try clear(number)
        }
    }

    func clearAll() throws {
        try database.execute("DELETE FROM pinned_slots;")
    }

    func clearAll(ifUnchangedFrom expectedSlots: [PinnedSlot]) throws {
        try database.inTransaction {
            for expected in expectedSlots {
                let expectedRow = expected.snapshot == nil ? nil : expected
                let current = try fetchSlot(expected.number)
                guard slotState(current, matches: expectedRow) else {
                    throw PinnedSlotRepositoryError.staleExpectedState(expected.number)
                }
            }
            try clearAll()
        }
    }

    func recordReuseCopy(slotNumber: PinnedSlotNumber, at date: Date) throws {
        try recordUsage(
            slotNumber: slotNumber,
            countColumn: "reuse_copy_count",
            dateColumn: "last_reuse_copied_at",
            at: date
        )
    }

    func recordPaste(slotNumber: PinnedSlotNumber, at date: Date) throws {
        try recordUsage(
            slotNumber: slotNumber,
            countColumn: "paste_count",
            dateColumn: "last_pasted_at",
            at: date
        )
    }

    private func recordUsage(
        slotNumber: PinnedSlotNumber,
        countColumn: String,
        dateColumn: String,
        at date: Date
    ) throws {
        try database.synchronized {
            let statement = try database.prepare(
                "UPDATE pinned_slots SET \(countColumn) = \(countColumn) + 1, \(dateColumn) = ? WHERE slot_number = ?;"
            )
            defer { sqlite3_finalize(statement) }
            try bindText(dateCodec.string(from: date), to: statement, index: 1)
            try bindInt(slotNumber.rawValue, to: statement, index: 2)
            guard sqlite3_step(statement) == SQLITE_DONE else {
                throw DatabaseError.stepFailed(database.lastErrorMessage)
            }
            guard let handle = database.handle else {
                throw DatabaseError.stepFailed("Database is closed")
            }
            guard sqlite3_changes(handle) == 1 else {
                throw PinnedSlotRepositoryError.slotNotFound(slotNumber)
            }
        }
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
        case .image(let image):
            guard image.fileURL.isFileURL,
                  image.thumbnailURL.isFileURL,
                  image.fileSize >= 0,
                  image.width > 0,
                  image.height > 0 else {
                throw PinnedSlotRepositoryError.invalidSnapshot
            }
            return .image(image)
        }
    }

    private func slotState(_ current: PinnedSlot?, matches expected: PinnedSlot?) -> Bool {
        switch (current, expected) {
        case (.none, .none):
            return true
        case let (.some(current), .some(expected)):
            return current.number == expected.number
                && current.revision == expected.revision
                && current.snapshot == expected.snapshot
        default:
            return false
        }
    }

    private func persist(
        _ snapshot: PinnedSlotSnapshot,
        to number: PinnedSlotNumber,
        replacing current: PinnedSlot?
    ) throws -> PinnedSlot {
        let now = Date()
        let revision = (current?.revision ?? 0) + 1
        let createdAt = current?.createdAt ?? now
        try write(
            snapshot,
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
                file_path, thumbnail_path, image_format, file_size, image_width, image_height,
                revision, created_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(slot_number) DO UPDATE SET
                snapshot_kind = excluded.snapshot_kind,
                text_content = excluded.text_content,
                source_kind = excluded.source_kind,
                source_history_id = excluded.source_history_id,
                file_path = excluded.file_path,
                thumbnail_path = excluded.thumbnail_path,
                image_format = excluded.image_format,
                file_size = excluded.file_size,
                image_width = excluded.image_width,
                image_height = excluded.image_height,
                revision = excluded.revision,
                updated_at = excluded.updated_at;
            """
        )
        defer { sqlite3_finalize(statement) }

        let stored: (
            kind: String, text: String?, sourceKind: String, historyID: Int64?,
            filePath: String?, thumbnailPath: String?, format: String?,
            fileSize: Int?, width: Int?, height: Int?
        )
        switch snapshot {
        case .text(let text, let sourceHistoryID):
            stored = ("text", text, "history", sourceHistoryID, nil, nil, nil, nil, nil, nil)
        case .customText(let text):
            stored = ("customText", text, "custom", nil, nil, nil, nil, nil, nil, nil)
        case .image(let image):
            stored = (
                "image", nil, "history", image.sourceHistoryID,
                image.fileURL.path, image.thumbnailURL.path, image.format.rawValue,
                image.fileSize, image.width, image.height
            )
        }
        try bindInt(number.rawValue, to: statement, index: 1)
        try bindText(stored.kind, to: statement, index: 2)
        try bindNullableText(stored.text, to: statement, index: 3)
        try bindText(stored.sourceKind, to: statement, index: 4)
        try bindNullableInt64(stored.historyID, to: statement, index: 5)
        try bindNullableText(stored.filePath, to: statement, index: 6)
        try bindNullableText(stored.thumbnailPath, to: statement, index: 7)
        try bindNullableText(stored.format, to: statement, index: 8)
        try bindNullableInt(stored.fileSize, to: statement, index: 9)
        try bindNullableInt(stored.width, to: statement, index: 10)
        try bindNullableInt(stored.height, to: statement, index: 11)
        try bindInt(revision, to: statement, index: 12)
        try bindText(dateCodec.string(from: createdAt), to: statement, index: 13)
        try bindText(dateCodec.string(from: updatedAt), to: statement, index: 14)
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw DatabaseError.stepFailed(database.lastErrorMessage)
        }
    }

    private func decodeSlot(_ statement: OpaquePointer?) throws -> PinnedSlot {
        let number = try PinnedSlotNumber(validating: Int(sqlite3_column_int(statement, 0)))
        guard let kindText = sqlite3_column_text(statement, 1) else {
            throw PinnedSlotRepositoryError.invalidSnapshot
        }
        let kind = String(cString: kindText)
        let snapshot: PinnedSlotSnapshot
        switch kind {
        case "text":
            guard let contentText = sqlite3_column_text(statement, 2) else {
                throw PinnedSlotRepositoryError.invalidSnapshot
            }
            let historyID = sqlite3_column_type(statement, 3) == SQLITE_NULL
                ? nil
                : sqlite3_column_int64(statement, 3)
            snapshot = .text(String(cString: contentText), sourceHistoryID: historyID)
        case "customText":
            guard let contentText = sqlite3_column_text(statement, 2) else {
                throw PinnedSlotRepositoryError.invalidSnapshot
            }
            snapshot = .customText(String(cString: contentText))
        case "image":
            guard let filePath = stringValue(statement, column: 4),
                  let thumbnailPath = stringValue(statement, column: 5),
                  let rawFormat = stringValue(statement, column: 6),
                  let format = ClipboardImageFormat(rawValue: rawFormat),
                  sqlite3_column_type(statement, 7) != SQLITE_NULL,
                  sqlite3_column_type(statement, 8) != SQLITE_NULL,
                  sqlite3_column_type(statement, 9) != SQLITE_NULL else {
                throw PinnedSlotRepositoryError.invalidSnapshot
            }
            let historyID = sqlite3_column_type(statement, 3) == SQLITE_NULL
                ? nil
                : sqlite3_column_int64(statement, 3)
            snapshot = .image(PinnedSlotImageSnapshot(
                fileURL: URL(fileURLWithPath: filePath),
                thumbnailURL: URL(fileURLWithPath: thumbnailPath),
                fileSize: Int(sqlite3_column_int64(statement, 7)),
                width: Int(sqlite3_column_int64(statement, 8)),
                height: Int(sqlite3_column_int64(statement, 9)),
                format: format,
                sourceHistoryID: historyID
            ))
        default:
            throw PinnedSlotRepositoryError.invalidSnapshot
        }
        return PinnedSlot(
            number: number,
            snapshot: snapshot,
            revision: Int(sqlite3_column_int64(statement, 10)),
            usage: PinnedSlotUsage(
                reuseCopyCount: Int(sqlite3_column_int64(statement, 11)),
                pasteCount: Int(sqlite3_column_int64(statement, 12)),
                lastReuseCopiedAt: decodeDate(statement, column: 13),
                lastPastedAt: decodeDate(statement, column: 14)
            ),
            createdAt: decodeDate(statement, column: 15),
            updatedAt: decodeDate(statement, column: 16)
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

    private func bindNullableText(_ value: String?, to statement: OpaquePointer?, index: Int32) throws {
        guard let value else {
            guard sqlite3_bind_null(statement, index) == SQLITE_OK else {
                throw DatabaseError.bindFailed(database.lastErrorMessage)
            }
            return
        }
        try bindText(value, to: statement, index: index)
    }

    private func bindNullableInt(_ value: Int?, to statement: OpaquePointer?, index: Int32) throws {
        guard let value else {
            guard sqlite3_bind_null(statement, index) == SQLITE_OK else {
                throw DatabaseError.bindFailed(database.lastErrorMessage)
            }
            return
        }
        try bindInt(value, to: statement, index: index)
    }

    private func bindNullableInt64(_ value: Int64?, to statement: OpaquePointer?, index: Int32) throws {
        let result = value.map { sqlite3_bind_int64(statement, index, $0) }
            ?? sqlite3_bind_null(statement, index)
        guard result == SQLITE_OK else {
            throw DatabaseError.bindFailed(database.lastErrorMessage)
        }
    }

    private func stringValue(_ statement: OpaquePointer?, column: Int32) -> String? {
        sqlite3_column_text(statement, column).map { String(cString: $0) }
    }

    private func bindInt(_ value: Int, to statement: OpaquePointer?, index: Int32) throws {
        guard sqlite3_bind_int64(statement, index, sqlite3_int64(value)) == SQLITE_OK else {
            throw DatabaseError.bindFailed(database.lastErrorMessage)
        }
    }
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
