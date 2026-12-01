import Carbon
import XCTest
@testable import MacPasteHistory

final class PinnedSlotShortcutPreferencesTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "PinnedSlotShortcutPreferencesTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    func testPinnedSlotShortcutPreferences_whenUnset_shouldProjectNineDisabledSlots() throws {
        let preferences = UserDefaultsConfig(defaults: defaults).pinnedSlotShortcutPreferences

        XCTAssertEqual(preferences.map(\.number.rawValue), Array(1...9))
        XCTAssertTrue(preferences.allSatisfy { $0.isEnabled == false })
        XCTAssertTrue(preferences.allSatisfy { $0.configuration == nil })
    }

    func testPinnedSlotShortcutPreferences_shouldPersistConfigurationAndEnabledStatePerSlot() throws {
        var config = UserDefaultsConfig(defaults: defaults)
        let third = try PinnedSlotNumber(validating: 3)
        let eighth = try PinnedSlotNumber(validating: 8)
        let thirdConfiguration = ShortcutConfiguration(
            keyCode: UInt32(kVK_ANSI_3),
            modifiers: UInt32(cmdKey | optionKey)
        )
        let eighthConfiguration = ShortcutConfiguration(
            keyCode: UInt32(kVK_ANSI_8),
            modifiers: UInt32(controlKey | optionKey)
        )
        config.pinnedSlotShortcutPreferences = [
            PinnedSlotShortcutPreference(
                number: third,
                configuration: thirdConfiguration,
                isEnabled: true
            ),
            PinnedSlotShortcutPreference(
                number: eighth,
                configuration: eighthConfiguration,
                isEnabled: false
            )
        ]

        let reloaded = UserDefaultsConfig(defaults: defaults).pinnedSlotShortcutPreferences

        XCTAssertEqual(reloaded.count, 9)
        XCTAssertEqual(reloaded.first { $0.number == third }?.configuration, thirdConfiguration)
        XCTAssertEqual(reloaded.first { $0.number == third }?.isEnabled, true)
        XCTAssertEqual(reloaded.first { $0.number == eighth }?.configuration, eighthConfiguration)
        XCTAssertEqual(reloaded.first { $0.number == eighth }?.isEnabled, false)
        XCTAssertEqual(reloaded.first { $0.number.rawValue == 1 }?.isEnabled, false)
    }

    func testEnabledPinnedSlotShortcutConfigurations_shouldReturnOnlyEnabledConfiguredSlots() throws {
        var config = UserDefaultsConfig(defaults: defaults)
        let first = try PinnedSlotNumber(validating: 1)
        let second = try PinnedSlotNumber(validating: 2)
        let enabledConfiguration = ShortcutConfiguration(
            keyCode: UInt32(kVK_ANSI_1),
            modifiers: UInt32(cmdKey | optionKey)
        )
        config.pinnedSlotShortcutPreferences = [
            PinnedSlotShortcutPreference(
                number: first,
                configuration: enabledConfiguration,
                isEnabled: true
            ),
            PinnedSlotShortcutPreference(
                number: second,
                configuration: ShortcutConfiguration(
                    keyCode: UInt32(kVK_ANSI_2),
                    modifiers: UInt32(cmdKey | optionKey)
                ),
                isEnabled: false
            )
        ]

        XCTAssertEqual(config.enabledPinnedSlotShortcutConfigurations, [first: enabledConfiguration])
    }
}
