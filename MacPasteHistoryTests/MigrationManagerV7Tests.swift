import SQLite3
import XCTest

@testable import MacPasteHistory

final class MigrationManagerV7Tests: XCTestCase {
    func testMigrate_whenDatabaseIsNew_shouldCreateExactExternalContentSchemaAndKeepDeleteJournal() throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }

        try MigrationManager(database: temporary.connection).migrate()

        XCTAssertEqual(try migrationCount(version: 7, database: temporary.connection), 1)
        XCTAssertEqual(try scalarInt("PRAGMA user_version;", database: temporary.connection), 7)
        XCTAssertEqual(try scalarText("PRAGMA journal_mode;", database: temporary.connection), "delete")
        XCTAssertEqual(
            normalizeSQL(try objectSQL(named: "clipboard_history_fts", database: temporary.connection)),
            normalizeSQL(
                """
                CREATE VIRTUAL TABLE clipboard_history_fts USING fts5(
                    searchable_text,
                    content='clipboard_history',
                    content_rowid='id',
                    tokenize='trigram'
                )
                """
            )
        )
        XCTAssertEqual(
            try triggerNames(database: temporary.connection),
            [
                "clipboard_history_fts_ad",
                "clipboard_history_fts_ai",
                "clipboard_history_fts_au_searchable_text"
            ]
        )
    }

    func testMigrate_whenVersion6DatabaseExists_shouldBackfillEveryExistingSearchableRow() throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        try createVersion6Baseline(database: temporary.connection)
        try insertHistory(id: 701, text: "alpha historical payload", database: temporary.connection)
        try insertHistory(id: 702, text: "beta historical payload", database: temporary.connection)

        try MigrationManager(database: temporary.connection).migrate()

        XCTAssertEqual(try matchedRowIDs("historical", database: temporary.connection), [701, 702])
        XCTAssertEqual(try scalarInt("SELECT COUNT(*) FROM clipboard_history;", database: temporary.connection), 2)
        XCTAssertEqual(try migrationCount(version: 7, database: temporary.connection), 1)
        XCTAssertEqual(try scalarInt("PRAGMA user_version;", database: temporary.connection), 7)
    }

    func testV7Triggers_shouldSynchronizeInsertDeleteAndSearchableTextUpdateUsingExternalContentProtocol() throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        try MigrationManager(database: temporary.connection).migrate()

        let triggerSQL = try triggerDefinitions(database: temporary.connection)
        XCTAssertEqual(Set(triggerSQL.keys), [
            "clipboard_history_fts_ai",
            "clipboard_history_fts_ad",
            "clipboard_history_fts_au_searchable_text"
        ])
        XCTAssertTrue(try XCTUnwrap(triggerSQL["clipboard_history_fts_ai"]).contains("AFTER INSERT"))
        XCTAssertTrue(try XCTUnwrap(triggerSQL["clipboard_history_fts_ad"]).contains("'delete'"))
        let updateTrigger = try XCTUnwrap(triggerSQL["clipboard_history_fts_au_searchable_text"])
        XCTAssertTrue(updateTrigger.contains("UPDATE OF searchable_text"))
        XCTAssertTrue(updateTrigger.contains("'delete'"))

        try insertHistory(id: 711, text: "inserted needle", database: temporary.connection)
        XCTAssertEqual(try matchedRowIDs("needle", database: temporary.connection), [711])

        try temporary.connection.execute(
            "UPDATE clipboard_history SET searchable_text = 'updated marker' WHERE id = 711;"
        )
        XCTAssertEqual(try matchedRowIDs("needle", database: temporary.connection), [])
        XCTAssertEqual(try matchedRowIDs("marker", database: temporary.connection), [711])

        try temporary.connection.execute("DELETE FROM clipboard_history WHERE id = 711;")
        XCTAssertEqual(try matchedRowIDs("marker", database: temporary.connection), [])
    }

    func testMigrate_whenV7DDLConflicts_shouldRollbackAndPreserveV6HistoryThenRetryCleanly() throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        try createVersion6Baseline(database: temporary.connection)
        try insertHistory(id: 721, text: "rollback survivor", database: temporary.connection)
        try temporary.connection.execute(
            "CREATE VIEW clipboard_history_fts AS SELECT 1 AS incompatible_schema;"
        )

        XCTAssertThrowsError(try MigrationManager(database: temporary.connection).migrate())

        XCTAssertEqual(try objectType(named: "clipboard_history_fts", database: temporary.connection), "view")
        XCTAssertEqual(try triggerNames(database: temporary.connection), [])
        XCTAssertEqual(try migrationCount(version: 7, database: temporary.connection), 0)
        XCTAssertEqual(try scalarInt("PRAGMA user_version;", database: temporary.connection), 6)
        XCTAssertEqual(
            try scalarText("SELECT searchable_text FROM clipboard_history WHERE id = 721;", database: temporary.connection),
            "rollback survivor"
        )

        try temporary.connection.execute("DROP VIEW clipboard_history_fts;")
        try MigrationManager(database: temporary.connection).migrate()

        XCTAssertEqual(try matchedRowIDs("survivor", database: temporary.connection), [721])
        XCTAssertEqual(try migrationCount(version: 7, database: temporary.connection), 1)
        XCTAssertEqual(try scalarInt("PRAGMA user_version;", database: temporary.connection), 7)
    }

    func testMigrate_whenFTS5TrigramIsUnavailable_shouldPreserveV6HistoryAndRemainRetryable() throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        try createVersion6Baseline(database: temporary.connection)
        try insertHistory(id: 731, text: "capability survivor", database: temporary.connection)
        let unsupportedCapabilities = FTS5Capabilities(
            supportsFTS5: true,
            supportsTrigramTokenizer: false
        )
        let unsupportedMigrator = MigrationManager(
            database: temporary.connection,
            capabilityProbe: { unsupportedCapabilities }
        )

        let unavailableCapability = try unsupportedMigrator.migrate()
        XCTAssertEqual(unavailableCapability, .unavailable)

        XCTAssertNil(try objectType(named: "clipboard_history_fts", database: temporary.connection))
        XCTAssertEqual(try triggerNames(database: temporary.connection), [])
        XCTAssertEqual(try migrationCount(version: 7, database: temporary.connection), 0)
        XCTAssertEqual(try scalarInt("PRAGMA user_version;", database: temporary.connection), 6)
        XCTAssertEqual(
            try scalarText(
                "SELECT searchable_text FROM clipboard_history WHERE id = 731;",
                database: temporary.connection
            ),
            "capability survivor"
        )
        let repository = ClipboardHistoryRepository(database: temporary.connection)
        let captured = try repository.saveText(
            "capture remains available without trigram",
            sourceApp: nil,
            sourceBundleID: nil
        )
        XCTAssertEqual(
            try repository.fetchHistory(query: HistoryQuery(limit: 10)).first?.id,
            captured.id
        )

        let availableCapability = try MigrationManager(database: temporary.connection).migrate()

        XCTAssertEqual(availableCapability, .available)
        XCTAssertEqual(try matchedRowIDs("survivor", database: temporary.connection), [731])
        XCTAssertEqual(try migrationCount(version: 7, database: temporary.connection), 1)
        XCTAssertEqual(try scalarInt("PRAGMA user_version;", database: temporary.connection), 7)
    }

    func testDatabaseInitializer_whenSearchV2IsUnavailable_shouldExposeCapabilityAndKeepConnection() throws {
        let supportURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: supportURL) }
        let applicationSupportService = ApplicationSupportService(
            applicationSupportOverrideURL: supportURL
        )
        try applicationSupportService.createRequiredDirectories()
        let initializer = DatabaseInitializer(
            applicationSupportService: applicationSupportService,
            logger: Logger(category: "SearchV2CapabilityFallbackTests"),
            capabilityProbe: {
                FTS5Capabilities(supportsFTS5: true, supportsTrigramTokenizer: false)
            }
        )

        try initializer.initializeDatabase()

        XCTAssertEqual(initializer.searchV2Capability, .unavailable)
        XCTAssertNotNil(initializer.currentDatabase())
    }

    func testMigrate_whenV7IsRecordedButRuntimeCapabilityIsUnavailable_shouldReportUnavailable() throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        XCTAssertEqual(try MigrationManager(database: temporary.connection).migrate(), .available)
        let unsupportedMigrator = MigrationManager(
            database: temporary.connection,
            capabilityProbe: {
                FTS5Capabilities(supportsFTS5: true, supportsTrigramTokenizer: false)
            }
        )

        let capability = try unsupportedMigrator.migrate()

        XCTAssertEqual(capability, .unavailable)
        XCTAssertEqual(try migrationCount(version: 7, database: temporary.connection), 1)
        XCTAssertEqual(try scalarInt("PRAGMA user_version;", database: temporary.connection), 7)
    }

    func testMigrate_whenV7IsRecordedButInstalledSchemaIsStale_shouldReportUnavailable() throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        XCTAssertEqual(try MigrationManager(database: temporary.connection).migrate(), .available)
        try temporary.connection.execute("DROP TRIGGER clipboard_history_fts_au_searchable_text;")

        let capability = try MigrationManager(database: temporary.connection).migrate()

        XCTAssertEqual(capability, .unavailable)
        XCTAssertEqual(try migrationCount(version: 7, database: temporary.connection), 1)
        XCTAssertEqual(try scalarInt("PRAGMA user_version;", database: temporary.connection), 7)
    }

    func testMigrate_whenRebuiltIndexIsMissingBaseRow_shouldRollbackV7AndRetryWithoutLosingV6History() throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        try createVersion6Baseline(database: temporary.connection)
        try insertHistory(id: 741, text: "missing coverage survivor", database: temporary.connection)
        let faultyMigrator = MigrationManager(
            database: temporary.connection,
            migrationHooks: FTS5MigrationHooks(afterRebuildBeforeVerification: {
                try temporary.connection.execute(
                    """
                    INSERT INTO clipboard_history_fts(
                        clipboard_history_fts, rowid, searchable_text
                    ) VALUES ('delete', 741, 'missing coverage survivor');
                    """
                )
            })
        )

        XCTAssertThrowsError(try faultyMigrator.migrate()) { error in
            XCTAssertEqual(error as? MigrationError, .searchV2CoverageMismatch)
        }

        try assertV7Rollback(
            preservedHistoryID: 741,
            preservedText: "missing coverage survivor",
            database: temporary.connection
        )

        try MigrationManager(database: temporary.connection).migrate()

        XCTAssertEqual(try matchedRowIDs("survivor", database: temporary.connection), [741])
        XCTAssertEqual(try migrationCount(version: 7, database: temporary.connection), 1)
        XCTAssertEqual(try scalarInt("PRAGMA user_version;", database: temporary.connection), 7)
    }

    func testMigrate_whenRebuiltIndexContainsExtraRow_shouldRollbackV7AndRetryWithoutLosingV6History() throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        try createVersion6Baseline(database: temporary.connection)
        try insertHistory(id: 751, text: "extra coverage survivor", database: temporary.connection)
        let faultyMigrator = MigrationManager(
            database: temporary.connection,
            migrationHooks: FTS5MigrationHooks(afterRebuildBeforeVerification: {
                try temporary.connection.execute(
                    """
                    INSERT INTO clipboard_history_fts(rowid, searchable_text)
                    VALUES (999751, 'extra coverage orphan');
                    """
                )
            })
        )

        XCTAssertThrowsError(try faultyMigrator.migrate()) { error in
            XCTAssertEqual(error as? MigrationError, .searchV2CoverageMismatch)
        }

        try assertV7Rollback(
            preservedHistoryID: 751,
            preservedText: "extra coverage survivor",
            database: temporary.connection
        )

        try MigrationManager(database: temporary.connection).migrate()

        XCTAssertEqual(try matchedRowIDs("survivor", database: temporary.connection), [751])
        XCTAssertEqual(try migrationCount(version: 7, database: temporary.connection), 1)
        XCTAssertEqual(try scalarInt("PRAGMA user_version;", database: temporary.connection), 7)
    }

    func testMigrate_whenCoverageVerificationThrows_shouldRollbackV7AndRetryWithoutLosingV6History() throws {
        let temporary = try TemporaryDatabase()
        defer { temporary.remove() }
        try createVersion6Baseline(database: temporary.connection)
        try insertHistory(id: 761, text: "verification fault survivor", database: temporary.connection)
        let faultyMigrator = MigrationManager(
            database: temporary.connection,
            migrationHooks: FTS5MigrationHooks(afterRebuildBeforeVerification: {
                throw InjectedCoverageVerificationError()
            })
        )

        XCTAssertThrowsError(try faultyMigrator.migrate()) { error in
            XCTAssertTrue(error is InjectedCoverageVerificationError)
        }

        try assertV7Rollback(
            preservedHistoryID: 761,
            preservedText: "verification fault survivor",
            database: temporary.connection
        )

        try MigrationManager(database: temporary.connection).migrate()

        XCTAssertEqual(try matchedRowIDs("survivor", database: temporary.connection), [761])
        XCTAssertEqual(try migrationCount(version: 7, database: temporary.connection), 1)
        XCTAssertEqual(try scalarInt("PRAGMA user_version;", database: temporary.connection), 7)
    }

    func testMigrate_whenDDLTriggerOrRebuildStageFails_shouldRollbackV7Atomically() throws {
        for stage in MigrationFaultStage.allCases {
            let temporary = try TemporaryDatabase()
            defer { temporary.remove() }
            try createVersion6Baseline(database: temporary.connection)
            try insertHistory(
                id: 770 + stage.rawValue,
                text: "\(stage) fault survivor",
                database: temporary.connection
            )
            let fault = MigrationAuthorizerFault(stage: stage)
            guard let handle = temporary.connection.handle else {
                XCTFail("Expected an open database for \(stage) fault injection")
                continue
            }
            XCTAssertEqual(
                sqlite3_set_authorizer(
                    handle,
                    migrationFaultAuthorizer,
                    Unmanaged.passUnretained(fault).toOpaque()
                ),
                SQLITE_OK
            )

            XCTAssertThrowsError(
                try MigrationManager(
                    database: temporary.connection,
                    capabilityProbe: {
                        FTS5Capabilities(supportsFTS5: true, supportsTrigramTokenizer: true)
                    }
                ).migrate(),
                "Expected \(stage) injection to fail migration"
            )
            XCTAssertEqual(sqlite3_set_authorizer(handle, nil, nil), SQLITE_OK)

            XCTAssertTrue(fault.didDeny, "Expected authorizer to reach the \(stage) stage")
            try assertV7Rollback(
                preservedHistoryID: 770 + stage.rawValue,
                preservedText: "\(stage) fault survivor",
                database: temporary.connection
            )
        }
    }

    func testMigrate_whenFreshOrSupportedPriorVersion_shouldConvergeOnExactV7SchemaAndPreserveFixture() throws {
        let fresh = try TemporaryDatabase()
        defer { fresh.remove() }
        XCTAssertEqual(try MigrationManager(database: fresh.connection).migrate(), .available)
        let expectedSchema = try v7SchemaSignature(database: fresh.connection)

        for priorVersion in [4, 5, 6] {
            let temporary = try TemporaryDatabase()
            defer { temporary.remove() }
            try createBaseline(version: priorVersion, database: temporary.connection)
            try insertRichPreV7Fixture(version: priorVersion, database: temporary.connection)

            XCTAssertEqual(try MigrationManager(database: temporary.connection).migrate(), .available)

            XCTAssertEqual(
                try v7SchemaSignature(database: temporary.connection),
                expectedSchema,
                "V\(priorVersion) did not converge on the fresh V7 schema"
            )
            XCTAssertEqual(try scalarInt("PRAGMA user_version;", database: temporary.connection), 7)
            XCTAssertEqual(try scalarText("PRAGMA journal_mode;", database: temporary.connection), "delete")
            XCTAssertEqual(
                try scalarInt("SELECT COUNT(*) FROM clipboard_history;", database: temporary.connection),
                513
            )
            XCTAssertEqual(
                try scalarInt("SELECT COUNT(*) FROM clipboard_history_fts_docsize;", database: temporary.connection),
                513
            )
            XCTAssertEqual(try matchedRowIDs("legacyquartz", database: temporary.connection), [1])
            XCTAssertEqual(try matchedRowIDs("casevariant", database: temporary.connection), [2])
            XCTAssertEqual(try matchedRowIDs("中文检索", database: temporary.connection), [3])
            XCTAssertEqual(try matchedRowIDs("alpha中文", database: temporary.connection), [4])
            XCTAssertEqual(try matchedRowIDs("ocrneedle", database: temporary.connection), [6])
            XCTAssertEqual(try matchedRowIDs("derivedneedle", database: temporary.connection), [7])
            XCTAssertEqual(
                try scalarInt(
                    """
                    SELECT COUNT(*) FROM clipboard_history
                    WHERE last_captured_at > (
                        SELECT last_captured_at FROM clipboard_history WHERE id = 1
                    );
                    """,
                    database: temporary.connection
                ),
                512,
                "The legacy literal must remain beyond the former newest-500 window"
            )
            XCTAssertEqual(
                try scalarText("SELECT searchable_text FROM clipboard_history WHERE id = 5;", database: temporary.connection),
                "emoji 🧪 sample"
            )
            XCTAssertEqual(
                try scalarText("SELECT ocr_text FROM clipboard_history WHERE id = 6;", database: temporary.connection),
                "ocrneedle invoice"
            )
            XCTAssertEqual(
                try scalarText(
                    "SELECT derived_action_id FROM clipboard_history WHERE id = 7;",
                    database: temporary.connection
                ),
                "fixture.derived"
            )
            XCTAssertEqual(
                try scalarInt(
                    "SELECT COUNT(*) FROM clipboard_history WHERE searchable_text IS NULL OR searchable_text = '';",
                    database: temporary.connection
                ),
                2
            )
            XCTAssertEqual(
                try scalarInt(
                    """
                    SELECT COUNT(*) FROM clipboard_history
                    WHERE source_bundle_id = 'com.apple.Terminal'
                      AND content_type = 'text'
                      AND is_favorite = 1
                      AND last_captured_at < '2024-02-01 00:00:00';
                    """,
                    database: temporary.connection
                ),
                1
            )
            if priorVersion >= 5 {
                XCTAssertEqual(
                    try scalarText(
                        "SELECT text_content FROM pinned_slots WHERE slot_number = 5;",
                        database: temporary.connection
                    ),
                    "fixture pin"
                )
            }
            if priorVersion >= 6 {
                XCTAssertEqual(
                    try scalarInt(
                        """
                        SELECT COUNT(*) FROM history_tags ht
                        JOIN tags t ON t.id = ht.tag_id
                        WHERE ht.history_id = 1 AND t.normalized_key = 'legacy tag';
                        """,
                        database: temporary.connection
                    ),
                    1
                )
            }
        }
    }

    private func createBaseline(version: Int, database: DatabaseConnection) throws {
        _ = try MigrationManager(database: database).migrate()
        for trigger in try triggerNames(database: database) {
            try database.execute("DROP TRIGGER \(trigger);")
        }
        try database.execute("DROP TABLE clipboard_history_fts;")
        if version < 6 {
            try database.execute("DROP TABLE history_tags;")
            try database.execute("DROP TABLE smart_collections;")
            try database.execute("DROP TABLE tags;")
        }
        if version < 5 {
            try database.execute("DROP TABLE pinned_slots;")
        }
        try database.execute("DELETE FROM schema_migrations WHERE version > \(version);")
        try database.execute("PRAGMA user_version = \(version);")
    }

    private func insertRichPreV7Fixture(version: Int, database: DatabaseConnection) throws {
        try database.execute(
            """
            INSERT INTO clipboard_history (
                id, content_type, text_content, source_app, source_bundle_id, content_hash,
                text_length, is_favorite, searchable_text, detected_type, first_captured_at,
                last_captured_at, ocr_status, ocr_text, derived_from_history_id,
                derived_action_id, derived_action_summary, derived_at, derived_source_preview,
                derived_source_hash
            ) VALUES
                (1, 'text', 'legacyquartz old match', 'Terminal', 'com.apple.Terminal',
                 'pre-v7-1', 22, 1, 'legacyquartz old match', 'plainText',
                 '2024-01-01 00:00:00', '2024-01-01 00:00:00', 'notStarted', NULL,
                 NULL, NULL, NULL, NULL, NULL, NULL),
                (2, 'text', 'CASEVARIANT Latin', 'Notes', 'com.apple.Notes',
                 'pre-v7-2', 17, 0, 'CASEVARIANT Latin', 'plainText',
                 '2024-01-02 00:00:00', '2024-01-02 00:00:00', 'notStarted', NULL,
                 NULL, NULL, NULL, NULL, NULL, NULL),
                (3, 'text', '中文检索样本', 'Notes', 'com.apple.Notes',
                 'pre-v7-3', 6, 0, '中文检索样本', 'plainText',
                 '2024-01-03 00:00:00', '2024-01-03 00:00:00', 'notStarted', NULL,
                 NULL, NULL, NULL, NULL, NULL, NULL),
                (4, 'text', 'alpha中文bridge', 'Safari', 'com.apple.Safari',
                 'pre-v7-4', 13, 0, 'alpha中文bridge', 'plainText',
                 '2024-01-04 00:00:00', '2024-01-04 00:00:00', 'notStarted', NULL,
                 NULL, NULL, NULL, NULL, NULL, NULL),
                (5, 'text', 'emoji 🧪 sample', 'Messages', 'com.apple.MobileSMS',
                 'pre-v7-5', 14, 0, 'emoji 🧪 sample', 'plainText',
                 '2024-01-05 00:00:00', '2024-01-05 00:00:00', 'notStarted', NULL,
                 NULL, NULL, NULL, NULL, NULL, NULL),
                (6, 'image', NULL, 'Preview', 'com.apple.Preview',
                 'pre-v7-6', 0, 0, 'receipt ocrneedle invoice', 'plainText',
                 '2024-01-06 00:00:00', '2024-01-06 00:00:00', 'succeeded', 'ocrneedle invoice',
                 NULL, NULL, NULL, NULL, NULL, NULL),
                (7, 'text', 'derivedneedle output', 'Terminal', 'com.apple.Terminal',
                 'pre-v7-7', 20, 0, 'derivedneedle output', 'plainText',
                 '2024-01-07 00:00:00', '2024-01-07 00:00:00', 'notStarted', NULL,
                 1, 'fixture.derived', 'Derived fixture', '2024-01-07 00:00:00',
                 'legacyquartz old match', 'pre-v7-1'),
                (8, 'text', '', 'Notes', 'com.apple.Notes', 'pre-v7-8', 0, 0, '', 'plainText',
                 '2024-01-08 00:00:00', '2024-01-08 00:00:00', 'notStarted', NULL,
                 NULL, NULL, NULL, NULL, NULL, NULL),
                (9, 'image', NULL, 'Preview', 'com.apple.Preview', 'pre-v7-9', 0, 0, NULL, NULL,
                 '2024-01-09 00:00:00', '2024-01-09 00:00:00', 'notStarted', NULL,
                 NULL, NULL, NULL, NULL, NULL, NULL);

            WITH RECURSIVE sequence(value) AS (
                SELECT 0
                UNION ALL
                SELECT value + 1 FROM sequence WHERE value < 503
            )
            INSERT INTO clipboard_history (
                id, content_type, text_content, source_app, source_bundle_id, content_hash,
                text_length, searchable_text, first_captured_at, last_captured_at
            )
            SELECT 1000 + value, 'text', 'deterministic recent filler ' || value,
                   'Notes', 'com.apple.Notes', 'pre-v7-filler-' || value, 30,
                   'deterministic recent filler ' || value,
                   datetime('2025-01-01', '+' || value || ' seconds'),
                   datetime('2025-01-01', '+' || value || ' seconds')
            FROM sequence;
            """
        )
        if version >= 5 {
            try database.execute(
                """
                INSERT INTO pinned_slots (slot_number, snapshot_kind, text_content)
                VALUES (5, 'customText', 'fixture pin');
                """
            )
        }
        if version >= 6 {
            try database.execute(
                """
                INSERT INTO tags (id, name, normalized_key, created_at, updated_at)
                VALUES (1, 'Legacy Tag', 'legacy tag', CURRENT_TIMESTAMP, CURRENT_TIMESTAMP);
                INSERT INTO history_tags (history_id, tag_id, created_at)
                VALUES (1, 1, CURRENT_TIMESTAMP);
                INSERT INTO smart_collections (
                    id, name, normalized_name_key, query, query_version, sort_order,
                    created_at, updated_at
                ) VALUES (
                    1, 'Legacy', 'legacy', 'tag:"Legacy Tag" favorite:true', 1, 0,
                    CURRENT_TIMESTAMP, CURRENT_TIMESTAMP
                );
                """
            )
        }
    }

    private func v7SchemaSignature(database: DatabaseConnection) throws -> [String] {
        try strings(
            """
            SELECT type || ':' || name || ':' || lower(replace(replace(sql, char(10), ''), ' ', ''))
            FROM sqlite_schema
            WHERE sql IS NOT NULL
              AND name NOT LIKE 'sqlite_%'
            ORDER BY type, name;
            """,
            database: database
        )
    }

    private func createVersion6Baseline(database: DatabaseConnection) throws {
        try MigrationManager(database: database).migrate()
        for trigger in try triggerNames(database: database) {
            try database.execute("DROP TRIGGER \(trigger);")
        }
        if try objectType(named: "clipboard_history_fts", database: database) == "table" {
            try database.execute("DROP TABLE clipboard_history_fts;")
        }
        try database.execute("DELETE FROM schema_migrations WHERE version = 7;")
        try database.execute("PRAGMA user_version = 6;")
    }

    private func insertHistory(id: Int, text: String, database: DatabaseConnection) throws {
        let statement = try database.prepare(
            """
            INSERT INTO clipboard_history (
                id, content_type, text_content, content_hash, text_length,
                searchable_text, first_captured_at, last_captured_at
            ) VALUES (?, 'text', ?, ?, ?, ?, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP);
            """
        )
        defer { sqlite3_finalize(statement) }
        XCTAssertEqual(sqlite3_bind_int64(statement, 1, Int64(id)), SQLITE_OK)
        XCTAssertEqual(sqlite3_bind_text(statement, 2, text, -1, SQLITE_TRANSIENT), SQLITE_OK)
        XCTAssertEqual(sqlite3_bind_text(statement, 3, "v7-\(id)", -1, SQLITE_TRANSIENT), SQLITE_OK)
        XCTAssertEqual(sqlite3_bind_int(statement, 4, Int32(text.count)), SQLITE_OK)
        XCTAssertEqual(sqlite3_bind_text(statement, 5, text, -1, SQLITE_TRANSIENT), SQLITE_OK)
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw DatabaseError.stepFailed(database.lastErrorMessage)
        }
    }

    private func assertV7Rollback(
        preservedHistoryID: Int,
        preservedText: String,
        database: DatabaseConnection,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        XCTAssertNil(
            try objectType(named: "clipboard_history_fts", database: database),
            file: file,
            line: line
        )
        XCTAssertEqual(
            try strings(
                "SELECT name FROM sqlite_master WHERE name LIKE 'clipboard_history_fts%' ORDER BY name;",
                database: database
            ),
            [],
            file: file,
            line: line
        )
        XCTAssertEqual(try triggerNames(database: database), [], file: file, line: line)
        XCTAssertEqual(try migrationCount(version: 7, database: database), 0, file: file, line: line)
        XCTAssertEqual(try scalarInt("PRAGMA user_version;", database: database), 6, file: file, line: line)
        XCTAssertEqual(
            try scalarText(
                "SELECT searchable_text FROM clipboard_history WHERE id = \(preservedHistoryID);",
                database: database
            ),
            preservedText,
            file: file,
            line: line
        )
    }

    private func matchedRowIDs(_ term: String, database: DatabaseConnection) throws -> [Int64] {
        let statement = try database.prepare(
            "SELECT rowid FROM clipboard_history_fts WHERE clipboard_history_fts MATCH ? ORDER BY rowid;"
        )
        defer { sqlite3_finalize(statement) }
        guard sqlite3_bind_text(statement, 1, term, -1, SQLITE_TRANSIENT) == SQLITE_OK else {
            throw DatabaseError.bindFailed(database.lastErrorMessage)
        }
        var ids: [Int64] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW:
                ids.append(sqlite3_column_int64(statement, 0))
            case SQLITE_DONE:
                return ids
            default:
                throw DatabaseError.stepFailed(database.lastErrorMessage)
            }
        }
    }

    private func migrationCount(version: Int, database: DatabaseConnection) throws -> Int {
        try scalarInt(
            "SELECT COUNT(*) FROM schema_migrations WHERE version = \(version);",
            database: database
        )
    }

    private func triggerNames(database: DatabaseConnection) throws -> [String] {
        try strings(
            "SELECT name FROM sqlite_master WHERE type = 'trigger' AND name LIKE 'clipboard_history_fts_%' ORDER BY name;",
            database: database
        )
    }

    private func triggerDefinitions(database: DatabaseConnection) throws -> [String: String] {
        let statement = try database.prepare(
            "SELECT name, sql FROM sqlite_master WHERE type = 'trigger' AND name LIKE 'clipboard_history_fts_%';"
        )
        defer { sqlite3_finalize(statement) }
        var definitions: [String: String] = [:]
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let nameValue = sqlite3_column_text(statement, 0),
                  let sqlValue = sqlite3_column_text(statement, 1) else {
                throw DatabaseError.invalidInput("Missing trigger metadata")
            }
            definitions[String(cString: nameValue)] = String(cString: sqlValue)
        }
        return definitions
    }

    private func objectSQL(named name: String, database: DatabaseConnection) throws -> String {
        try scalarText(
            "SELECT sql FROM sqlite_master WHERE name = '\(name)' LIMIT 1;",
            database: database
        )
    }

    private func objectType(named name: String, database: DatabaseConnection) throws -> String? {
        let statement = try database.prepare(
            "SELECT type FROM sqlite_master WHERE name = ? LIMIT 1;"
        )
        defer { sqlite3_finalize(statement) }
        guard sqlite3_bind_text(statement, 1, name, -1, SQLITE_TRANSIENT) == SQLITE_OK else {
            throw DatabaseError.bindFailed(database.lastErrorMessage)
        }
        switch sqlite3_step(statement) {
        case SQLITE_ROW:
            return sqlite3_column_text(statement, 0).map { String(cString: $0) }
        case SQLITE_DONE:
            return nil
        default:
            throw DatabaseError.stepFailed(database.lastErrorMessage)
        }
    }

    private func scalarInt(_ sql: String, database: DatabaseConnection) throws -> Int {
        let statement = try database.prepare(sql)
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else {
            throw DatabaseError.stepFailed(database.lastErrorMessage)
        }
        return Int(sqlite3_column_int64(statement, 0))
    }

    private func scalarText(_ sql: String, database: DatabaseConnection) throws -> String {
        let statement = try database.prepare(sql)
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW,
              let value = sqlite3_column_text(statement, 0) else {
            throw DatabaseError.stepFailed(database.lastErrorMessage)
        }
        return String(cString: value)
    }

    private func strings(_ sql: String, database: DatabaseConnection) throws -> [String] {
        let statement = try database.prepare(sql)
        defer { sqlite3_finalize(statement) }
        var values: [String] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            if let value = sqlite3_column_text(statement, 0) {
                values.append(String(cString: value))
            }
        }
        return values
    }

    private func normalizeSQL(_ sql: String) -> String {
        sql.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

private struct InjectedCoverageVerificationError: Error {}

private enum MigrationFaultStage: Int, CaseIterable, CustomStringConvertible {
    case ddl = 1
    case trigger
    case rebuild

    var description: String {
        switch self {
        case .ddl: return "DDL"
        case .trigger: return "trigger"
        case .rebuild: return "rebuild"
        }
    }
}

private final class MigrationAuthorizerFault {
    let stage: MigrationFaultStage
    private(set) var didDeny = false

    init(stage: MigrationFaultStage) {
        self.stage = stage
    }

    func authorize(
        action: Int32,
        firstArgument: UnsafePointer<Int8>?,
        triggerOrView: UnsafePointer<Int8>?
    ) -> Int32 {
        let first = firstArgument.map(String.init(cString:))
        let source = triggerOrView.map(String.init(cString:))
        let shouldDeny: Bool
        switch stage {
        case .ddl:
            shouldDeny = action == SQLITE_CREATE_VTABLE && first == "clipboard_history_fts"
        case .trigger:
            shouldDeny = action == SQLITE_CREATE_TRIGGER
                && first?.hasPrefix("clipboard_history_fts_") == true
        case .rebuild:
            shouldDeny = action == SQLITE_INSERT
                && first == "clipboard_history_fts"
                && source == nil
        }
        guard shouldDeny, didDeny == false else { return SQLITE_OK }
        didDeny = true
        return SQLITE_DENY
    }
}

private func migrationFaultAuthorizer(
    context: UnsafeMutableRawPointer?,
    action: Int32,
    firstArgument: UnsafePointer<Int8>?,
    _: UnsafePointer<Int8>?,
    _: UnsafePointer<Int8>?,
    triggerOrView: UnsafePointer<Int8>?
) -> Int32 {
    guard let context else { return SQLITE_OK }
    return Unmanaged<MigrationAuthorizerFault>
        .fromOpaque(context)
        .takeUnretainedValue()
        .authorize(
            action: action,
            firstArgument: firstArgument,
            triggerOrView: triggerOrView
        )
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
