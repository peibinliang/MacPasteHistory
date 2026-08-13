import CryptoKit
import Foundation
import SQLite3

@testable import MacPasteHistory

/// Programmatic migration fixtures whose SQL is frozen from immutable repository history.
///
/// This is intentionally not described as an application-created database fixture. The V4 SQL and
/// migration loop are copied from tag `v1.0.5` at commit
/// `6675a9b5d345d8c119de03099f318784383ea4b0`. The V5 SQL is copied from the immutable Pinned Slots
/// migration commit `376b10918e42265b8258eca2737cc03ef89cb396`.
enum LegacyMigrationFixtures {
    static let publishedV105Tag = "v1.0.5"
    static let publishedV105Commit = "6675a9b5d345d8c119de03099f318784383ea4b0"
    static let publishedV105UpgradeBaselineSHA256 =
        "c481c8aaee513ea08e9bcafa817446256acecc0b03c3abc9d76a58b42e066be0"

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

    /// Forces V5's migration-record insert to fail after the table DDL has executed.
    /// The trigger is installed outside MigrationManager's transaction so the test can prove the
    /// newly created `pinned_slots` table and version record roll back together.
    static func installV5RecordFailure(on database: DatabaseConnection) throws {
        try database.execute(
            """
            CREATE TRIGGER fail_v5_migration_record
            BEFORE INSERT ON schema_migrations
            WHEN NEW.version = 5
            BEGIN
                SELECT RAISE(ABORT, 'synthetic V5 migration-record failure');
            END;
            """
        )
    }

    /// Creates a source-attributed, read-only V1.0.5 V4 database/preferences/credential baseline.
    ///
    /// Every migration test must call `makeIsolatedCopy(named:)`; the authoritative baseline is
    /// never opened by the production migrator. The recorded digest binds all regular files and
    /// their relative paths so settings or credentials cannot drift independently of the database.
    static func createImmutablePublishedV105UpgradeBaseline() throws -> PublishedV105UpgradeBaseline {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("macpastehistory-v105-baseline-\(UUID().uuidString)", isDirectory: true)
        let databaseURL = rootURL.appendingPathComponent("history-v4.sqlite")
        let settingsURL = rootURL.appendingPathComponent("settings.plist")
        let credentialURL = rootURL.appendingPathComponent("ai-credential.fixture")
        let attributionURL = rootURL.appendingPathComponent("source-attribution.plist")
        do {
            try FileManager.default.createDirectory(
                at: rootURL,
                withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700]
            )
            let database = try DatabaseConnection(databaseURL: databaseURL)
            try createPublishedV105V4(on: database)
            try seedPublishedV105History(on: database)
            try database.execute(
                "UPDATE schema_migrations SET applied_at = '2026-01-05 09:00:00';"
            )
            try database.close()
            try writePublishedV105Settings(to: settingsURL)
            try Data("synthetic-local-credential-fixture".utf8).write(
                to: credentialURL,
                options: .withoutOverwriting
            )
            try writeSourceAttribution(to: attributionURL)
            for fileURL in [databaseURL, settingsURL, credentialURL, attributionURL] {
                try FileManager.default.setAttributes(
                    [.posixPermissions: 0o400],
                    ofItemAtPath: fileURL.path
                )
            }
            let checksum = try PublishedV105UpgradeBaseline.checksum(of: rootURL)
            guard checksum == publishedV105UpgradeBaselineSHA256 else {
                throw DatabaseError.invalidInput("Published V1.0.5 upgrade baseline checksum drifted")
            }
            return PublishedV105UpgradeBaseline(
                rootURL: rootURL,
                databaseURL: databaseURL,
                settingsURL: settingsURL,
                credentialURL: credentialURL,
                recordedChecksum: checksum
            )
        } catch {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: rootURL.path)
            try? FileManager.default.removeItem(at: rootURL)
            throw error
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

