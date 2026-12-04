import Carbon
import Foundation

enum GlobalShortcutAction: Hashable {
    case showMainPanel
    case inlineAIPolish
    case inlineAITranslate
    case screenshotWorkbench
    case screenshotOCR
    case screenshotTranslate
    case screenshotScrolling
    case pinnedSlot(PinnedSlotNumber)
}

protocol MultiShortcutRegistrationManaging: AnyObject {
    var eventHandler: ((GlobalShortcutAction) -> Void)? { get set }
    func register(action: GlobalShortcutAction, configuration: ShortcutConfiguration) -> OSStatus
    func unregister(action: GlobalShortcutAction)
}

struct PinnedSlotShortcutPreference: Codable, Equatable {
    let number: PinnedSlotNumber
    let configuration: ShortcutConfiguration?
    let isEnabled: Bool
}

final class PinnedSlotShortcutService {
    private let registrationManager: any MultiShortcutRegistrationManaging
    private var registeredSlots: Set<PinnedSlotNumber> = []
    private(set) var states: [PinnedSlotNumber: ShortcutRegistrationState] = [:]
    var onSlotShortcut: ((PinnedSlotNumber) -> Void)?

    init(registrationManager: any MultiShortcutRegistrationManaging) {
        self.registrationManager = registrationManager
        registrationManager.eventHandler = { [weak self] action in
            guard case .pinnedSlot(let number) = action,
                  self?.registeredSlots.contains(number) == true else { return }
            self?.onSlotShortcut?(number)
        }
    }

    @discardableResult
    func register(
        configurations: [PinnedSlotNumber: ShortcutConfiguration]
    ) -> [PinnedSlotNumber: ShortcutRegistrationState] {
        for number in configurations.keys.sorted() {
            if let configuration = configurations[number] {
                _ = register(configuration: configuration, for: number)
            }
        }
        return states
    }

    @discardableResult
    func register(
        configuration: ShortcutConfiguration,
        for number: PinnedSlotNumber
    ) -> ShortcutRegistrationState {
        if registeredSlots.contains(number) {
            registrationManager.unregister(action: .pinnedSlot(number))
            registeredSlots.remove(number)
        }
        guard configuration.isValid else {
            let state = ShortcutRegistrationState.invalid(configuration)
            states[number] = state
            return state
        }
        let status = registrationManager.register(
            action: .pinnedSlot(number),
            configuration: configuration
        )
        let state: ShortcutRegistrationState
        if status == noErr {
            registeredSlots.insert(number)
            state = .registered(configuration)
        } else {
            state = .conflict(configuration, status)
        }
        states[number] = state
        return state
    }

    func unregister(_ number: PinnedSlotNumber) {
        registrationManager.unregister(action: .pinnedSlot(number))
        registeredSlots.remove(number)
        states[number] = .unregistered
    }
}

final class PinnedSlotShortcutRuntime {
    private let shortcutService: PinnedSlotShortcutService
    private let reuseSlot: (PinnedSlotNumber) -> Void

    init(shortcutService: PinnedSlotShortcutService, reuseSlot: @escaping (PinnedSlotNumber) -> Void) {
        self.shortcutService = shortcutService
        self.reuseSlot = reuseSlot
        shortcutService.onSlotShortcut = { [weak self] number in self?.reuseSlot(number) }
    }

    func start(preferences: [PinnedSlotShortcutPreference]) {
        let pairs: [(PinnedSlotNumber, ShortcutConfiguration)] = preferences.compactMap { preference in
            guard preference.isEnabled, let configuration = preference.configuration else { return nil }
            return (preference.number, configuration)
        }
        let configurations = Dictionary(uniqueKeysWithValues: pairs)
        shortcutService.register(configurations: configurations)
    }
}

protocol CarbonHotKeyBackend: AnyObject {
    var eventHandler: ((UInt32) -> Void)? { get set }
    func register(identity: UInt32, keyCode: UInt32, modifiers: UInt32) -> OSStatus
    func unregister(identity: UInt32)
}

