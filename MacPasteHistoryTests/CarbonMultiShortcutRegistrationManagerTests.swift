import Carbon
import XCTest
@testable import MacPasteHistory

final class CarbonMultiShortcutRegistrationManagerTests: XCTestCase {
    func testRegister_shouldGiveMainPanelAndEverySlotStableDistinctCarbonIdentities() throws {
        let backend = FakeCarbonHotKeyBackend()
        let manager = CarbonMultiShortcutRegistrationManager(backend: backend)
        let first = try PinnedSlotNumber(validating: 1)
        let ninth = try PinnedSlotNumber(validating: 9)

        XCTAssertEqual(
            manager.register(action: .showMainPanel, configuration: .default),
            noErr
        )
        XCTAssertEqual(
            manager.register(
                action: .pinnedSlot(first),
                configuration: ShortcutConfiguration(
                    keyCode: UInt32(kVK_ANSI_1),
                    modifiers: UInt32(cmdKey | optionKey)
                )
            ),
            noErr
        )
        XCTAssertEqual(
            manager.register(
                action: .pinnedSlot(ninth),
                configuration: ShortcutConfiguration(
                    keyCode: UInt32(kVK_ANSI_9),
                    modifiers: UInt32(cmdKey | optionKey)
                )
            ),
            noErr
        )

        XCTAssertEqual(Set(backend.registrations.map(\.identity)).count, 3)
        XCTAssertEqual(manager.action(forCarbonIdentity: backend.registrations[0].identity), .showMainPanel)
        XCTAssertEqual(manager.action(forCarbonIdentity: backend.registrations[1].identity), .pinnedSlot(first))
        XCTAssertEqual(manager.action(forCarbonIdentity: backend.registrations[2].identity), .pinnedSlot(ninth))
    }

    func testUnregisterSlot_shouldReleaseOnlyThatCarbonIdentity() throws {
        let backend = FakeCarbonHotKeyBackend()
        let manager = CarbonMultiShortcutRegistrationManager(backend: backend)
        let first = try PinnedSlotNumber(validating: 1)
        let second = try PinnedSlotNumber(validating: 2)
        _ = manager.register(action: .showMainPanel, configuration: .default)
        _ = manager.register(
            action: .pinnedSlot(first),
            configuration: ShortcutConfiguration(keyCode: UInt32(kVK_ANSI_1), modifiers: UInt32(cmdKey))
        )
        _ = manager.register(
            action: .pinnedSlot(second),
            configuration: ShortcutConfiguration(keyCode: UInt32(kVK_ANSI_2), modifiers: UInt32(cmdKey))
        )
        let firstIdentity = try XCTUnwrap(backend.identity(for: .pinnedSlot(first), manager: manager))

        manager.unregister(action: .pinnedSlot(first))

        XCTAssertEqual(backend.unregisteredIdentities, [firstIdentity])
        XCTAssertNotNil(manager.carbonIdentity(for: .showMainPanel))
        XCTAssertNil(manager.carbonIdentity(for: .pinnedSlot(first)))
        XCTAssertNotNil(manager.carbonIdentity(for: .pinnedSlot(second)))
    }

    func testBackendEvent_shouldTranslateCarbonIdentityBackToSlotAction() throws {
        let backend = FakeCarbonHotKeyBackend()
        let manager = CarbonMultiShortcutRegistrationManager(backend: backend)
        let slot = try PinnedSlotNumber(validating: 7)
        var receivedAction: GlobalShortcutAction?
        manager.eventHandler = { receivedAction = $0 }
        _ = manager.register(
            action: .pinnedSlot(slot),
            configuration: ShortcutConfiguration(keyCode: UInt32(kVK_ANSI_7), modifiers: UInt32(cmdKey))
        )
        let identity = try XCTUnwrap(manager.carbonIdentity(for: .pinnedSlot(slot)))

        backend.send(identity)

        XCTAssertEqual(receivedAction, .pinnedSlot(slot))
    }
}

private final class FakeCarbonHotKeyBackend: CarbonHotKeyBackend {
    struct Registration {
        let identity: UInt32
        let keyCode: UInt32
        let modifiers: UInt32
    }

    var eventHandler: ((UInt32) -> Void)?
    private(set) var registrations: [Registration] = []
    private(set) var unregisteredIdentities: [UInt32] = []

    func register(identity: UInt32, keyCode: UInt32, modifiers: UInt32) -> OSStatus {
        registrations.append(Registration(identity: identity, keyCode: keyCode, modifiers: modifiers))
        return noErr
    }

    func unregister(identity: UInt32) {
        unregisteredIdentities.append(identity)
    }

    func send(_ identity: UInt32) {
        eventHandler?(identity)
    }

    func identity(
        for action: GlobalShortcutAction,
        manager: CarbonMultiShortcutRegistrationManager
    ) -> UInt32? {
        manager.carbonIdentity(for: action)
    }
}