    private static func seedPublishedV105History(on database: DatabaseConnection) throws {
        try database.execute(
            """
            INSERT INTO clipboard_history (
                id, content_type, text_content, file_path, thumbnail_path,
                source_app, source_bundle_id, content_hash, text_length,
                file_size, image_width, image_height, is_favorite, is_sensitive,
                created_at, updated_at, image_format, searchable_text, detected_type,
                first_captured_at, last_captured_at, capture_count, reuse_copy_count,
                paste_count, ocr_status
            ) VALUES
                (1051, 'text', 'synthetic v105 upgrade searchable', NULL, NULL,
                 'Synthetic Editor', 'com.example.synthetic-editor', 'v105-text-hash', 32,
                 NULL, NULL, NULL, 1, 0,
                 '2026-01-05 10:00:00', '2026-01-05 10:04:00', NULL,
                 'synthetic v105 upgrade searchable', 'plainText',
                 '2026-01-05 10:00:00', '2026-01-05 10:04:00', 4, 2, 3, 'notStarted'),
                (1052, 'image', NULL, 'synthetic-images/v105-fixture.png',
                 'synthetic-images/v105-fixture-thumbnail.png', 'Synthetic Preview',
                 'com.example.synthetic-preview', 'v105-image-hash', 0,
                 2048, 64, 48, 0, 0,
                 '2026-01-05 11:00:00', '2026-01-05 11:00:00', 'png', '', 'image',
                 '2026-01-05 11:00:00', '2026-01-05 11:00:00', 1, 0, 0, 'notStarted');
            """
        )
    }

    private static func writePublishedV105Settings(to url: URL) throws {
        let fixedDate = Date(timeIntervalSince1970: 1_767_609_600)
        let blockedApps = [
            BlockedAppEntry(
                bundleID: "com.example.enabled",
                displayName: "Synthetic Enabled App",
                isEnabled: true,
                createdAt: fixedDate,
                updatedAt: fixedDate
            ),
            BlockedAppEntry(
                bundleID: "com.example.disabled",
                displayName: "Synthetic Disabled App",
                isEnabled: false,
                createdAt: fixedDate,
                updatedAt: fixedDate
            )
        ]
        let blockedData = try JSONEncoder().encode(blockedApps)
        guard let blockedJSON = String(data: blockedData, encoding: .utf8) else {
            throw DatabaseError.invalidInput("Synthetic blocked-app fixture is not UTF-8")
        }
        let values: [String: Any] = [
            UserDefaultsConfig.Key.shouldRecordText.rawValue: false,
            UserDefaultsConfig.Key.shouldRecordImage.rawValue: true,
            UserDefaultsConfig.Key.maxTextHistoryCount.rawValue: 321,
            UserDefaultsConfig.Key.maxImageHistoryCount.rawValue: 45,
            UserDefaultsConfig.Key.maxImageSizeInBytes.rawValue: 5_242_880,
            UserDefaultsConfig.Key.totalStorageCapInBytes.rawValue: 125_829_120,
            UserDefaultsConfig.Key.historyRetentionDays.rawValue: 42,
            UserDefaultsConfig.Key.launchAtStartup.rawValue: true,
            UserDefaultsConfig.Key.showDockIcon.rawValue: true,
            UserDefaultsConfig.Key.preferredLanguage.rawValue: "en",
            UserDefaultsConfig.Key.appAppearance.rawValue: AppAppearance.dark.rawValue,
            UserDefaultsConfig.Key.recordingPaused.rawValue: true,
            UserDefaultsConfig.Key.filterSensitiveContent.rawValue: true,
            UserDefaultsConfig.Key.hasAcknowledgedSensitiveContentRisk.rawValue: true,
            UserDefaultsConfig.Key.shortcutKeyCode.rawValue: 8,
            UserDefaultsConfig.Key.shortcutModifiers.rawValue: 1_280,
            UserDefaultsConfig.Key.automaticPasteEnabled.rawValue: true,
            UserDefaultsConfig.Key.aiModelIdentifier.rawValue: "synthetic-v105-model",
            UserDefaultsConfig.Key.hasAcknowledgedAIRemoteProcessing.rawValue: true,
            UserDefaultsConfig.Key.aiTranslationTarget.rawValue: AITranslationTarget.english.rawValue,
            UserDefaultsConfig.Key.blockedApps.rawValue: blockedJSON
        ]
        let data = try PropertyListSerialization.data(
            fromPropertyList: values,
            format: .xml,
            options: 0
        )
        try data.write(to: url, options: .withoutOverwriting)
    }

