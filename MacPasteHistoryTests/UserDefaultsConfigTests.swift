import XCTest
@testable import MacPasteHistory

final class UserDefaultsConfigTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "MacPasteHistoryTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    func testTotalStorageCapInBytes_shouldPersistConfiguredValue() {
        var config = UserDefaultsConfig(defaults: defaults)

        config.totalStorageCapInBytes = 500 * 1024 * 1024

        let reloadedConfig = UserDefaultsConfig(defaults: defaults)
        XCTAssertEqual(reloadedConfig.totalStorageCapInBytes, 500 * 1024 * 1024)
    }

    func testTotalStorageCapInBytes_whenUnset_shouldUseDefaultValue() {
        let config = UserDefaultsConfig(defaults: defaults)

        XCTAssertEqual(config.totalStorageCapInBytes, DefaultSettings.totalStorageCapInBytes)
    }

    func testMaxImageSizeInBytes_whenPersistedValueIsInvalid_shouldUseDefaultValue() {
        defaults.set(0, forKey: UserDefaultsConfig.Key.maxImageSizeInBytes.rawValue)
        let config = UserDefaultsConfig(defaults: defaults)

        XCTAssertEqual(config.maxImageSizeInBytes, DefaultSettings.maxImageSizeInBytes)
    }

    func testRecordingPaused_shouldPersistConfiguredValue() {
        var config = UserDefaultsConfig(defaults: defaults)

        config.recordingPaused = true

        XCTAssertTrue(UserDefaultsConfig(defaults: defaults).recordingPaused)
    }

    func testFilterSensitiveContent_whenUnset_shouldDefaultToEnabled() {
        XCTAssertTrue(UserDefaultsConfig(defaults: defaults).filterSensitiveContent)
    }

    func testSensitiveContentPreferences_shouldPersistDisabledAndAcknowledgedValues() {
        var config = UserDefaultsConfig(defaults: defaults)
        config.filterSensitiveContent = false
        config.hasAcknowledgedSensitiveContentRisk = true

        let reloaded = UserDefaultsConfig(defaults: defaults)
        XCTAssertFalse(reloaded.filterSensitiveContent)
        XCTAssertTrue(reloaded.hasAcknowledgedSensitiveContentRisk)
    }

    func testBlockedApps_shouldPersistStructuredEntries() {
        var config = UserDefaultsConfig(defaults: defaults)
        let entry = BlockedAppEntry(bundleID: "com.apple.Safari", displayName: "Safari")

        config.blockedApps = [entry]

        XCTAssertEqual(UserDefaultsConfig(defaults: defaults).blockedApps, [entry])
    }

    func testApplicationRule_shouldNormalizeIdentityAndExposeOnlySupportedActions() throws {
        let createdAt = Date(timeIntervalSince1970: 1_700_000_000)
        let rule = try ApplicationRule(
            bundleID: "  COM.Example.Editor  ",
            displayName: "Editor",
            action: .dontRecord,
            isEnabled: true,
            createdAt: createdAt,
            updatedAt: createdAt
        )

        XCTAssertEqual(rule.bundleID, "com.example.editor")
        XCTAssertEqual(ApplicationRuleAction.allCases.map(\.rawValue), ["record", "dontRecord"])
        XCTAssertEqual(rule.createdAt, createdAt)
        XCTAssertEqual(rule.updatedAt, createdAt)
    }

    func testApplicationRuleDecoding_shouldNormalizePersistedIdentity() throws {
        let json = """
        {
          "bundleID": "  COM.Example.Editor  ",
          "displayName": "  Editor  ",
          "action": "dontRecord",
          "isEnabled": true,
          "createdAt": 1700000000,
          "updatedAt": 1700000010
        }
        """

        let rule = try JSONDecoder().decode(ApplicationRule.self, from: Data(json.utf8))

        XCTAssertEqual(rule.bundleID, "com.example.editor")
        XCTAssertEqual(rule.displayName, "Editor")
        XCTAssertEqual(rule.action, .dontRecord)
    }

    func testApplicationRules_shouldPersistVersionedEnvelopeAndDeduplicateNormalizedIdentity() throws {
        var config = UserDefaultsConfig(defaults: defaults)
        let first = try ApplicationRule(
            bundleID: "com.example.Editor",
            displayName: "Editor",
            action: .record
        )
        let duplicate = try ApplicationRule(
            bundleID: " COM.EXAMPLE.EDITOR ",
            displayName: "Duplicate",
            action: .dontRecord
        )

        config.applicationRules = [first, duplicate]

        let reloaded = UserDefaultsConfig(defaults: defaults)
        XCTAssertEqual(reloaded.applicationRules, [first])
        let encoded = try XCTUnwrap(defaults.string(forKey: UserDefaultsConfig.Key.applicationRules.rawValue))
        let data = Data(encoded.utf8)
        let envelope = try JSONDecoder().decode(ApplicationRulesEnvelope.self, from: data)
        XCTAssertEqual(envelope.version, 1)
        XCTAssertEqual(envelope.rules, [first])
    }

    func testApplicationRules_whenEnvelopeContainsInvalidEntry_shouldRetainValidNormalizedRules() {
        let json = """
        {
          "version": 1,
          "rules": [
            {
              "bundleID": " COM.Example.Editor ",
              "displayName": "Editor",
              "action": "record",
              "isEnabled": true,
              "createdAt": 1700000000,
              "updatedAt": 1700000010
            },
            {
              "bundleID": "not-valid",
              "displayName": "Invalid",
              "action": "dontRecord",
              "isEnabled": true,
              "createdAt": 1700000000,
              "updatedAt": 1700000010
            }
          ]
        }
        """
        defaults.set(json, forKey: UserDefaultsConfig.Key.applicationRules.rawValue)

        let rules = UserDefaultsConfig(defaults: defaults).applicationRules

        XCTAssertEqual(rules.count, 1)
        XCTAssertEqual(rules.first?.bundleID, "com.example.editor")
        XCTAssertEqual(rules.first?.action, .record)
    }

    func testApplicationRules_whenLegacyEntriesExist_shouldMigrateLosslesslyAndIdempotently() throws {
        var config = UserDefaultsConfig(defaults: defaults)
        let createdAt = Date(timeIntervalSince1970: 1_690_000_000)
        let updatedAt = Date(timeIntervalSince1970: 1_695_000_000)
        let enabled = BlockedAppEntry(
            bundleID: " COM.Example.Passwords ",
            displayName: "Passwords",
            isEnabled: true,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
        let disabled = BlockedAppEntry(
            bundleID: "com.example.chat",
            displayName: "Chat",
            isEnabled: false,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
        config.blockedApps = [enabled, disabled]

        let firstRead = UserDefaultsConfig(defaults: defaults).applicationRules
        let secondRead = UserDefaultsConfig(defaults: defaults).applicationRules

        XCTAssertEqual(firstRead, secondRead)
        XCTAssertEqual(firstRead.count, 2)
        let passwords = try XCTUnwrap(firstRead.first { $0.bundleID == "com.example.passwords" })
        XCTAssertEqual(passwords.displayName, "Passwords")
        XCTAssertEqual(passwords.action, .dontRecord)
        XCTAssertTrue(passwords.isEnabled)
        XCTAssertEqual(passwords.createdAt, createdAt)
        XCTAssertEqual(passwords.updatedAt, updatedAt)
        XCTAssertEqual(firstRead.first { $0.bundleID == "com.example.chat" }?.isEnabled, false)
        XCTAssertNotNil(defaults.object(forKey: UserDefaultsConfig.Key.blockedApps.rawValue))
    }

    func testApplicationRules_whenNewRuleConflictsWithLegacy_shouldPreserveUserEditedRule() throws {
        var config = UserDefaultsConfig(defaults: defaults)
        config.blockedApps = [
            BlockedAppEntry(bundleID: "com.example.editor", displayName: "Legacy Editor")
        ]
        let edited = try ApplicationRule(
            bundleID: "COM.EXAMPLE.EDITOR",
            displayName: "My Editor",
            action: .record,
            isEnabled: false
        )
        config.applicationRules = [edited]

        let migrated = UserDefaultsConfig(defaults: defaults).applicationRules

        XCTAssertEqual(migrated, [edited])
    }

    func testApplicationRules_whenPersistedIdentityIsNotCanonical_shouldNormalizeBeforeMatching() throws {
        let timestamp = Date(timeIntervalSince1970: 1_700_000_000)
        let rawJSON = """
        {"version":1,"rules":[{"bundleID":" COM.Example.Editor ","displayName":"Editor","action":"dontRecord","isEnabled":true,"createdAt":\(timestamp.timeIntervalSinceReferenceDate),"updatedAt":\(timestamp.timeIntervalSinceReferenceDate)}]}
        """
        defaults.set(rawJSON, forKey: UserDefaultsConfig.Key.applicationRules.rawValue)

        let rule = try XCTUnwrap(UserDefaultsConfig(defaults: defaults).applicationRules.first)

        XCTAssertEqual(rule.bundleID, "com.example.editor")
        XCTAssertEqual(PrivacyService(config: UserDefaultsConfig(defaults: defaults)).applicationAction(for: "COM.EXAMPLE.EDITOR"), .dontRecord)
    }

    func testApplicationRules_whenMigratedRuleIsDeleted_shouldNotRestoreItFromLegacyOnRestart() {
        var config = UserDefaultsConfig(defaults: defaults)
        config.blockedApps = [
            BlockedAppEntry(bundleID: "com.example.legacy", displayName: "Legacy")
        ]
        XCTAssertEqual(config.applicationRules.map(\.bundleID), ["com.example.legacy"])

        config.applicationRules = []

        XCTAssertTrue(UserDefaultsConfig(defaults: defaults).applicationRules.isEmpty)
        XCTAssertFalse(PrivacyService(config: UserDefaultsConfig(defaults: defaults)).isAppBlocked(bundleID: "com.example.legacy"))
        XCTAssertFalse(config.blockedApps.isEmpty, "The legacy key remains available for malformed-data fail-safe and downgrade")
    }

    func testApplicationRules_whenEnvelopeIsMalformed_shouldRetainLegacyDenyWithoutOverwritingCorruption() {
        var config = UserDefaultsConfig(defaults: defaults)
        config.blockedApps = [
            BlockedAppEntry(bundleID: "com.example.passwords", displayName: "Passwords", isEnabled: true),
            BlockedAppEntry(bundleID: "com.example.disabled", displayName: "Disabled", isEnabled: false)
        ]
        let malformed = #"{"version":1,"rules":"not-an-array"}"#
        defaults.set(malformed, forKey: UserDefaultsConfig.Key.applicationRules.rawValue)

        let rules = UserDefaultsConfig(defaults: defaults).applicationRules

        XCTAssertEqual(rules.map(\.bundleID), ["com.example.passwords"])
        XCTAssertEqual(rules.map(\.action), [.dontRecord])
        XCTAssertEqual(defaults.string(forKey: UserDefaultsConfig.Key.applicationRules.rawValue), malformed)
    }

    func testShortcutConfiguration_whenUnset_shouldUseDefaultShortcut() {
        let config = UserDefaultsConfig(defaults: defaults)

        XCTAssertEqual(config.shortcutConfiguration, .default)
    }

    func testShortcutConfiguration_shouldPersistConfiguredShortcut() {
        var config = UserDefaultsConfig(defaults: defaults)
        let shortcut = ShortcutConfiguration(keyCode: 8, modifiers: 1_280)

        config.shortcutConfiguration = shortcut

        XCTAssertEqual(UserDefaultsConfig(defaults: defaults).shortcutConfiguration, shortcut)
    }

    func testAppAppearance_whenUnsetOrInvalid_shouldFollowSystem() {
        let config = UserDefaultsConfig(defaults: defaults)

        XCTAssertEqual(config.appAppearance, .system)

        config.setString("unsupported", forKey: .appAppearance)

        XCTAssertEqual(config.appAppearance, .system)
    }

    func testAppAppearance_shouldPersistLightAndDarkPreferences() {
        var config = UserDefaultsConfig(defaults: defaults)

        config.appAppearance = .light
        XCTAssertEqual(UserDefaultsConfig(defaults: defaults).appAppearance, .light)

        config.appAppearance = .dark
        XCTAssertEqual(UserDefaultsConfig(defaults: defaults).appAppearance, .dark)
    }

    func testAppAppearance_shouldExposeStableValuesAndLocalizationKeys() {
        XCTAssertEqual(AppAppearance.allCases.map(\.id), ["system", "light", "dark"])
        XCTAssertEqual(AppAppearance.allCases.map(\.titleKey), ["Follow System", "Light", "Dark"])
    }

    func testAutomaticPasteEnabled_whenUnset_shouldDefaultToFalse() {
        let config = UserDefaultsConfig(defaults: defaults)

        XCTAssertFalse(config.automaticPasteEnabled)
    }

    func testAutomaticPasteEnabled_shouldPersistExplicitChoice() {
        var config = UserDefaultsConfig(defaults: defaults)

        config.automaticPasteEnabled = true

        XCTAssertTrue(UserDefaultsConfig(defaults: defaults).automaticPasteEnabled)
    }

    func testAISettings_whenUnset_shouldUseSafeDefaults() {
        let config = UserDefaultsConfig(defaults: defaults)

        XCTAssertEqual(config.aiModelIdentifier, DefaultSettings.aiModelIdentifier)
        XCTAssertFalse(config.hasAcknowledgedAIRemoteProcessing)
    }

    func testAISettings_shouldPersistValidatedModelAndAcknowledgment() {
        var config = UserDefaultsConfig(defaults: defaults)

        config.aiModelIdentifier = "deepseek-v4-pro"
        config.hasAcknowledgedAIRemoteProcessing = true

        let reloaded = UserDefaultsConfig(defaults: defaults)
        XCTAssertEqual(reloaded.aiModelIdentifier, "deepseek-v4-pro")
        XCTAssertTrue(reloaded.hasAcknowledgedAIRemoteProcessing)
    }

    func testAIModelIdentifier_whenPersistedValueIsBlank_shouldUseDefault() {
        var config = UserDefaultsConfig(defaults: defaults)

        config.aiModelIdentifier = "  \n"

        XCTAssertEqual(config.aiModelIdentifier, DefaultSettings.aiModelIdentifier)
    }

    func testAITranslationTarget_shouldDefaultPersistAndRejectUnknownValues() {
        var config = UserDefaultsConfig(defaults: defaults)

        XCTAssertEqual(config.aiTranslationTarget, .simplifiedChinese)

        config.aiTranslationTarget = .english
        XCTAssertEqual(UserDefaultsConfig(defaults: defaults).aiTranslationTarget, .english)

        defaults.set("unknown-language", forKey: UserDefaultsConfig.Key.aiTranslationTarget.rawValue)
        XCTAssertEqual(UserDefaultsConfig(defaults: defaults).aiTranslationTarget, .simplifiedChinese)
    }
}
