import Carbon
import XCTest
@testable import MacPasteHistory

final class PinnedSlotShortcutRuntimeTests: XCTestCase {
    func testStart_shouldRegisterOnlyEnabledPreferencesAndReuseSlotCarriedByEvent() throws {
        let manager = RuntimeFakeMultiShortcutRegistrationManager()
        let service = PinnedSlotShortcutService(registrationManager: manager)
        var reusedSlots: [PinnedSlotNumber] = []
        let runtime = PinnedSlotShortcutRuntime(
            shortcutService: service,
            reuseSlot: { reusedSlots.append($0) }
        )
        let enabledSlot = try PinnedSlotNumber(validating: 4)
        let disabledSlot = try PinnedSlotNumber(validating: 5)
        let enabledConfiguration = ShortcutConfiguration(
            keyCode: UInt32(kVK_ANSI_4),
            modifiers: UInt32(cmdKey | optionKey)
        )

        runtime.start(preferences: [
            PinnedSlotShortcutPreference(
                number: enabledSlot,
                configuration: enabledConfiguration,
                isEnabled: true
            ),
            PinnedSlotShortcutPreference(
                number: disabledSlot,
                configuration: ShortcutConfiguration(
                    keyCode: UInt32(kVK_ANSI_5),
                    modifiers: UInt32(cmdKey | optionKey)
                ),
                isEnabled: false
            )
        ])
        manager.send(.pinnedSlot(enabledSlot))
        manager.send(.pinnedSlot(disabledSlot))

        XCTAssertEqual(manager.registeredActions, [.pinnedSlot(enabledSlot)])
        XCTAssertEqual(reusedSlots, [enabledSlot])
    }

    func testMainPanelShortcutEvent_shouldNotEnterPinnedSlotReuseBoundary() {
        let manager = RuntimeFakeMultiShortcutRegistrationManager()
        let service = PinnedSlotShortcutService(registrationManager: manager)
        var reusedSlots: [PinnedSlotNumber] = []
        let runtime = PinnedSlotShortcutRuntime(
            shortcutService: service,
            reuseSlot: { reusedSlots.append($0) }
        )
        runtime.start(preferences: [])

        manager.send(.showMainPanel)

        XCTAssertTrue(reusedSlots.isEmpty)
    }
}

private final class RuntimeFakeMultiShortcutRegistrationManager: MultiShortcutRegistrationManaging {
    var eventHandler: ((GlobalShortcutAction) -> Void)?
    private(set) var registeredActions: [GlobalShortcutAction] = []

    func register(action: GlobalShortcutAction, configuration: ShortcutConfiguration) -> OSStatus {
        registeredActions.append(action)
        return noErr
    }

    func unregister(action: GlobalShortcutAction) {}

    func send(_ action: GlobalShortcutAction) {
        eventHandler?(action)
    }
}