final class CarbonMultiShortcutRegistrationManager: MultiShortcutRegistrationManaging {
    var eventHandler: ((GlobalShortcutAction) -> Void)?
    private let backend: any CarbonHotKeyBackend
    private var identitiesByAction: [GlobalShortcutAction: UInt32] = [:]
    private var actionsByIdentity: [UInt32: GlobalShortcutAction] = [:]

    init(backend: any CarbonHotKeyBackend = SystemCarbonHotKeyBackend()) {
        self.backend = backend
        backend.eventHandler = { [weak self] identity in
            guard let self, let action = self.actionsByIdentity[identity] else { return }
            self.eventHandler?(action)
        }
    }

    func register(action: GlobalShortcutAction, configuration: ShortcutConfiguration) -> OSStatus {
        unregister(action: action)
        let identity = Self.identity(for: action)
        let status = backend.register(
            identity: identity,
            keyCode: configuration.keyCode,
            modifiers: configuration.modifiers
        )
        if status == noErr {
            identitiesByAction[action] = identity
            actionsByIdentity[identity] = action
        }
        return status
    }

    func unregister(action: GlobalShortcutAction) {
        guard let identity = identitiesByAction.removeValue(forKey: action) else { return }
        actionsByIdentity.removeValue(forKey: identity)
        backend.unregister(identity: identity)
    }

    func carbonIdentity(for action: GlobalShortcutAction) -> UInt32? { identitiesByAction[action] }
    func action(forCarbonIdentity identity: UInt32) -> GlobalShortcutAction? { actionsByIdentity[identity] }

    private static func identity(for action: GlobalShortcutAction) -> UInt32 {
        switch action {
        case .showMainPanel: 1
        case .inlineAIPolish: 2
        case .inlineAITranslate: 3
        case .screenshotWorkbench: 4
        case .screenshotOCR: 5
        case .screenshotTranslate: 6
        case .screenshotScrolling: 7
        case .pinnedSlot(let number): UInt32(100 + number.rawValue)
        }
    }
}

final class SystemCarbonHotKeyBackend: CarbonHotKeyBackend {
    var eventHandler: ((UInt32) -> Void)?
    private let signature: OSType
    private var hotKeys: [UInt32: EventHotKeyRef] = [:]
    private var handler: EventHandlerRef?

    init(signature: OSType = 0x50494E53) {
        self.signature = signature
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        InstallEventHandler(
            GetEventDispatcherTarget(),
            { _, event, userData in
                guard let event, let userData else { return OSStatus(eventNotHandledErr) }
                var hotKeyID = EventHotKeyID()
                let status = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard status == noErr else { return status }
                let backend = Unmanaged<SystemCarbonHotKeyBackend>.fromOpaque(userData)
                    .takeUnretainedValue()
                guard backend.ownsHotKey(hotKeyID) else {
                    return OSStatus(eventNotHandledErr)
                }
                backend.eventHandler?(hotKeyID.id)
                return noErr
            },
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &handler
        )
    }

    func register(identity: UInt32, keyCode: UInt32, modifiers: UInt32) -> OSStatus {
        unregister(identity: identity)
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(
            keyCode,
            modifiers,
            EventHotKeyID(signature: signature, id: identity),
            GetEventDispatcherTarget(),
            0,
            &reference
        )
        if status == noErr, let reference { hotKeys[identity] = reference }
        return status
    }

    func unregister(identity: UInt32) {
        guard let reference = hotKeys.removeValue(forKey: identity) else { return }
        UnregisterEventHotKey(reference)
    }

    private func ownsHotKey(_ hotKeyID: EventHotKeyID) -> Bool {
        hotKeyID.signature == signature && hotKeys[hotKeyID.id] != nil
    }

    deinit {
        for reference in hotKeys.values { UnregisterEventHotKey(reference) }
        if let handler { RemoveEventHandler(handler) }
    }
}
