import Foundation
import SQLite3
import XCTest

@testable import MacPasteHistory

final class V11UpgradeEvidenceTests: XCTestCase {
    func testV105Baseline_whenCreatedRepeatedly_shouldHaveIdenticalFixtureBytes() throws {
        let first = try LegacyMigrationFixtures.createImmutablePublishedV105UpgradeBaseline()
        defer { first.remove() }
        XCTAssertEqual(
            first.recordedChecksum,
            LegacyMigrationFixtures.publishedV105UpgradeBaselineSHA256,
            "Declared V1.0.5 baseline checksum must match the bytes used by migration tests"
        )
        let expectedFiles = ["ai-credential.fixture", "history-v4.sqlite", "settings.plist", "source-attribution.plist"]
        for _ in 0..<100 {
            let second = try LegacyMigrationFixtures.createImmutablePublishedV105UpgradeBaseline()
            defer { second.remove() }
            let files = try FileManager.default.contentsOfDirectory(atPath: second.rootURL.path).sorted()
            XCTAssertEqual(files, expectedFiles, "Published baseline has unexpected files")
            for filename in expectedFiles {
                let firstURL = first.rootURL.appendingPathComponent(filename)
                let secondURL = second.rootURL.appendingPathComponent(filename)
                XCTAssertEqual(
                    try Data(contentsOf: firstURL), try Data(contentsOf: secondURL),
                    "Published V1.0.5 fixture differs between independent copies: \(filename)"
                )
            }
            XCTAssertEqual(first.recordedChecksum, second.recordedChecksum,
                           "Published V1.0.5 baseline bytes changed the digest")
        }
    }

    func testV105Baseline_whenUpgradedToV110_shouldPreserveDataAndConvergeV5V6V7() throws {
        let baseline = try LegacyMigrationFixtures.createImmutablePublishedV105UpgradeBaseline()
        defer { baseline.remove() }
        let originalChecksum = try baseline.currentChecksum()
        XCTAssertEqual(originalChecksum, baseline.recordedChecksum)

        let candidate = try baseline.makeIsolatedCopy(named: "supported-upgrade")
        defer { candidate.remove() }
        let database = try DatabaseConnection(databaseURL: candidate.databaseURL)
        defer { try? database.close() }

        let capability = try MigrationManager(
            database: database,
            capabilityProbe: { Self.supportedCapabilities }
        ).migrate()

        XCTAssertEqual(capability, .available)
        try assertSchemaVersions(expectedHighestMigration: 7, userVersion: 7, database: database)
        try assertSchemaConvergesWithFreshV110(database: database)
        try assertPublishedHistoryPreserved(database: database)
        try assertDatabaseHealthy(database: database)
        try assertPublishedSettingsAndCredentialPreserved(candidate: candidate)
        try assertApplicationRulesMigrated(candidate: candidate)
        XCTAssertEqual(try baseline.currentChecksum(), originalChecksum)
        try writeMachineEvidence(
            named: "supported",
            testIdentifier: "V11UpgradeEvidenceTests/testV105Baseline_whenUpgradedToV110_shouldPreserveDataAndConvergeV5V6V7()",
            baselineChecksum: originalChecksum,
            fields: [
                "capability": "supported",
                "sourceSchema": 4, "finalSchema": 7, "integrityCheck": "ok",
                "foreignKeyViolationCount": 0, "historyPreserved": true,
                "settingsPreserved": true, "credentialPresencePreserved": true
            ]
        )
    }

