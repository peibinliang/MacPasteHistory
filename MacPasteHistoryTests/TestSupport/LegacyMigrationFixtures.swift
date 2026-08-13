import SQLite3

@testable import MacPasteHistory

/// Programmatic migration fixtures whose SQL is frozen from immutable repository history.
///
/// This is intentionally not described as an application-created database fixture. The V4 SQL and
/// migration loop are copied from tag `v1.0.5` at commit
/// `6675a9b5d345d8c119de03099f318784383ea4b0`. The V5 SQL is copied from the immutable Pinned Slots
/// migration commit `376b10918e42265b8258eca2737cc03ef89cb396`.
enum LegacyMigrationFixtures {
    static func createPublishedV105V4(on database: DatabaseConnection) throws {
        try PublishedV105Migrator(database: database).migrate()
    }

    static func createPinnedSlotsV5(on database: DatabaseConnection) throws {
        try createPublishedV105V4(on: database)
        try database.inTransaction {
            try database.execute(createPinnedSlotsSQL)
            try recordMigration(
                version: 5,
                name: "create_pinned_slots",
                database: database
            )
        }
    }

    /// Runs the migration behavior of the published V1.0.5 source against an existing database.
    static func reopenWithPublishedV105(on database: DatabaseConnection) throws {
        try PublishedV105Migrator(database: database).migrate()
    }

    fileprivate static func recordMigration(
        version: Int32,
        name: String,
        database: DatabaseConnection
    ) throws {
        let statement = try database.prepare(
            "INSERT INTO schema_migrations (version, name) VALUES (?, ?);"
        )
        defer { sqlite3_finalize(statement) }
        guard sqlite3_bind_int(statement, 1, version) == SQLITE_OK,
              sqlite3_bind_text(statement, 2, name, -1, SQLITE_TRANSIENT) == SQLITE_OK else {
            throw DatabaseError.bindFailed(database.lastErrorMessage)
        }
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw DatabaseError.stepFailed(database.lastErrorMessage)
        }
    }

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
}

private final class PublishedV105Migrator {
    private let database: DatabaseConnection

    init(database: DatabaseConnection) {
        self.database = database
    }

    func migrate() throws {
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
    }

    private func applyMigration(version: Int32, name: String, sql: String) throws {
        guard try hasAppliedMigration(version: version) == false else { return }
        try database.inTransaction {
            try database.execute(sql)
            try LegacyMigrationFixtures.recordMigration(
                version: version,
                name: name,
                database: database
            )
        }
    }

    private func hasAppliedMigration(version: Int32) throws -> Bool {
        let statement = try database.prepare(
            "SELECT 1 FROM schema_migrations WHERE version = ? LIMIT 1;"
        )
        defer { sqlite3_finalize(statement) }
        guard sqlite3_bind_int(statement, 1, version) == SQLITE_OK else {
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
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
