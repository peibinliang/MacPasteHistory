import Carbon
import Foundation

struct InlineAIShortcutDescriptor: @unchecked Sendable {
    let action: GlobalShortcutAction
    let hotKeySignature: OSType
    let defaultShortcut: ShortcutConfiguration
    let legacyConflictingDefault: ShortcutConfiguration?
    let isEnabledKeyPath: WritableKeyPath<UserDefaultsConfig, Bool>
    let configurationKeyPath: WritableKeyPath<UserDefaultsConfig, ShortcutConfiguration>

    init(
        action: GlobalShortcutAction,
        hotKeySignature: OSType,
        defaultShortcut: ShortcutConfiguration,
        legacyConflictingDefault: ShortcutConfiguration? = nil,
        isEnabledKeyPath: WritableKeyPath<UserDefaultsConfig, Bool>,
        configurationKeyPath: WritableKeyPath<UserDefaultsConfig, ShortcutConfiguration>
    ) {
        self.action = action
        self.hotKeySignature = hotKeySignature
        self.defaultShortcut = defaultShortcut
        self.legacyConflictingDefault = legacyConflictingDefault
        self.isEnabledKeyPath = isEnabledKeyPath
        self.configurationKeyPath = configurationKeyPath
    }

    static let polish = InlineAIShortcutDescriptor(
        action: .inlineAIPolish,
        hotKeySignature: 0x4149504C, // 'AIPL'
        defaultShortcut: .inlineAIPolishDefault,
        isEnabledKeyPath: \.inlineAIPolishEnabled,
        configurationKeyPath: \.inlineAIPolishShortcutConfiguration
    )

    static let translate = InlineAIShortcutDescriptor(
        action: .inlineAITranslate,
        hotKeySignature: 0x41495452, // 'AITR'
        defaultShortcut: .inlineAITranslateDefault,
        isEnabledKeyPath: \.inlineAITranslateEnabled,
        configurationKeyPath: \.inlineAITranslateShortcutConfiguration
    )

    static let screenshotWorkbench = InlineAIShortcutDescriptor(
        action: .screenshotWorkbench,
        hotKeySignature: 0x53435742, // 'SCWB'
        defaultShortcut: .screenshotWorkbenchDefault,
        legacyConflictingDefault: .legacyV114ScreenshotWorkbenchDefault,
        isEnabledKeyPath: \.screenshotWorkbenchEnabled,
        configurationKeyPath: \.screenshotWorkbenchShortcutConfiguration
    )

    static let screenshotOCR = InlineAIShortcutDescriptor(
        action: .screenshotOCR,
        hotKeySignature: 0x53434F43, // 'SCOC'
        defaultShortcut: .screenshotOCRDefault,
        legacyConflictingDefault: .legacyV114ScreenshotOCRDefault,
        isEnabledKeyPath: \.screenshotOCREnabled,
        configurationKeyPath: \.screenshotOCRShortcutConfiguration
    )

    static let screenshotTranslate = InlineAIShortcutDescriptor(
        action: .screenshotTranslate,
        hotKeySignature: 0x53435452, // 'SCTR'
        defaultShortcut: .screenshotTranslateDefault,
        isEnabledKeyPath: \.screenshotTranslateEnabled,
        configurationKeyPath: \.screenshotTranslateShortcutConfiguration
    )

    static let screenshotScrolling = InlineAIShortcutDescriptor(
        action: .screenshotScrolling,
        hotKeySignature: 0x53434C47, // 'SCLG'
        defaultShortcut: .screenshotScrollingDefault,
        isEnabledKeyPath: \.screenshotScrollingEnabled,
        configurationKeyPath: \.screenshotScrollingShortcutConfiguration
    )
}

final class InlineAIPolishShortcutService {
    private let logger = Logger(category: "InlineAIPolishShortcutService")
    private var config: UserDefaultsConfig
    private let descriptor: InlineAIShortcutDescriptor
    private let registrationManager: any MultiShortcutRegistrationManaging
    private(set) var registrationState: ShortcutRegistrationState = .unregistered
    var onShortcutTriggered: (() -> Void)?