    func testV105Baseline_whenSearchV2Unavailable_shouldRemainUsableAtV6AndRetryV7() throws {
        let baseline = try LegacyMigrationFixtures.createImmutablePublishedV105UpgradeBaseline()
        defer { baseline.remove() }
        let originalChecksum = try baseline.currentChecksum()

        let unavailableCandidate = try baseline.makeIsolatedCopy(named: "search-unavailable")
        defer { unavailableCandidate.remove() }
        let unavailableDatabase = try DatabaseConnection(databaseURL: unavailableCandidate.databaseURL)
        let capability = try MigrationManager(
            database: unavailableDatabase,
            capabilityProbe: { Self.unsupportedCapabilities }
        ).migrate()

        XCTAssertEqual(capability, .unavailable)
        try assertSchemaVersions(expectedHighestMigration: 6, userVersion: 0, database: unavailableDatabase)
        try assertPublishedHistoryPreserved(database: unavailableDatabase)
        XCTAssertFalse(try tableExists("clipboard_history_fts", database: unavailableDatabase))
        try assertRelationalFallbackFindsHistory(database: unavailableDatabase)
        try unavailableDatabase.close()
        XCTAssertEqual(try baseline.currentChecksum(), originalChecksum)

        let retryCandidate = try baseline.makeIsolatedCopy(named: "search-retry")
        defer { retryCandidate.remove() }
        XCTAssertNotEqual(unavailableCandidate.databaseURL, retryCandidate.databaseURL)
        let retryDatabase = try DatabaseConnection(databaseURL: retryCandidate.databaseURL)
        defer { try? retryDatabase.close() }

        XCTAssertEqual(
            try MigrationManager(
                database: retryDatabase,
                capabilityProbe: { Self.supportedCapabilities }
            ).migrate(),
            .available
        )
        try assertSchemaVersions(expectedHighestMigration: 7, userVersion: 7, database: retryDatabase)
        XCTAssertEqual(try indexedMatches(database: retryDatabase), [1051])
        try assertDatabaseHealthy(database: retryDatabase)
        XCTAssertEqual(try baseline.currentChecksum(), originalChecksum)
        try writeMachineEvidence(
            named: "unavailable",
            testIdentifier: "V11UpgradeEvidenceTests/testV105Baseline_whenSearchV2Unavailable_shouldRemainUsableAtV6AndRetryV7()",
            baselineChecksum: originalChecksum,
            fields: [
                "capability": "unavailable",
                "stoppedSchema": 6, "relationalFallbackUsable": true,
                "retryUsedFreshCopy": true, "retryFinalSchema": 7
            ]
        )
    }

    func testV105Baseline_whenV5V6OrV7StageFails_shouldRollbackThatStageAndPreserveBaseline() throws {
        let baseline = try LegacyMigrationFixtures.createImmutablePublishedV105UpgradeBaseline()
        defer { baseline.remove() }
        let originalChecksum = try baseline.currentChecksum()

        for stage in UpgradeMigrationStage.allCases {
            let failedCandidate = try baseline.makeIsolatedCopy(named: "failed-v\(stage.rawValue)")
            defer { failedCandidate.remove() }
            let failedDatabase = try DatabaseConnection(databaseURL: failedCandidate.databaseURL)

            try prepareFailure(stage: stage, database: failedDatabase)
            XCTAssertThrowsError(
                try makeFailingMigrator(stage: stage, database: failedDatabase).migrate(),
                "V\(stage.rawValue) fault injection must fail"
            )
            try assertStageRolledBack(stage: stage, database: failedDatabase)
            try assertPublishedHistoryPreserved(database: failedDatabase)
            try failedDatabase.close()
            XCTAssertEqual(try baseline.currentChecksum(), originalChecksum)

            let retryCandidate = try baseline.makeIsolatedCopy(named: "retry-v\(stage.rawValue)")
            defer { retryCandidate.remove() }
            XCTAssertNotEqual(failedCandidate.databaseURL, retryCandidate.databaseURL)
            let retryDatabase = try DatabaseConnection(databaseURL: retryCandidate.databaseURL)
            XCTAssertEqual(
                try MigrationManager(
                    database: retryDatabase,
                    capabilityProbe: { Self.supportedCapabilities }
                ).migrate(),
                .available
            )
            try assertSchemaVersions(expectedHighestMigration: 7, userVersion: 7, database: retryDatabase)
            try assertPublishedHistoryPreserved(database: retryDatabase)
            try assertDatabaseHealthy(database: retryDatabase)
            try retryDatabase.close()
            XCTAssertEqual(try baseline.currentChecksum(), originalChecksum)
        }
        var fields: [String: Any] = [:]
        for version in 5...7 {
            fields["v\(version)Rollback"] = true
            fields["v\(version)RetryUsedFreshCopy"] = true
            fields["v\(version)RetryFinalSchema"] = 7
        }
        try writeMachineEvidence(
            named: "rollback",
            testIdentifier: "V11UpgradeEvidenceTests/testV105Baseline_whenV5V6OrV7StageFails_shouldRollbackThatStageAndPreserveBaseline()",
            baselineChecksum: originalChecksum,
            fields: fields
        )
    }