    private static func writeSourceAttribution(to url: URL) throws {
        let values: [String: Any] = [
            "sourceTag": publishedV105Tag,
            "sourceCommit": publishedV105Commit,
            "databaseSchemaVersion": 4,
            "fixtureData": "Synthetic payloads only",
            "migrationSource": "PublishedV105Migrator frozen in LegacyMigrationFixtures.swift"
        ]
        let data = try PropertyListSerialization.data(
            fromPropertyList: values,
            format: .xml,
            options: 0
        )
        try data.write(to: url, options: .withoutOverwriting)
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

struct PublishedV105UpgradeBaseline {
    let rootURL: URL
    let databaseURL: URL
    let settingsURL: URL
    let credentialURL: URL
    let recordedChecksum: String

    func currentChecksum() throws -> String {
        try Self.checksum(of: rootURL)
    }

    func makeIsolatedCopy(named name: String) throws -> PublishedV105UpgradeCandidate {
        let safeName = name.replacingOccurrences(
            of: "[^A-Za-z0-9._-]",
            with: "-",
            options: .regularExpression
        )
        guard safeName.isEmpty == false else {
            throw DatabaseError.invalidInput("Upgrade candidate name is empty")
        }
        guard try currentChecksum() == recordedChecksum else {
            throw DatabaseError.invalidInput("Published V1.0.5 baseline checksum changed")
        }
        let candidateRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "macpastehistory-v105-upgrade-\(safeName)-\(UUID().uuidString)",
                isDirectory: true
            )
        try FileManager.default.copyItem(at: rootURL, to: candidateRoot)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: candidateRoot.path)
        for filename in ["history-v4.sqlite", "settings.plist", "ai-credential.fixture", "source-attribution.plist"] {
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o600],
                ofItemAtPath: candidateRoot.appendingPathComponent(filename).path
            )
        }
        return PublishedV105UpgradeCandidate(rootURL: candidateRoot)
    }

    func remove() {
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: rootURL.path)
        try? FileManager.default.removeItem(at: rootURL)
    }

    static func checksum(of rootURL: URL) throws -> String {
        guard let enumerator = FileManager.default.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            throw DatabaseError.invalidInput("Unable to enumerate upgrade fixture")
        }
        let fileURLs = enumerator.compactMap { $0 as? URL }.filter { url in
            (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }.sorted { $0.path < $1.path }
        var digestInput = Data()
        for fileURL in fileURLs {
            let relativePath = String(fileURL.path.dropFirst(rootURL.path.count + 1))
            digestInput.append(Data(relativePath.utf8))
            digestInput.append(0)
            digestInput.append(try Data(contentsOf: fileURL, options: .uncached))
            digestInput.append(0)
        }
        return SHA256.hash(data: digestInput).map { String(format: "%02x", $0) }.joined()
    }
}

struct PublishedV105UpgradeCandidate {
    let rootURL: URL

    var databaseURL: URL { rootURL.appendingPathComponent("history-v4.sqlite") }
    var settingsURL: URL { rootURL.appendingPathComponent("settings.plist") }
    var credentialURL: URL { rootURL.appendingPathComponent("ai-credential.fixture") }

    func installSettings(inPersistentDomain suiteName: String) throws {
        guard let values = NSDictionary(contentsOf: settingsURL) as? [String: Any],
              let defaults = UserDefaults(suiteName: suiteName) else {
            throw DatabaseError.invalidInput("Unable to load published V1.0.5 settings fixture")
        }
        defaults.setPersistentDomain(values, forName: suiteName)
    }

    func remove() {
        try? FileManager.default.removeItem(at: rootURL)
    }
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
