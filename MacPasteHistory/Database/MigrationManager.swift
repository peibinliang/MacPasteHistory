import Foundation
import SQLite3

enum MigrationError: LocalizedError, Equatable {
    case searchV2Unavailable
    case searchV2CoverageMismatch

    var errorDescription: String? {
        switch self {
        case .searchV2Unavailable:
            return "FTS5 trigram search is unavailable"
        case .searchV2CoverageMismatch:
            return "FTS5 search index coverage verification failed"
        }
    }
}

struct FTS5MigrationHooks {
    let afterRebuildBeforeVerification: () throws -> Void

    init(afterRebuildBeforeVerification: @escaping () throws -> Void = {}) {
        self.afterRebuildBeforeVerification = afterRebuildBeforeVerification
    }
}

final class MigrationManager {
    private let database: DatabaseConnection
    private let capabilityProbe: () throws -> FTS5Capabilities
    private let migrationHooks: FTS5MigrationHooks

    init(
        database: DatabaseConnection,
        capabilityProbe: (() throws -> FTS5Capabilities)? = nil,
        migrationHooks: FTS5MigrationHooks = FTS5MigrationHooks()
    ) {
        self.database = database
        self.capabilityProbe = capabilityProbe ?? {
            try FTS5CapabilityProbe(database: database).probe()
        }
        self.migrationHooks = migrationHooks
    }

    func migrate() throws -> SearchV2Capability {
        try database.execute(
            """
            CREATE TABLE IF NOT EXISTS schema_migrations (
                version INTEGER PRIMARY KEY,
                name TEXT NOT NULL,
                applied_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP
            );
            """
        )
        try applyMigration(version: 1, name: "create_clipboard_history", sql: Self.createClipboardHistorySQL)
        try applyMigration(version: 2, name: "add_image_format_to_clipboard_history", sql: Self.addImageFormatSQL)
        try applyMigration(version: 3, name: "enhanced_search_content_actions", sql: Self.enhancedHistorySQL)
        try applyMigration(version: 4, name: "create_ai_token_usage", sql: Self.createAITokenUsageSQL)
        try applyMigration(version: 5, name: "create_pinned_slots", sql: Self.createPinnedSlotsSQL)
        try applyMigration(
            version: 6,
            name: "create_tags_and_smart_collections",
            sql: Self.createTagsAndSmartCollectionsSQL
        )
        return try applyFTS5SearchMigration()
    }

    private func applyFTS5SearchMigration() throws -> SearchV2Capability {
        let version = 7
        if try hasAppliedMigration(version: version) {
            let capabilities = try capabilityProbe()
            guard capabilities.isSearchV2Supported,
                  try hasExpectedFTS5SearchSchema() else {
                return .unavailable
            }
            return .available
        }

        let capabilities = try capabilityProbe()
        guard capabilities.isSearchV2Supported else {
            return .unavailable
        }

        try database.inTransaction {
            try database.execute(Self.createFTS5SearchSQL)
            try database.execute(
                "INSERT INTO clipboard_history_fts(clipboard_history_fts) VALUES('rebuild');"
            )
            try migrationHooks.afterRebuildBeforeVerification()
            try verifyFTS5Coverage()
            try database.execute(
                "INSERT INTO clipboard_history_fts(clipboard_history_fts) VALUES('integrity-check');"
            )
            try recordMigration(version: version, name: "create_fts5_search_index")
            try database.execute("PRAGMA user_version = 7;")
        }
        return .available
    }

    private func hasExpectedFTS5SearchSchema() throws -> Bool {
        guard try normalizedObjectSQL(type: "table", name: "clipboard_history_fts")
            == Self.normalizedSQL(Self.createFTS5TableSQL) else {
            return false
        }

        let expectedTriggers = [
            "clipboard_history_fts_ad": Self.deleteFTS5TriggerSQL,
            "clipboard_history_fts_ai": Self.insertFTS5TriggerSQL,
            "clipboard_history_fts_au_searchable_text": Self.updateFTS5TriggerSQL
        ]
        guard try fts5TriggerNames() == expectedTriggers.keys.sorted() else {
            return false
        }
        for (name, sql) in expectedTriggers {
            guard try normalizedObjectSQL(type: "trigger", name: name) == Self.normalizedSQL(sql) else {
                return false
            }
        }
        return true
    }