    func testUpgradeEvidence_whenReopened_shouldPreserveSlotsTagsCollectionsRulesAndSearch() async throws {
        let baseline = try LegacyMigrationFixtures.createImmutablePublishedV105UpgradeBaseline()
        defer { baseline.remove() }
        let originalChecksum = try baseline.currentChecksum()
        let candidate = try baseline.makeIsolatedCopy(named: "reopen")
        defer { candidate.remove() }

        var database: DatabaseConnection? = try DatabaseConnection(databaseURL: candidate.databaseURL)
        guard let initialDatabase = database else {
            XCTFail("Expected an initial candidate connection")
            return
        }
        XCTAssertEqual(
            try MigrationManager(
                database: initialDatabase,
                capabilityProbe: { Self.supportedCapabilities }
            ).migrate(),
            .available
        )
        let historyRepository = ClipboardHistoryRepository(database: initialDatabase)
        let source = try XCTUnwrap(try historyRepository.historyItem(id: 1051))
        let slotNumber = try PinnedSlotNumber(validating: 3)
        _ = try PinnedSlotRepository(database: initialDatabase).assign(
            .text(source.textContent, sourceHistoryID: source.id),
            to: slotNumber,
            expecting: .empty
        )
        let tagRepository = HistoryTagRepository(database: initialDatabase)
        let tag = try tagRepository.createOrReuseTag(named: "Upgrade Evidence")
        _ = try tagRepository.attachTag(id: tag.id, toHistoryID: source.id)
        _ = try SmartCollectionRepository(database: initialDatabase).create(
            name: "Upgrade Search",
            query: "upgrade tag:\"Upgrade Evidence\""
        )
        try initialDatabase.close()
        database = nil

        let reopened = try DatabaseConnection(databaseURL: candidate.databaseURL)
        defer { try? reopened.close() }
        XCTAssertEqual(
            try MigrationManager(
                database: reopened,
                capabilityProbe: { Self.supportedCapabilities }
            ).migrate(),
            .available
        )
        let reopenedSlot = try XCTUnwrap(
            try PinnedSlotRepository(database: reopened).fetchSlot(slotNumber)
        )
        XCTAssertEqual(reopenedSlot.snapshot, .text(source.textContent, sourceHistoryID: source.id))
        XCTAssertEqual(try HistoryTagRepository(database: reopened).fetchTags(forHistoryID: source.id).map(\.name), ["Upgrade Evidence"])
        XCTAssertEqual(try SmartCollectionRepository(database: reopened).fetchCollections().map(\.query), ["upgrade tag:\"Upgrade Evidence\""])
        XCTAssertEqual(try indexedMatches(database: reopened), [1051])
        try assertApplicationRulesMigrated(candidate: candidate)
        try assertPublishedSettingsAndCredentialPreserved(candidate: candidate)
        try assertDatabaseHealthy(database: reopened)
        XCTAssertEqual(try baseline.currentChecksum(), originalChecksum)
        try writeMachineEvidence(
            named: "reopen",
            testIdentifier: "V11UpgradeEvidenceTests/testUpgradeEvidence_whenReopened_shouldPreserveSlotsTagsCollectionsRulesAndSearch()",
            baselineChecksum: originalChecksum,
            fields: [
                "slotsPreserved": true, "tagsPreserved": true,
                "collectionsPreserved": true, "rulesPreservedAfterReopen": true,
                "searchPreserved": true
            ]
        )
    }
}

