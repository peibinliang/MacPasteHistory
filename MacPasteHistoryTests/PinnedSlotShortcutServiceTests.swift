import Carbon
import XCTest
@testable import MacPasteHistory

final class PinnedSlotShortcutServiceTests: XCTestCase {
    func testRegisterConfiguredShortcuts_shouldRegisterEveryEnabledSlotWithIndependentIdentity() throws {
        let manager = FakeMultiShortcutRegistrationManager()
        let service = PinnedSlotShortcutService(registrationManager: manager)
        let first = try PinnedSlotNumber(validating: 1)
        let ninth = try PinnedSlotNumber(validating: 9)
        let firstConfiguration = ShortcutConfiguration(
            keyCode: UInt32(kVK_ANSI_1),
            modifiers: UInt32(cmdKey | optionKey)
        )
        let ninthConfiguration = ShortcutConfiguration(
            keyCode: UInt32(kVK_ANSI_9),
            modifiers: UInt32(cmdKey | optionKey)
        )
        let configurations = [first: firstConfiguration, ninth: ninthConfiguration]

        let states = service.register(configurations: configurations)

        XCTAssertEqual(states[first], .registered(firstConfiguration))
        XCTAssertEqual(states[ninth], .registered(ninthConfiguration))
        XCTAssertEqual(manager.registrations.map(\.action), [.pinnedSlot(first), .pinnedSlot(ninth)])
    }

    func testRegistrationConflict_shouldDisableOnlyConflictingSlotAndPreserveOtherSlotRegistrations() throws {
        let manager = FakeMultiShortcutRegistrationManager()
        let second = try PinnedSlotNumber(validating: 2)
        manager.statusByAction[.pinnedSlot(second)] = OSStatus(eventHotKeyExistsErr)
        let service = PinnedSlotShortcutService(registrationManager: manager)
        let first = try PinnedSlotNumber(validating: 1)
        let third = try PinnedSlotNumber(validating: 3)
        let configurations = Dictionary(uniqueKeysWithValues: [first, second, third].map { slot in
            (slot, ShortcutConfiguration(
                keyCode: UInt32(kVK_ANSI_0 + slot.rawValue),
                modifiers: UInt32(cmdKey | optionKey)
            ))
        })
        let firstConfiguration = try XCTUnwrap(configurations[first])
        let secondConfiguration = try XCTUnwrap(configurations[second])
        let thirdConfiguration = try XCTUnwrap(configurations[third])

        let states = service.register(configurations: configurations)

        XCTAssertEqual(states[second], .conflict(secondConfiguration, OSStatus(eventHotKeyExistsErr)))
        XCTAssertEqual(states[first], .registered(firstConfiguration))
        XCTAssertEqual(states[third], .registered(thirdConfiguration))
        XCTAssertTrue(manager.activeActions.contains(.pinnedSlot(first)))
        XCTAssertFalse(manager.activeActions.contains(.pinnedSlot(second)))
        XCTAssertTrue(manager.activeActions.contains(.pinnedSlot(third)))
    }

    func testSlotRegistration_shouldNotUnregisterOrReplaceMainPanelShortcut() throws {
        let manager = FakeMultiShortcutRegistrationManager()
        let mainConfiguration = ShortcutConfiguration.default
        XCTAssertEqual(
            manager.register(action: .showMainPanel, configuration: mainConfiguration),
            noErr
        )
        let slot = try PinnedSlotNumber(validating: 5)
        let service = PinnedSlotShortcutService(registrationManager: manager)

        _ = service.register(
            configuration: ShortcutConfiguration(
                keyCode: UInt32(kVK_ANSI_5),
                modifiers: UInt32(cmdKey | optionKey)
            ),
            for: slot
        )

        XCTAssertTrue(manager.activeActions.contains(.showMainPanel))
        XCTAssertTrue(manager.activeActions.contains(.pinnedSlot(slot)))
        XCTAssertFalse(manager.unregisteredActions.contains(.showMainPanel))
    }

    func testReconfiguringOneSlot_shouldLeaveOtherRegistrationsUntouched() throws {
        let manager = FakeMultiShortcutRegistrationManager()
        let service = PinnedSlotShortcutService(registrationManager: manager)
        let first = try PinnedSlotNumber(validating: 1)
        let second = try PinnedSlotNumber(validating: 2)
        _ = service.register(
            configuration: ShortcutConfiguration(keyCode: UInt32(kVK_ANSI_1), modifiers: UInt32(cmdKey)),
            for: first
        )
        _ = service.register(
            configuration: ShortcutConfiguration(keyCode: UInt32(kVK_ANSI_2), modifiers: UInt32(cmdKey)),
            for: second
        )

        _ = service.register(
            configuration: ShortcutConfiguration(keyCode: UInt32(kVK_ANSI_3), modifiers: UInt32(cmdKey)),
            for: first
        )

        XCTAssertEqual(manager.unregisteredActions, [.pinnedSlot(first)])
        XCTAssertTrue(manager.activeActions.contains(.pinnedSlot(first)))
        XCTAssertTrue(manager.activeActions.contains(.pinnedSlot(second)))
    }

    func testRegisteredSlotEvent_shouldCarryPinnedSlotNumber() throws {
        let manager = FakeMultiShortcutRegistrationManager()
        let service = PinnedSlotShortcutService(registrationManager: manager)
        let slot = try PinnedSlotNumber(validating: 6)
        var receivedSlot: PinnedSlotNumber?
        service.onSlotShortcut = { receivedSlot = $0 }
        _ = service.register(
            configuration: ShortcutConfiguration(
                keyCode: UInt32(kVK_ANSI_6),
                modifiers: UInt32(cmdKey | optionKey)
            ),
            for: slot
        )

        manager.send(.pinnedSlot(slot))

        XCTAssertEqual(receivedSlot, slot)
    }
}

private final class FakeMultiShortcutRegistrationManager: MultiShortcutRegistrationManaging {
    struct Registration: Equatable {
        let action: GlobalShortcutAction
        let configuration: ShortcutConfiguration
    }

    var eventHandler: ((GlobalShortcutAction) -> Void)?
    var statusByAction: [GlobalShortcutAction: OSStatus] = [:]
    private(set) var registrations: [Registration] = []
    private(set) var activeActions: Set<GlobalShortcutAction> = []
    private(set) var unregisteredActions: [GlobalShortcutAction] = []

    func register(action: GlobalShortcutAction, configuration: ShortcutConfiguration) -> OSStatus {
        registrations.append(Registration(action: action, configuration: configuration))
        let status = statusByAction[action] ?? noErr
        if status == noErr {
            activeActions.insert(action)
        }
        return status
    }

    func unregister(action: GlobalShortcutAction) {
        unregisteredActions.append(action)
        activeActions.remove(action)
    }

    func send(_ action: GlobalShortcutAction) {
        guard activeActions.contains(action) else { return }
        eventHandler?(action)
    }
}
