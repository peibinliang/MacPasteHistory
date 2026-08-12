import XCTest
@testable import MacPasteHistory

final class PrivacyServiceTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "PrivacyServiceTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    func testApplicationAction_whenRuleIsMissingOrDisabled_shouldDefaultToRecord() throws {
        var config = UserDefaultsConfig(defaults: defaults)
        config.applicationRules = [
            try ApplicationRule(
                bundleID: "com.example.disabled",
                displayName: "Disabled",
                action: .dontRecord,
                isEnabled: false
            )
        ]
        let service = PrivacyService(config: config)

        XCTAssertEqual(service.applicationAction(for: "com.example.missing"), .record)
        XCTAssertEqual(service.applicationAction(for: "COM.EXAMPLE.DISABLED"), .record)
        XCTAssertEqual(service.applicationAction(for: nil), .record)
    }

    func testApplicationAction_shouldMatchNormalizedRecordAndDontRecordRules() throws {
        var config = UserDefaultsConfig(defaults: defaults)
        config.applicationRules = [
            try ApplicationRule(
                bundleID: "com.example.editor",
                displayName: "Editor",
                action: .record
            ),
            try ApplicationRule(
                bundleID: "com.example.passwords",
                displayName: "Passwords",
                action: .dontRecord
            )
        ]
        let service = PrivacyService(config: config)

        XCTAssertEqual(service.applicationAction(for: " COM.EXAMPLE.EDITOR "), .record)
        XCTAssertEqual(service.applicationAction(for: " COM.EXAMPLE.PASSWORDS "), .dontRecord)
    }

    func testApplicationAction_whenNewEnvelopeIsMalformed_shouldUseEnabledLegacyDenyFailSafe() {
        var config = UserDefaultsConfig(defaults: defaults)
        config.blockedApps = [
            BlockedAppEntry(bundleID: "com.example.passwords", displayName: "Passwords", isEnabled: true)
        ]
        defaults.set(#"{"version":1,"rules":null}"#, forKey: UserDefaultsConfig.Key.applicationRules.rawValue)
        let service = PrivacyService(config: config)

        XCTAssertEqual(service.applicationAction(for: "COM.EXAMPLE.PASSWORDS"), .dontRecord)
        XCTAssertEqual(service.applicationAction(for: "com.example.other"), .record)
    }
}