private extension V11UpgradeEvidenceTests {
    static let supportedCapabilities = FTS5Capabilities(
        supportsFTS5: true,
        supportsTrigramTokenizer: true
    )
    static let unsupportedCapabilities = FTS5Capabilities(
        supportsFTS5: false,
        supportsTrigramTokenizer: false
    )

    enum UpgradeMigrationStage: Int, CaseIterable {
        case v5 = 5
        case v6 = 6
        case v7 = 7
    }

    enum UpgradeEvidenceInjectedError: Error {
        case v7Verification
    }

    func writeMachineEvidence(
        named name: String,
        testIdentifier: String,
        baselineChecksum: String,
        fields: [String: Any]
    ) throws {
        XCTAssertEqual(
            baselineChecksum,
            LegacyMigrationFixtures.publishedV105UpgradeBaselineSHA256,
            "Machine evidence must describe the bytes actually migrated"
        )
        let environment = ProcessInfo.processInfo.environment
        let runID = environment["MACPASTE_UPGRADE_EVIDENCE_RUN_ID"]
            ?? environment["MACPASTE_HISTORY_UPGRADE_EVIDENCE_RUN_ID"]
            ?? Bundle(for: Self.self).object(forInfoDictionaryKey: "MACPASTEUpgradeEvidenceRunID") as? String
        let candidateCommit = environment["MACPASTE_UPGRADE_EVIDENCE_COMMIT"]
            ?? environment["MACPASTE_HISTORY_CANDIDATE_COMMIT"]
            ?? Bundle(for: Self.self).object(forInfoDictionaryKey: "MACPASTEUpgradeEvidenceCommit") as? String
        var evidence = fields
        evidence["testIdentifier"] = testIdentifier
        evidence["sourceTag"] = LegacyMigrationFixtures.publishedV105Tag
        evidence["sourceCommit"] = LegacyMigrationFixtures.publishedV105Commit
        evidence["baselineSHA256Before"] = LegacyMigrationFixtures.publishedV105UpgradeBaselineSHA256
        evidence["baselineSHA256After"] = LegacyMigrationFixtures.publishedV105UpgradeBaselineSHA256
        evidence["sourceContractSHA256"] = LegacyMigrationFixtures.publishedV105UpgradeBaselineSHA256
        evidence["actualBaselineSHA256Before"] = baselineChecksum
        evidence["actualBaselineSHA256After"] = baselineChecksum
        if let runID, let candidateCommit {
            evidence["evidenceRunID"] = runID
            evidence["candidateCommit"] = candidateCommit
        }
        let data = try PropertyListSerialization.data(
            fromPropertyList: evidence,
            format: .xml,
            options: 0
        )
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "com.apple.property-list")
        attachment.name = "\(name).plist"
        attachment.lifetime = .keepAlways
        add(attachment)
        guard let runID, runID.isEmpty == false,
              let candidateCommit,
              candidateCommit.range(of: "^[0-9a-f]{40}$", options: .regularExpression) != nil else {
            return
        }
    }

    func prepareFailure(stage: UpgradeMigrationStage, database: DatabaseConnection) throws {
        switch stage {
        case .v5:
            try LegacyMigrationFixtures.installV5RecordFailure(on: database)
        case .v6:
            try LegacyMigrationFixtures.createPinnedSlotsV5(on: database)
            try database.execute("CREATE VIEW smart_collections AS SELECT 1 AS incompatible_schema;")
        case .v7:
            _ = try MigrationManager(
                database: database,
                capabilityProbe: { Self.unsupportedCapabilities }
            ).migrate()
        }
    }

    func makeFailingMigrator(
        stage: UpgradeMigrationStage,
        database: DatabaseConnection
    ) -> MigrationManager {
        let hooks: FTS5MigrationHooks
        if stage == .v7 {
            hooks = FTS5MigrationHooks(afterRebuildBeforeVerification: {
                throw UpgradeEvidenceInjectedError.v7Verification
            })
        } else {
            hooks = FTS5MigrationHooks()
        }
        return MigrationManager(
            database: database,
            capabilityProbe: { Self.supportedCapabilities },
            migrationHooks: hooks
        )
    }

    func assertStageRolledBack(
        stage: UpgradeMigrationStage,
        database: DatabaseConnection,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        XCTAssertEqual(
            try migrationCount(version: stage.rawValue, database: database),
            0,
            file: file,
            line: line
        )
        switch stage {
        case .v5:
            XCTAssertNil(
                try objectType("pinned_slots", database: database),
                "V5 table creation must roll back when the migration record insert fails",
                file: file,
                line: line
            )
        case .v6:
            XCTAssertFalse(try tableExists("tags", database: database), file: file, line: line)
            XCTAssertFalse(try tableExists("history_tags", database: database), file: file, line: line)
            XCTAssertEqual(try objectType("smart_collections", database: database), "view", file: file, line: line)
        case .v7:
            XCTAssertFalse(try tableExists("clipboard_history_fts", database: database), file: file, line: line)
            XCTAssertEqual(try highestMigration(database: database), 6, file: file, line: line)
        }
    }

    func assertPublishedHistoryPreserved(
        database: DatabaseConnection,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let statement = try database.prepare(
            """
            SELECT id, content_type, text_content, file_path, is_favorite,
                   capture_count, reuse_copy_count, paste_count
            FROM clipboard_history ORDER BY id ASC;
            """
        )
        defer { sqlite3_finalize(statement) }
        var rows: [[String]] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            rows.append((0...7).map { column in
                guard let value = sqlite3_column_text(statement, Int32(column)) else { return "<null>" }
                return String(cString: value)
            })
        }
        XCTAssertEqual(rows.count, 2, file: file, line: line)
        XCTAssertEqual(rows.first?[0], "1051", file: file, line: line)
        XCTAssertEqual(rows.first?[1], "text", file: file, line: line)
        XCTAssertEqual(rows.first?[2], "synthetic v105 upgrade searchable", file: file, line: line)
        XCTAssertEqual(rows.first?[4], "1", file: file, line: line)
        XCTAssertEqual(rows.first?[5], "4", file: file, line: line)
        XCTAssertEqual(rows.first?[6], "2", file: file, line: line)
        XCTAssertEqual(rows.first?[7], "3", file: file, line: line)
        XCTAssertEqual(rows.last?[0], "1052", file: file, line: line)
        XCTAssertEqual(rows.last?[1], "image", file: file, line: line)
        XCTAssertEqual(rows.last?[3], "synthetic-images/v105-fixture.png", file: file, line: line)
    }

    func assertPublishedSettingsAndCredentialPreserved(
        candidate: PublishedV105UpgradeCandidate,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let suiteName = "V11UpgradeEvidenceTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName), file: file, line: line)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = try XCTUnwrap(
            NSDictionary(contentsOf: candidate.settingsURL) as? [String: Any],
            file: file,
            line: line
        )
        defaults.setPersistentDomain(settings, forName: suiteName)
        let config = UserDefaultsConfig(defaults: defaults)
        XCTAssertFalse(config.shouldRecordText, file: file, line: line)
        XCTAssertTrue(config.shouldRecordImage, file: file, line: line)
        XCTAssertEqual(config.maxTextHistoryCount, 321, file: file, line: line)
        XCTAssertEqual(config.maxImageHistoryCount, 45, file: file, line: line)
        XCTAssertEqual(config.maxImageSizeInBytes, 5_242_880, file: file, line: line)
        XCTAssertEqual(config.totalStorageCapInBytes, 125_829_120, file: file, line: line)
        XCTAssertEqual(config.historyRetentionDays, 42, file: file, line: line)
        XCTAssertTrue(config.launchAtStartup, file: file, line: line)
        XCTAssertTrue(config.showDockIcon, file: file, line: line)
        XCTAssertEqual(config.preferredLanguage, "en", file: file, line: line)
        XCTAssertEqual(config.appAppearance, .dark, file: file, line: line)
        XCTAssertTrue(config.recordingPaused, file: file, line: line)
        XCTAssertTrue(config.filterSensitiveContent, file: file, line: line)
        XCTAssertTrue(config.hasAcknowledgedSensitiveContentRisk, file: file, line: line)
        XCTAssertEqual(config.shortcutConfiguration, ShortcutConfiguration(keyCode: 8, modifiers: 1_280), file: file, line: line)
        XCTAssertEqual(config.aiModelIdentifier, "synthetic-v105-model", file: file, line: line)
        XCTAssertEqual(config.aiTranslationTarget, .english, file: file, line: line)
        XCTAssertTrue(config.hasAcknowledgedAIRemoteProcessing, file: file, line: line)
        XCTAssertTrue(config.automaticPasteEnabled, file: file, line: line)
        XCTAssertEqual(
            try LocalFileAICredentialStore(fileURL: candidate.credentialURL).readAPIKey(),
            "synthetic-local-credential-fixture",
            file: file,
            line: line
        )
    }

    func assertApplicationRulesMigrated(
        candidate: PublishedV105UpgradeCandidate,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let suiteName = "V11UpgradeRules.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName), file: file, line: line)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        try candidate.installSettings(inPersistentDomain: suiteName)
        let expectedRules: [ApplicationRule] = try {
            var config = UserDefaultsConfig(defaults: defaults)
            let firstRead = config.applicationRules.sorted { $0.bundleID < $1.bundleID }
            let secondRead = config.applicationRules.sorted { $0.bundleID < $1.bundleID }
            XCTAssertEqual(firstRead, secondRead, file: file, line: line)
            XCTAssertEqual(firstRead.map(\.bundleID), ["com.example.disabled", "com.example.enabled"], file: file, line: line)
            XCTAssertEqual(firstRead.map(\.isEnabled), [false, true], file: file, line: line)
            XCTAssertTrue(firstRead.allSatisfy { $0.action == .dontRecord }, file: file, line: line)

            var edited = try XCTUnwrap(firstRead.last, file: file, line: line)
            edited.displayName = "Edited Synthetic App"
            edited.action = .record
            edited.isEnabled = false
            let added = try ApplicationRule(
                bundleID: "com.example.added-after-migration",
                displayName: "Added After Migration",
                action: .dontRecord,
                isEnabled: true
            )
            let persisted = [edited, added]
            config.applicationRules = persisted
            return persisted
        }()

        let config = UserDefaultsConfig(defaults: try XCTUnwrap(UserDefaults(suiteName: suiteName)))
        XCTAssertEqual(
            config.applicationRules,
            expectedRules,
            "A reopened config must retain exact user edits without re-importing the V1.0.5 fixture",
            file: file,
            line: line
        )
        let legacy = config.blockedApps.sorted { $0.bundleID < $1.bundleID }
        XCTAssertEqual(
            legacy.map(\.bundleID),
            ["com.example.disabled", "com.example.enabled"],
            "Legacy values remain for fail-safe/downgrade",
            file: file,
            line: line
        )
        XCTAssertEqual(legacy.map(\.isEnabled), [false, true], file: file, line: line)
    }

    func assertSchemaVersions(
        expectedHighestMigration: Int,
        userVersion: Int,
        database: DatabaseConnection,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        XCTAssertEqual(try highestMigration(database: database), expectedHighestMigration, file: file, line: line)
        XCTAssertEqual(try scalarInt("PRAGMA user_version;", database: database), userVersion, file: file, line: line)
    }

    func assertDatabaseHealthy(
        database: DatabaseConnection,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        XCTAssertEqual(try scalarText("PRAGMA integrity_check;", database: database), "ok", file: file, line: line)
        XCTAssertEqual(try scalarInt("SELECT COUNT(*) FROM pragma_foreign_key_check;", database: database), 0, file: file, line: line)
    }

    func assertSchemaConvergesWithFreshV110(
        database: DatabaseConnection,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let fresh = try TemporaryDatabase()
        defer { fresh.remove() }
        XCTAssertEqual(
            try MigrationManager(
                database: fresh.connection,
                capabilityProbe: { Self.supportedCapabilities }
            ).migrate(),
            .available,
            file: file,
            line: line
        )
        XCTAssertEqual(
            try schemaSignature(database: database),
            try schemaSignature(database: fresh.connection),
            file: file,
            line: line
        )
    }

    func schemaSignature(database: DatabaseConnection) throws -> [String] {
        let statement = try database.prepare(
            """
            SELECT type || '|' || name || '|' || tbl_name || '|' || COALESCE(sql, '')
            FROM sqlite_schema
            WHERE name NOT LIKE 'sqlite_%'
            ORDER BY type, name;
            """
        )
        defer { sqlite3_finalize(statement) }
        var rows: [String] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let value = sqlite3_column_text(statement, 0) else {
                throw DatabaseError.stepFailed("Schema signature contains a missing value")
            }
            rows.append(String(cString: value))
        }
        return rows
    }

    func assertRelationalFallbackFindsHistory(
        database: DatabaseConnection,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let repository = ClipboardHistoryRepository(database: database)
        XCTAssertEqual(
            try repository.fetchTextHistory(matching: "upgrade searchable").map(\.id),
            [1051],
            file: file,
            line: line
        )
    }

    func indexedMatches(database: DatabaseConnection) throws -> [Int64] {
        let statement = try database.prepare(
            "SELECT rowid FROM clipboard_history_fts WHERE clipboard_history_fts MATCH 'upgrade' ORDER BY rowid;"
        )
        defer { sqlite3_finalize(statement) }
        var ids: [Int64] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            ids.append(sqlite3_column_int64(statement, 0))
        }
        return ids
    }

    func highestMigration(database: DatabaseConnection) throws -> Int {
        try scalarInt("SELECT COALESCE(MAX(version), 0) FROM schema_migrations;", database: database)
    }

    func migrationCount(version: Int, database: DatabaseConnection) throws -> Int {
        try scalarInt("SELECT COUNT(*) FROM schema_migrations WHERE version = \(version);", database: database)
    }

    func tableExists(_ name: String, database: DatabaseConnection) throws -> Bool {
        try objectType(name, database: database) == "table"
    }

    func objectType(_ name: String, database: DatabaseConnection) throws -> String? {
        let statement = try database.prepare(
            "SELECT type FROM sqlite_schema WHERE name = ? LIMIT 1;"
        )
        defer { sqlite3_finalize(statement) }
        guard sqlite3_bind_text(statement, 1, name, -1, SQLITE_TRANSIENT) == SQLITE_OK else {
            throw DatabaseError.bindFailed(database.lastErrorMessage)
        }
        guard sqlite3_step(statement) == SQLITE_ROW else { return nil }
        guard let value = sqlite3_column_text(statement, 0) else { return nil }
        return String(cString: value)
    }

    func scalarInt(_ sql: String, database: DatabaseConnection) throws -> Int {
        let statement = try database.prepare(sql)
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else {
            throw DatabaseError.stepFailed(database.lastErrorMessage)
        }
        return Int(sqlite3_column_int64(statement, 0))
    }

    func scalarText(_ sql: String, database: DatabaseConnection) throws -> String {
        let statement = try database.prepare(sql)
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW,
              let value = sqlite3_column_text(statement, 0) else {
            throw DatabaseError.stepFailed(database.lastErrorMessage)
        }
        return String(cString: value)
    }
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
