import Carbon
import Foundation

final class InlineAIPolishShortcutService {
    private static let hotKeySignature: OSType = 0x4149504C // 'AIPL'

    private let logger = Logger(category: "InlineAIPolishShortcutService")
    private var config: UserDefaultsConfig
    private let registrationManager: any MultiShortcutRegistrationManaging
    private(set) var registrationState: ShortcutRegistrationState = .unregistered
    var onShortcutTriggered: (() -> Void)?

    init(
        config: UserDefaultsConfig = UserDefaultsConfig(),
        registrationManager: (any MultiShortcutRegistrationManaging)? = nil
    ) {
        self.config = config
        if let registrationManager {
            self.registrationManager = registrationManager
        } else if config.isIsolatedQASession {
            self.registrationManager = IsolatedQAMultiShortcutRegistrationManager()
        } else {
            self.registrationManager = CarbonMultiShortcutRegistrationManager(
                backend: SystemCarbonHotKeyBackend(signature: Self.hotKeySignature)
            )
        }
        self.registrationManager.eventHandler = { [weak self] action in
            guard action == .inlineAIPolish,
                  case .registered = self?.registrationState else {
                return
            }
            self?.onShortcutTriggered?()
        }
    }

    @discardableResult
    func syncWithConfiguration() -> ShortcutRegistrationState {
        guard config.inlineAIPolishEnabled else {
            unregister()
            return registrationState
        }
        return register(configuration: config.inlineAIPolishShortcutConfiguration, persistOnSuccess: false)
    }

    @discardableResult
    func setEnabled(_ isEnabled: Bool, configuration: ShortcutConfiguration) -> ShortcutRegistrationState {
        if isEnabled == false {
            unregister()
            config.inlineAIPolishEnabled = false
            config.inlineAIPolishShortcutConfiguration = configuration
            return .unregistered
        }
        let state = register(configuration: configuration, persistOnSuccess: true)
        if case .registered = state {
            config.inlineAIPolishEnabled = true
        }
        return state
    }

    @discardableResult
    func updateConfiguration(_ configuration: ShortcutConfiguration) -> ShortcutRegistrationState {
        guard config.inlineAIPolishEnabled else {
            guard configuration.isValid else {
                registrationState = .invalid(configuration)
                return registrationState
            }
            config.inlineAIPolishShortcutConfiguration = configuration
            registrationState = .unregistered
            return registrationState
        }
        return register(configuration: configuration, persistOnSuccess: true)
    }

    @discardableResult
    func resetToDefault() -> ShortcutRegistrationState {
        updateConfiguration(.inlineAIPolishDefault)
    }

    func unregister() {
        registrationManager.unregister(action: .inlineAIPolish)
        registrationState = .unregistered
    }

    private func register(
        configuration: ShortcutConfiguration,
        persistOnSuccess: Bool
    ) -> ShortcutRegistrationState {
        guard configuration.isValid else {
            registrationState = .invalid(configuration)
            return registrationState
        }

        let previousConfiguration: ShortcutConfiguration?
        if case .registered(let registered) = registrationState {
            previousConfiguration = registered
        } else {
            previousConfiguration = nil
        }

        registrationManager.unregister(action: .inlineAIPolish)
        let status = registrationManager.register(
            action: .inlineAIPolish,
            configuration: configuration
        )
        guard status == noErr else {
            logger.error("Failed to register inline AI polish shortcut: \(status)")
            if let previousConfiguration,
               registrationManager.register(
                   action: .inlineAIPolish,
                   configuration: previousConfiguration
               ) == noErr {
                registrationState = .registered(previousConfiguration)
            } else {
                registrationState = .conflict(configuration, status)
            }
            return registrationState
        }

        if persistOnSuccess {
            config.inlineAIPolishShortcutConfiguration = configuration
        }
        registrationState = .registered(configuration)
        logger.info("Inline AI polish shortcut registered: \(configuration.displayLabel)")
        return registrationState
    }

    deinit {
        unregister()
    }
}

private final class IsolatedQAMultiShortcutRegistrationManager: MultiShortcutRegistrationManaging {
    var eventHandler: ((GlobalShortcutAction) -> Void)?
    func register(action: GlobalShortcutAction, configuration: ShortcutConfiguration) -> OSStatus { noErr }
    func unregister(action: GlobalShortcutAction) {}
}