    init(
        config: UserDefaultsConfig = UserDefaultsConfig(),
        descriptor: InlineAIShortcutDescriptor = .polish,
        registrationManager: (any MultiShortcutRegistrationManaging)? = nil
    ) {
        self.config = config
        self.descriptor = descriptor
        if let registrationManager {
            self.registrationManager = registrationManager
        } else if config.isIsolatedQASession {
            self.registrationManager = IsolatedQAMultiShortcutRegistrationManager()
        } else {
            self.registrationManager = CarbonMultiShortcutRegistrationManager(
                backend: SystemCarbonHotKeyBackend(signature: descriptor.hotKeySignature)
            )
        }
        let expectedAction = descriptor.action
        self.registrationManager.eventHandler = { [weak self] action in
            guard action == expectedAction,
                  case .registered = self?.registrationState else {
                return
            }
            self?.onShortcutTriggered?()
        }
    }

    @discardableResult
    func syncWithConfiguration() -> ShortcutRegistrationState {
        guard config[keyPath: descriptor.isEnabledKeyPath] else {
            unregister()
            return registrationState
        }
        let configured = config[keyPath: descriptor.configurationKeyPath]
        let state = register(configuration: configured, persistOnSuccess: false)
        if case .conflict = state,
           let legacyDefault = descriptor.legacyConflictingDefault,
           configured == legacyDefault,
           configured != descriptor.defaultShortcut {
            // v1.1.4 启用开关时持久化了与系统热键或常驻软件冲突的旧默认值（⌃⌘S / ⌃⌘O），
            // 启动检测到冲突时自动迁移至无冲突的新默认值。
            return register(configuration: descriptor.defaultShortcut, persistOnSuccess: true)
        }
        return state
    }

    @discardableResult
    func setEnabled(_ isEnabled: Bool, configuration: ShortcutConfiguration) -> ShortcutRegistrationState {
        if isEnabled == false {
            unregister()
            config[keyPath: descriptor.isEnabledKeyPath] = false
            config[keyPath: descriptor.configurationKeyPath] = configuration
            return .unregistered
        }
        let state = register(configuration: configuration, persistOnSuccess: true)
        if case .registered = state {
            config[keyPath: descriptor.isEnabledKeyPath] = true
        }
        return state
    }

    @discardableResult
    func updateConfiguration(_ configuration: ShortcutConfiguration) -> ShortcutRegistrationState {
        guard config[keyPath: descriptor.isEnabledKeyPath] else {
            guard configuration.isValid else {
                registrationState = .invalid(configuration)
                return registrationState
            }
            config[keyPath: descriptor.configurationKeyPath] = configuration
            registrationState = .unregistered
            return registrationState
        }
        return register(configuration: configuration, persistOnSuccess: true)
    }

    @discardableResult
    func resetToDefault() -> ShortcutRegistrationState {
        updateConfiguration(descriptor.defaultShortcut)
    }

    func unregister() {
        registrationManager.unregister(action: descriptor.action)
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

        registrationManager.unregister(action: descriptor.action)
        let status = registrationManager.register(
            action: descriptor.action,
            configuration: configuration
        )
        guard status == noErr else {
            logger.error("Failed to register inline AI shortcut: \(status)")
            if let previousConfiguration,
               registrationManager.register(
                   action: descriptor.action,
                   configuration: previousConfiguration
               ) == noErr {
                registrationState = .registered(previousConfiguration)
            } else {
                registrationState = .conflict(configuration, status)
            }
            return registrationState
        }

        if persistOnSuccess {
            config[keyPath: descriptor.configurationKeyPath] = configuration
        }
        registrationState = .registered(configuration)
        logger.info("Inline AI shortcut registered: \(configuration.displayLabel)")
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