    private func normalizedObjectSQL(type: String, name: String) throws -> String? {
        let statement = try database.prepare(
            "SELECT sql FROM sqlite_schema WHERE type = ? AND name = ? LIMIT 1;"
        )
        defer { sqlite3_finalize(statement) }

        guard sqlite3_bind_text(statement, 1, type, -1, SQLITE_TRANSIENT) == SQLITE_OK,
              sqlite3_bind_text(statement, 2, name, -1, SQLITE_TRANSIENT) == SQLITE_OK else {
            throw DatabaseError.bindFailed(database.lastErrorMessage)
        }
        switch sqlite3_step(statement) {
        case SQLITE_ROW:
            guard let sql = sqlite3_column_text(statement, 0) else { return nil }
            return Self.normalizedSQL(String(cString: sql))
        case SQLITE_DONE:
            return nil
        default:
            throw DatabaseError.stepFailed(database.lastErrorMessage)
        }
    }

    private func fts5TriggerNames() throws -> [String] {
        let statement = try database.prepare(
            """
            SELECT name
            FROM sqlite_schema
            WHERE type = 'trigger'
              AND tbl_name = 'clipboard_history'
              AND name LIKE 'clipboard_history_fts_%'
            ORDER BY name ASC;
            """
        )
        defer { sqlite3_finalize(statement) }

        var names: [String] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW:
                guard let name = sqlite3_column_text(statement, 0) else {
                    throw DatabaseError.stepFailed("Missing FTS5 trigger name")
                }
                names.append(String(cString: name))
            case SQLITE_DONE:
                return names
            default:
                throw DatabaseError.stepFailed(database.lastErrorMessage)
            }
        }
    }

    private static func normalizedSQL(_ sql: String) -> String {
        sql.unicodeScalars
            .filter { CharacterSet.whitespacesAndNewlines.contains($0) == false && $0 != ";" }
            .map(String.init)
            .joined()
            .lowercased()
    }

    private func verifyFTS5Coverage() throws {
        let baseRowIDs = try rowIDs(
            sql: "SELECT id FROM clipboard_history ORDER BY id ASC;"
        )
        let indexRowIDs = try rowIDs(
            sql: "SELECT id FROM clipboard_history_fts_docsize ORDER BY id ASC;"
        )
        guard baseRowIDs == indexRowIDs else {
            throw MigrationError.searchV2CoverageMismatch
        }
    }

    private func rowIDs(sql: String) throws -> [Int64] {
        let statement = try database.prepare(sql)
        defer { sqlite3_finalize(statement) }

        var rowIDs: [Int64] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW:
                rowIDs.append(sqlite3_column_int64(statement, 0))
            case SQLITE_DONE:
                return rowIDs
            default:
                throw DatabaseError.stepFailed(database.lastErrorMessage)
            }
        }
    }

    private func applyMigration(version: Int, name: String, sql: String) throws {
        if try hasAppliedMigration(version: version) {
            return
        }

        try database.inTransaction {
            try database.execute(sql)
            try recordMigration(version: version, name: name)
        }
    }

    private func recordMigration(version: Int, name: String) throws {
        let statement = try database.prepare(
            "INSERT INTO schema_migrations (version, name) VALUES (?, ?);"
        )
        defer { sqlite3_finalize(statement) }

        guard sqlite3_bind_int(statement, 1, Int32(version)) == SQLITE_OK else {
            throw DatabaseError.bindFailed(database.lastErrorMessage)
        }
        guard sqlite3_bind_text(statement, 2, name, -1, SQLITE_TRANSIENT) == SQLITE_OK else {
            throw DatabaseError.bindFailed(database.lastErrorMessage)
        }
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw DatabaseError.stepFailed(database.lastErrorMessage)
        }
    }

    private func hasAppliedMigration(version: Int) throws -> Bool {
        let statement = try database.prepare("SELECT 1 FROM schema_migrations WHERE version = ? LIMIT 1;")
        defer {
            sqlite3_finalize(statement)
        }
        guard sqlite3_bind_int(statement, 1, Int32(version)) == SQLITE_OK else {
            throw DatabaseError.bindFailed(database.lastErrorMessage)
        }
        switch sqlite3_step(statement) {
        case SQLITE_ROW:
            return true
        case SQLITE_DONE:
            return false
        default:
            throw DatabaseError.stepFailed(database.lastErrorMessage)
        }
    }

    private static let createClipboardHistorySQL = """
    CREATE TABLE IF NOT EXISTS clipboard_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        content_type TEXT NOT NULL,
        text_content TEXT,
        file_path TEXT,
        thumbnail_path TEXT,
        source_app TEXT,
        source_bundle_id TEXT,
        content_hash TEXT NOT NULL,
        text_length INTEGER NOT NULL DEFAULT 0,
        file_size INTEGER,
        image_width INTEGER,
        image_height INTEGER,
        is_favorite INTEGER NOT NULL DEFAULT 0,
        is_sensitive INTEGER NOT NULL DEFAULT 0,
        created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
        updated_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP
    );

    CREATE UNIQUE INDEX IF NOT EXISTS idx_clipboard_hash
    ON clipboard_history(content_hash);

    CREATE INDEX IF NOT EXISTS idx_clipboard_created_at
    ON clipboard_history(created_at);

    CREATE INDEX IF NOT EXISTS idx_clipboard_content_type
    ON clipboard_history(content_type);

    CREATE INDEX IF NOT EXISTS idx_clipboard_favorite
    ON clipboard_history(is_favorite);

    CREATE INDEX IF NOT EXISTS idx_clipboard_text_content
    ON clipboard_history(text_content);
    """

    private static let addImageFormatSQL = """
    ALTER TABLE clipboard_history
    ADD COLUMN image_format TEXT;
    """

    private static let enhancedHistorySQL = """
    ALTER TABLE clipboard_history ADD COLUMN searchable_text TEXT;
    ALTER TABLE clipboard_history ADD COLUMN detected_type TEXT;
    ALTER TABLE clipboard_history ADD COLUMN user_override_type TEXT;
    ALTER TABLE clipboard_history ADD COLUMN detection_confidence REAL;
    ALTER TABLE clipboard_history ADD COLUMN detection_version INTEGER;
    ALTER TABLE clipboard_history ADD COLUMN detected_at DATETIME;
    ALTER TABLE clipboard_history ADD COLUMN first_captured_at DATETIME;
    ALTER TABLE clipboard_history ADD COLUMN last_captured_at DATETIME;
    ALTER TABLE clipboard_history ADD COLUMN capture_count INTEGER NOT NULL DEFAULT 1;
    ALTER TABLE clipboard_history ADD COLUMN reuse_copy_count INTEGER NOT NULL DEFAULT 0;
    ALTER TABLE clipboard_history ADD COLUMN paste_count INTEGER NOT NULL DEFAULT 0;
    ALTER TABLE clipboard_history ADD COLUMN last_reuse_copied_at DATETIME;
    ALTER TABLE clipboard_history ADD COLUMN last_pasted_at DATETIME;
    ALTER TABLE clipboard_history ADD COLUMN ocr_status TEXT NOT NULL DEFAULT 'notStarted';
    ALTER TABLE clipboard_history ADD COLUMN ocr_text TEXT;
    ALTER TABLE clipboard_history ADD COLUMN ocr_updated_at DATETIME;
    ALTER TABLE clipboard_history ADD COLUMN ocr_error_code TEXT;
    ALTER TABLE clipboard_history ADD COLUMN derived_from_history_id INTEGER
        REFERENCES clipboard_history(id) ON DELETE SET NULL;
    ALTER TABLE clipboard_history ADD COLUMN derived_action_id TEXT;
    ALTER TABLE clipboard_history ADD COLUMN derived_action_summary TEXT;
    ALTER TABLE clipboard_history ADD COLUMN derived_at DATETIME;
    ALTER TABLE clipboard_history ADD COLUMN derived_source_preview TEXT;
    ALTER TABLE clipboard_history ADD COLUMN derived_source_hash TEXT;

    UPDATE clipboard_history
    SET searchable_text = COALESCE(text_content, ''),
        first_captured_at = created_at,
        last_captured_at = created_at
    WHERE first_captured_at IS NULL
       OR last_captured_at IS NULL
       OR searchable_text IS NULL;

    CREATE TABLE clipboard_capture_events (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        history_id INTEGER NOT NULL,
        source_app TEXT,
        source_bundle_id TEXT,
        captured_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
        FOREIGN KEY(history_id) REFERENCES clipboard_history(id) ON DELETE CASCADE
    );

    CREATE TABLE clipboard_capture_event_summaries (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        history_id INTEGER NOT NULL,
        source_key TEXT NOT NULL,
        source_app TEXT,
        source_bundle_id TEXT,
        capture_count INTEGER NOT NULL DEFAULT 0,
        first_captured_at DATETIME NOT NULL,
        last_captured_at DATETIME NOT NULL,
        UNIQUE(history_id, source_key),
        FOREIGN KEY(history_id) REFERENCES clipboard_history(id) ON DELETE CASCADE
    );

    CREATE INDEX idx_clipboard_last_captured_at
    ON clipboard_history(last_captured_at DESC);

    CREATE INDEX idx_clipboard_detected_type
    ON clipboard_history(detected_type);

    CREATE INDEX idx_clipboard_user_override_type
    ON clipboard_history(user_override_type);

    CREATE INDEX idx_clipboard_last_pasted_at
    ON clipboard_history(last_pasted_at DESC);

    CREATE INDEX idx_capture_events_history_time
    ON clipboard_capture_events(history_id, captured_at DESC);

    CREATE INDEX idx_capture_events_captured_at
    ON clipboard_capture_events(captured_at);
    """

    private static let createAITokenUsageSQL = """
    CREATE TABLE ai_token_usage (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        request_id TEXT NOT NULL UNIQUE,
        provider TEXT NOT NULL,
        model_identifier TEXT NOT NULL,
        input_tokens INTEGER NOT NULL CHECK (input_tokens >= 0),
        output_tokens INTEGER NOT NULL CHECK (output_tokens >= 0),
        total_tokens INTEGER NOT NULL CHECK (total_tokens >= 0),
        cached_input_tokens INTEGER CHECK (cached_input_tokens IS NULL OR cached_input_tokens >= 0),
        created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP
    );

    CREATE INDEX idx_ai_token_usage_model_created_at
    ON ai_token_usage(model_identifier, created_at DESC);

    CREATE INDEX idx_ai_token_usage_created_at
    ON ai_token_usage(created_at DESC);
    """

    private static let createPinnedSlotsSQL = """
    CREATE TABLE pinned_slots (
        slot_number INTEGER PRIMARY KEY CHECK(slot_number BETWEEN 1 AND 9),
        snapshot_kind TEXT NOT NULL CHECK(snapshot_kind IN ('text', 'customText', 'image')),
        text_content TEXT,
        source_kind TEXT,
        source_history_id INTEGER,
        file_path TEXT,
        thumbnail_path TEXT,
        image_format TEXT,
        file_size INTEGER CHECK(file_size IS NULL OR file_size >= 0),
        image_width INTEGER CHECK(image_width IS NULL OR image_width > 0),
        image_height INTEGER CHECK(image_height IS NULL OR image_height > 0),
        revision INTEGER NOT NULL DEFAULT 1 CHECK(revision > 0),
        reuse_copy_count INTEGER NOT NULL DEFAULT 0 CHECK(reuse_copy_count >= 0),
        paste_count INTEGER NOT NULL DEFAULT 0 CHECK(paste_count >= 0),
        last_reuse_copied_at DATETIME,
        last_pasted_at DATETIME,
        created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
        updated_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP
    );
    """

    private static let createTagsAndSmartCollectionsSQL = """
    CREATE TABLE tags (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        normalized_key TEXT NOT NULL UNIQUE,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        CHECK(length(name) > 0),
        CHECK(length(normalized_key) > 0)
    );

    CREATE TABLE history_tags (
        history_id INTEGER NOT NULL REFERENCES clipboard_history(id) ON DELETE CASCADE,
        tag_id INTEGER NOT NULL REFERENCES tags(id) ON DELETE CASCADE,
        created_at TEXT NOT NULL,
        PRIMARY KEY (history_id, tag_id)
    );

    CREATE INDEX idx_history_tags_tag_history
    ON history_tags(tag_id, history_id);

    CREATE TABLE smart_collections (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        normalized_name_key TEXT NOT NULL UNIQUE,
        query TEXT NOT NULL,
        query_version INTEGER NOT NULL,
        sort_order INTEGER NOT NULL UNIQUE,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        CHECK(length(name) > 0),
        CHECK(length(normalized_name_key) > 0),
        CHECK(length(query) > 0),
        CHECK(query_version > 0),
        CHECK(sort_order >= 0)
    );
    """

    private static let createFTS5TableSQL = """
    CREATE VIRTUAL TABLE clipboard_history_fts USING fts5(
        searchable_text,
        content='clipboard_history',
        content_rowid='id',
        tokenize='trigram'
    );
    """

    private static let insertFTS5TriggerSQL = """
    CREATE TRIGGER clipboard_history_fts_ai
    AFTER INSERT ON clipboard_history
    BEGIN
        INSERT INTO clipboard_history_fts(rowid, searchable_text)
        VALUES (new.id, new.searchable_text);
    END;
    """

    private static let deleteFTS5TriggerSQL = """
    CREATE TRIGGER clipboard_history_fts_ad
    AFTER DELETE ON clipboard_history
    BEGIN
        INSERT INTO clipboard_history_fts(clipboard_history_fts, rowid, searchable_text)
        VALUES ('delete', old.id, old.searchable_text);
    END;
    """

    private static let updateFTS5TriggerSQL = """
    CREATE TRIGGER clipboard_history_fts_au_searchable_text
    AFTER UPDATE OF searchable_text ON clipboard_history
    BEGIN
        INSERT INTO clipboard_history_fts(clipboard_history_fts, rowid, searchable_text)
        VALUES ('delete', old.id, old.searchable_text);
        INSERT INTO clipboard_history_fts(rowid, searchable_text)
        VALUES (new.id, new.searchable_text);
    END;
    """

    private static let createFTS5SearchSQL = """
    \(createFTS5TableSQL)
    \(insertFTS5TriggerSQL)
    \(deleteFTS5TriggerSQL)
    \(updateFTS5TriggerSQL)
    """
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
