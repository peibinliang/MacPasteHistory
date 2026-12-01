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

    func testCapturePolicy_shouldReturnExplicitReasonsInPrivacyPrecedenceOrder() {
        let policy = CapturePolicy()

        XCTAssertEqual(
            policy.decide(
                isRecordingPaused: true,
                applicationAction: .dontRecord,
                normalizedBundleID: "com.example.passwords",
                sensitiveContentEvaluation: { true },
                isNormalCaptureEnabled: false
            ),
            .reject(.recordingPaused)
        )
        XCTAssertEqual(
            policy.decide(
                isRecordingPaused: false,
                applicationAction: .dontRecord,
                normalizedBundleID: "com.example.passwords",
                sensitiveContentEvaluation: { true },
                isNormalCaptureEnabled: false
            ),
            .reject(.applicationRuleDontRecord(bundleID: "com.example.passwords"))
        )
        XCTAssertEqual(
            policy.decide(
                isRecordingPaused: false,
                applicationAction: .record,
                normalizedBundleID: "com.example.editor",
                sensitiveContentEvaluation: { true },
                isNormalCaptureEnabled: false
            ),
            .reject(.sensitiveContent)
        )
        XCTAssertEqual(
            policy.decide(
                isRecordingPaused: false,
                applicationAction: .record,
                normalizedBundleID: "com.example.editor",
                sensitiveContentEvaluation: { false },
                isNormalCaptureEnabled: false
            ),
            .reject(.normalCaptureDisabled)
        )
        XCTAssertEqual(
            policy.decide(
                isRecordingPaused: false,
                applicationAction: .record,
                normalizedBundleID: "com.example.editor",
                sensitiveContentEvaluation: { false },
                isNormalCaptureEnabled: true
            ),
            .allow
        )
    }

    func testCapturePolicy_shouldNotInspectSensitivePayloadAfterEarlierRejection() {
        let policy = CapturePolicy()
        var sensitiveInspectionCount = 0
        let inspectSensitiveContent = {
            sensitiveInspectionCount += 1
            return true
        }

        _ = policy.decide(
            isRecordingPaused: true,
            applicationAction: .record,
            normalizedBundleID: "com.example.editor",
            sensitiveContentEvaluation: inspectSensitiveContent,
            isNormalCaptureEnabled: true
        )
        _ = policy.decide(
            isRecordingPaused: false,
            applicationAction: .dontRecord,
            normalizedBundleID: "com.example.passwords",
            sensitiveContentEvaluation: inspectSensitiveContent,
            isNormalCaptureEnabled: true
        )

        XCTAssertEqual(sensitiveInspectionCount, 0)
    }

    func testCapturePolicyRejectionReason_shouldContainPolicyMetadataButNoClipboardPayload() {
        let copiedSecret = "Authorization: Bearer must-never-enter-a-policy-result"
        let decision = CapturePolicy().decide(
            isRecordingPaused: false,
            applicationAction: .dontRecord,
            normalizedBundleID: "com.example.passwords",
            sensitiveContentEvaluation: { copiedSecret.isEmpty },
            isNormalCaptureEnabled: true
        )

        XCTAssertEqual(decision, .reject(.applicationRuleDontRecord(bundleID: "com.example.passwords")))
        XCTAssertFalse(String(reflecting: decision).contains(copiedSecret))
    }
}
