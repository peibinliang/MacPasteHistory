import Foundation

/// Type-safe wrapper around `UserDefaults` for persisting app settings.
/// Writes are immediately synchronized; reads fall back to `DefaultDefaults` when no value exists.
struct UserDefaultsConfig: @unchecked Sendable {
    private let defaults: UserDefaults

    var backingDefaults: UserDefaults {
        defaults
    }

    let isIsolatedQASession: Bool

    init(
        defaults: UserDefaults? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) {
        if let defaults {
            self.defaults = defaults
            self.isIsolatedQASession = false
        } else if let suiteName = AppLaunchPolicy.isolatedUserDefaultsSuiteName(environment: environment),
                  let isolatedDefaults = UserDefaults(suiteName: suiteName) {
            self.defaults = isolatedDefaults
            self.isIsolatedQASession = true
        } else {
            self.defaults = .standard
            self.isIsolatedQASession = false
        }
    }

    // MARK: - Keys

    enum Key: String {
        case shouldRecordText = "config.shouldRecordText"
        case shouldRecordImage = "config.shouldRecordImage"
        case maxTextHistoryCount = "config.maxTextHistoryCount"
        case maxImageHistoryCount = "config.maxImageHistoryCount"
        case maxImageSizeInBytes = "config.maxImageSizeInBytes"
        case totalStorageCapInBytes = "config.totalStorageCapInBytes"
        case historyRetentionDays = "config.historyRetentionDays"
        case launchAtStartup = "config.launchAtStartup"
        case showDockIcon = "config.showDockIcon"
        case preferredLanguage = "config.preferredLanguage"
        case appAppearance = "config.appAppearance"
        case recordingPaused = "config.recordingPaused"
        case filterSensitiveContent = "config.filterSensitiveContent"
        case hasAcknowledgedSensitiveContentRisk = "config.hasAcknowledgedSensitiveContentRisk"
        case blockedApps = "config.blockedApps"
        case applicationRules = "config.applicationRules"
        case shortcutKeyCode = "config.shortcutKeyCode"
        case shortcutModifiers = "config.shortcutModifiers"
        case pinnedSlotShortcuts = "config.pinnedSlotShortcuts"
        case automaticPasteEnabled = "config.automaticPasteEnabled"
        case inlineAIPolishEnabled = "config.inlineAIPolishEnabled"
        case inlineAIPolishShortcutKeyCode = "config.inlineAIPolishShortcutKeyCode"
        case inlineAIPolishShortcutModifiers = "config.inlineAIPolishShortcutModifiers"
        case inlineAITranslateEnabled = "config.inlineAITranslateEnabled"
        case inlineAITranslateShortcutKeyCode = "config.inlineAITranslateShortcutKeyCode"
        case inlineAITranslateShortcutModifiers = "config.inlineAITranslateShortcutModifiers"
        case inlineAITranslationTarget = "config.inlineAITranslationTarget"
        case inlineAIPolishRolePrompt = "config.inlineAIPolishRolePrompt"
        case inlineAITranslateRolePrompt = "config.inlineAITranslateRolePrompt"
        case screenshotWorkbenchEnabled = "config.screenshotWorkbenchEnabled"
        case screenshotWorkbenchShortcutKeyCode = "config.screenshotWorkbenchShortcutKeyCode"
        case screenshotWorkbenchShortcutModifiers = "config.screenshotWorkbenchShortcutModifiers"
        case screenshotOCREnabled = "config.screenshotOCREnabled"
        case screenshotOCRShortcutKeyCode = "config.screenshotOCRShortcutKeyCode"
        case screenshotOCRShortcutModifiers = "config.screenshotOCRShortcutModifiers"
        case screenshotTranslateEnabled = "config.screenshotTranslateEnabled"
        case screenshotTranslateShortcutKeyCode = "config.screenshotTranslateShortcutKeyCode"
        case screenshotTranslateShortcutModifiers = "config.screenshotTranslateShortcutModifiers"
        case screenshotScrollingEnabled = "config.screenshotScrollingEnabled"
        case screenshotScrollingShortcutKeyCode = "config.screenshotScrollingShortcutKeyCode"
        case screenshotScrollingShortcutModifiers = "config.screenshotScrollingShortcutModifiers"
        case screenshotTranslationTarget = "config.screenshotTranslationTarget"
        case screenshotAutoCopyResult = "config.screenshotAutoCopyResult"
        case aiModelIdentifier = "config.aiModelIdentifier"
        case hasAcknowledgedAIRemoteProcessing = "config.hasAcknowledgedAIRemoteProcessing"
        case aiTranslationTarget = "config.aiTranslationTarget"
    }

    // MARK: - Generic accessors

    func bool(forKey key: Key, defaultValue: Bool) -> Bool {
        defaults.object(forKey: key.rawValue) == nil ? defaultValue : defaults.bool(forKey: key.rawValue)
    }

    func integer(forKey key: Key, defaultValue: Int) -> Int {
        defaults.object(forKey: key.rawValue) == nil ? defaultValue : defaults.integer(forKey: key.rawValue)
    }

    func setBool(_ value: Bool, forKey key: Key) {
        defaults.set(value, forKey: key.rawValue)
    }

    func setInteger(_ value: Int, forKey key: Key) {
        defaults.set(value, forKey: key.rawValue)
    }

    func string(forKey key: Key) -> String? {
        defaults.string(forKey: key.rawValue)
    }

    func setString(_ value: String?, forKey key: Key) {
        if let value {
            defaults.set(value, forKey: key.rawValue)
        } else {
            defaults.removeObject(forKey: key.rawValue)
        }
    }

    func removeValue(forKey key: Key) {
        defaults.removeObject(forKey: key.rawValue)
    }

    // MARK: - Convenience properties

    var shouldRecordText: Bool {
        get { bool(forKey: .shouldRecordText, defaultValue: DefaultSettings.shouldRecordText) }
        set { setBool(newValue, forKey: .shouldRecordText) }
    }

    var shouldRecordImage: Bool {
        get { bool(forKey: .shouldRecordImage, defaultValue: DefaultSettings.shouldRecordImage) }
        set { setBool(newValue, forKey: .shouldRecordImage) }
    }

    var maxTextHistoryCount: Int {
        get { positiveInteger(forKey: .maxTextHistoryCount, defaultValue: DefaultSettings.maxTextHistoryCount) }
        set { setInteger(newValue, forKey: .maxTextHistoryCount) }
    }

    var maxImageHistoryCount: Int {
        get { positiveInteger(forKey: .maxImageHistoryCount, defaultValue: DefaultSettings.maxImageHistoryCount) }
        set { setInteger(newValue, forKey: .maxImageHistoryCount) }
    }

    var maxImageSizeInBytes: Int {
        get { positiveInteger(forKey: .maxImageSizeInBytes, defaultValue: DefaultSettings.maxImageSizeInBytes) }
        set { setInteger(newValue, forKey: .maxImageSizeInBytes) }
    }

    var totalStorageCapInBytes: Int {
        get { positiveInteger(forKey: .totalStorageCapInBytes, defaultValue: DefaultSettings.totalStorageCapInBytes) }
        set { setInteger(newValue, forKey: .totalStorageCapInBytes) }
    }

    var historyRetentionDays: Int {
        get { positiveInteger(forKey: .historyRetentionDays, defaultValue: DefaultSettings.historyRetentionDays) }
        set { setInteger(newValue, forKey: .historyRetentionDays) }
    }

    var launchAtStartup: Bool {
        get { bool(forKey: .launchAtStartup, defaultValue: false) }
        set { setBool(newValue, forKey: .launchAtStartup) }
    }

    var showDockIcon: Bool {
        get { bool(forKey: .showDockIcon, defaultValue: false) }
        set { setBool(newValue, forKey: .showDockIcon) }
    }

    var preferredLanguage: String? {
        get { defaults.string(forKey: Key.preferredLanguage.rawValue) }
        set {
            if let newValue {
                defaults.set(newValue, forKey: Key.preferredLanguage.rawValue)
            } else {
                defaults.removeObject(forKey: Key.preferredLanguage.rawValue)
            }
        }
    }

    var appAppearance: AppAppearance {
        get {
            guard let value = string(forKey: .appAppearance),
                  let appearance = AppAppearance(rawValue: value) else {
                return .system
            }
            return appearance
        }
        set { setString(newValue.rawValue, forKey: .appAppearance) }
    }

    var recordingPaused: Bool {
        get { bool(forKey: .recordingPaused, defaultValue: false) }
        set { setBool(newValue, forKey: .recordingPaused) }
    }

    var filterSensitiveContent: Bool {
        get { bool(forKey: .filterSensitiveContent, defaultValue: DefaultSettings.filterSensitiveContent) }
        set { setBool(newValue, forKey: .filterSensitiveContent) }
    }

    var hasAcknowledgedSensitiveContentRisk: Bool {
        get { bool(forKey: .hasAcknowledgedSensitiveContentRisk, defaultValue: false) }
        set { setBool(newValue, forKey: .hasAcknowledgedSensitiveContentRisk) }
    }

    var blockedApps: [BlockedAppEntry] {
        get {
            guard let data = string(forKey: .blockedApps)?.data(using: .utf8),
                  let entries = try? JSONDecoder().decode([BlockedAppEntry].self, from: data) else {
                return []
            }
            return entries
        }
        set {
            guard let data = try? JSONEncoder().encode(newValue),
                  let value = String(data: data, encoding: .utf8) else {
                setString(nil, forKey: .blockedApps)
                return
            }
            setString(value, forKey: .blockedApps)
        }
    }

    var applicationRules: [ApplicationRule] {
        get {
            if let encoded = string(forKey: .applicationRules),
               let data = encoded.data(using: .utf8) {
                guard let envelope = try? JSONDecoder().decode(ApplicationRulesEnvelope.self, from: data),
                      envelope.version == ApplicationRulesEnvelope.currentVersion else {
                    return legacyRules(includeDisabled: false)
                }
                return Self.deduplicatedRules(envelope.rules)
            }

            let migrated = legacyRules(includeDisabled: true)
            if migrated.isEmpty == false {
                persistApplicationRules(migrated)
            }
            return migrated
        }
        set {
            persistApplicationRules(Self.deduplicatedRules(newValue))
        }
    }

    var shortcutConfiguration: ShortcutConfiguration {
        get {
            guard defaults.object(forKey: Key.shortcutKeyCode.rawValue) != nil,
                  defaults.object(forKey: Key.shortcutModifiers.rawValue) != nil else {
                return .default
            }
            return ShortcutConfiguration(
                keyCode: UInt32(integer(forKey: .shortcutKeyCode, defaultValue: Int(ShortcutConfiguration.default.keyCode))),
                modifiers: UInt32(integer(forKey: .shortcutModifiers, defaultValue: Int(ShortcutConfiguration.default.modifiers)))
            )
        }
        set {
            setInteger(Int(newValue.keyCode), forKey: .shortcutKeyCode)
            setInteger(Int(newValue.modifiers), forKey: .shortcutModifiers)
        }
    }

    var pinnedSlotShortcutPreferences: [PinnedSlotShortcutPreference] {
        get {
            let saved: [PinnedSlotShortcutPreference]
            if let data = string(forKey: .pinnedSlotShortcuts)?.data(using: .utf8),
               let decoded = try? JSONDecoder().decode([PinnedSlotShortcutPreference].self, from: data) {
                saved = decoded
            } else {
                saved = []
            }
            let byNumber = Dictionary(saved.map { ($0.number.rawValue, $0) }, uniquingKeysWith: { first, _ in first })
            return (1...9).compactMap { rawValue in
                guard let number = PinnedSlotNumber(rawValue: rawValue) else { return nil }
                return byNumber[rawValue] ?? PinnedSlotShortcutPreference(
                    number: number,
                    configuration: nil,
                    isEnabled: false
                )
            }
        }
        set {
            guard let data = try? JSONEncoder().encode(newValue),
                  let encoded = String(data: data, encoding: .utf8) else { return }
            setString(encoded, forKey: .pinnedSlotShortcuts)
        }
    }

    var enabledPinnedSlotShortcutConfigurations: [PinnedSlotNumber: ShortcutConfiguration] {
        Dictionary(uniqueKeysWithValues: pinnedSlotShortcutPreferences.compactMap { preference in
            guard preference.isEnabled, let configuration = preference.configuration else { return nil }
            return (preference.number, configuration)
        })
    }

    var automaticPasteEnabled: Bool {
        get { bool(forKey: .automaticPasteEnabled, defaultValue: DefaultSettings.automaticPasteEnabled) }
        set { setBool(newValue, forKey: .automaticPasteEnabled) }
    }

    var inlineAIPolishEnabled: Bool {
        get { bool(forKey: .inlineAIPolishEnabled, defaultValue: DefaultSettings.inlineAIPolishEnabled) }
        set { setBool(newValue, forKey: .inlineAIPolishEnabled) }
    }

    var inlineAIPolishShortcutConfiguration: ShortcutConfiguration {
        get {
            guard defaults.object(forKey: Key.inlineAIPolishShortcutKeyCode.rawValue) != nil,
                  defaults.object(forKey: Key.inlineAIPolishShortcutModifiers.rawValue) != nil else {
                return .inlineAIPolishDefault
            }
            return ShortcutConfiguration(
                keyCode: UInt32(
                    integer(
                        forKey: .inlineAIPolishShortcutKeyCode,
                        defaultValue: Int(ShortcutConfiguration.inlineAIPolishDefault.keyCode)
                    )
                ),
                modifiers: UInt32(
                    integer(
                        forKey: .inlineAIPolishShortcutModifiers,
                        defaultValue: Int(ShortcutConfiguration.inlineAIPolishDefault.modifiers)
                    )
                )
            )
        }
        set {
            setInteger(Int(newValue.keyCode), forKey: .inlineAIPolishShortcutKeyCode)
            setInteger(Int(newValue.modifiers), forKey: .inlineAIPolishShortcutModifiers)
        }
    }

    var aiModelIdentifier: String {
        get {
            guard let value = string(forKey: .aiModelIdentifier)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  value.isEmpty == false else {
                return DefaultSettings.aiModelIdentifier
            }
            return value
        }
        set {
            let value = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            setString(value.isEmpty ? nil : value, forKey: .aiModelIdentifier)
        }
    }

    var hasAcknowledgedAIRemoteProcessing: Bool {
        get { bool(forKey: .hasAcknowledgedAIRemoteProcessing, defaultValue: false) }
        set { setBool(newValue, forKey: .hasAcknowledgedAIRemoteProcessing) }
    }

    var aiTranslationTarget: AITranslationTarget {
        get {
            guard let value = string(forKey: .aiTranslationTarget),
                  let target = AITranslationTarget(rawValue: value) else {
                return DefaultSettings.aiTranslationTarget
            }
            return target
        }
        set { setString(newValue.rawValue, forKey: .aiTranslationTarget) }
    }

    var inlineAITranslateEnabled: Bool {
        get { bool(forKey: .inlineAITranslateEnabled, defaultValue: DefaultSettings.inlineAITranslateEnabled) }
        set { setBool(newValue, forKey: .inlineAITranslateEnabled) }
    }

    var inlineAITranslateShortcutConfiguration: ShortcutConfiguration {
        get {
            guard defaults.object(forKey: Key.inlineAITranslateShortcutKeyCode.rawValue) != nil,
                  defaults.object(forKey: Key.inlineAITranslateShortcutModifiers.rawValue) != nil else {
                return .inlineAITranslateDefault
            }
            return ShortcutConfiguration(
                keyCode: UInt32(
                    integer(
                        forKey: .inlineAITranslateShortcutKeyCode,
                        defaultValue: Int(ShortcutConfiguration.inlineAITranslateDefault.keyCode)
                    )
                ),
                modifiers: UInt32(
                    integer(
                        forKey: .inlineAITranslateShortcutModifiers,
                        defaultValue: Int(ShortcutConfiguration.inlineAITranslateDefault.modifiers)
                    )
                )
            )
        }
        set {
            setInteger(Int(newValue.keyCode), forKey: .inlineAITranslateShortcutKeyCode)
            setInteger(Int(newValue.modifiers), forKey: .inlineAITranslateShortcutModifiers)
        }
    }

    var inlineAITranslationTarget: AITranslationTarget {
        get {
            guard let value = string(forKey: .inlineAITranslationTarget),
                  let target = AITranslationTarget(rawValue: value) else {
                return DefaultSettings.inlineAITranslationTarget
            }
            return target
        }
        set { setString(newValue.rawValue, forKey: .inlineAITranslationTarget) }
    }

    var inlineAIPolishRolePrompt: String {
        get {
            normalizedRolePrompt(
                forKey: .inlineAIPolishRolePrompt,
                defaultPrompt: DefaultSettings.inlineAIPolishRolePrompt
            )
        }
        set {
            persistRolePrompt(newValue, forKey: .inlineAIPolishRolePrompt)
        }
    }

    var inlineAITranslateRolePrompt: String {
        get {
            normalizedRolePrompt(
                forKey: .inlineAITranslateRolePrompt,
                defaultPrompt: DefaultSettings.inlineAITranslateRolePrompt
            )
        }
        set {
            persistRolePrompt(newValue, forKey: .inlineAITranslateRolePrompt)
        }
    }

    var screenshotWorkbenchEnabled: Bool {
        get { bool(forKey: .screenshotWorkbenchEnabled, defaultValue: DefaultSettings.screenshotWorkbenchEnabled) }
        set { setBool(newValue, forKey: .screenshotWorkbenchEnabled) }
    }

    var screenshotWorkbenchShortcutConfiguration: ShortcutConfiguration {
        get {
            shortcutConfiguration(
                keyCodeKey: .screenshotWorkbenchShortcutKeyCode,
                modifiersKey: .screenshotWorkbenchShortcutModifiers,
                defaultConfiguration: .screenshotWorkbenchDefault
            )
        }
        set {
            setShortcutConfiguration(
                newValue,
                keyCodeKey: .screenshotWorkbenchShortcutKeyCode,
                modifiersKey: .screenshotWorkbenchShortcutModifiers
            )
        }
    }

    var screenshotOCREnabled: Bool {
        get { bool(forKey: .screenshotOCREnabled, defaultValue: DefaultSettings.screenshotOCREnabled) }
        set { setBool(newValue, forKey: .screenshotOCREnabled) }
    }

    var screenshotOCRShortcutConfiguration: ShortcutConfiguration {
        get {
            shortcutConfiguration(
                keyCodeKey: .screenshotOCRShortcutKeyCode,
                modifiersKey: .screenshotOCRShortcutModifiers,
                defaultConfiguration: .screenshotOCRDefault
            )
        }
        set {
            setShortcutConfiguration(
                newValue,
                keyCodeKey: .screenshotOCRShortcutKeyCode,
                modifiersKey: .screenshotOCRShortcutModifiers
            )
        }
    }

    var screenshotTranslateEnabled: Bool {
        get { bool(forKey: .screenshotTranslateEnabled, defaultValue: DefaultSettings.screenshotTranslateEnabled) }
        set { setBool(newValue, forKey: .screenshotTranslateEnabled) }
    }

    var screenshotTranslateShortcutConfiguration: ShortcutConfiguration {
        get {
            shortcutConfiguration(
                keyCodeKey: .screenshotTranslateShortcutKeyCode,
                modifiersKey: .screenshotTranslateShortcutModifiers,
                defaultConfiguration: .screenshotTranslateDefault
            )
        }
        set {
            setShortcutConfiguration(
                newValue,
                keyCodeKey: .screenshotTranslateShortcutKeyCode,
                modifiersKey: .screenshotTranslateShortcutModifiers
            )
        }
    }

    var screenshotScrollingEnabled: Bool {
        get { bool(forKey: .screenshotScrollingEnabled, defaultValue: DefaultSettings.screenshotScrollingEnabled) }
        set { setBool(newValue, forKey: .screenshotScrollingEnabled) }
    }

    var screenshotScrollingShortcutConfiguration: ShortcutConfiguration {
        get {
            shortcutConfiguration(
                keyCodeKey: .screenshotScrollingShortcutKeyCode,
                modifiersKey: .screenshotScrollingShortcutModifiers,
                defaultConfiguration: .screenshotScrollingDefault
            )
        }
        set {
            setShortcutConfiguration(
                newValue,
                keyCodeKey: .screenshotScrollingShortcutKeyCode,
                modifiersKey: .screenshotScrollingShortcutModifiers
            )
        }
    }

    var screenshotTranslationTarget: AITranslationTarget {
        get {
            guard let value = string(forKey: .screenshotTranslationTarget),
                  let target = AITranslationTarget(rawValue: value) else {
                return DefaultSettings.screenshotTranslationTarget
            }
            return target
        }
        set { setString(newValue.rawValue, forKey: .screenshotTranslationTarget) }
    }

    var screenshotAutoCopyResult: Bool {
        get { bool(forKey: .screenshotAutoCopyResult, defaultValue: DefaultSettings.screenshotAutoCopyResult) }
        set { setBool(newValue, forKey: .screenshotAutoCopyResult) }
    }

    private func shortcutConfiguration(
        keyCodeKey: Key,
        modifiersKey: Key,
        defaultConfiguration: ShortcutConfiguration
    ) -> ShortcutConfiguration {
        guard defaults.object(forKey: keyCodeKey.rawValue) != nil,
              defaults.object(forKey: modifiersKey.rawValue) != nil else {
            return defaultConfiguration
        }
        return ShortcutConfiguration(
            keyCode: UInt32(
                integer(forKey: keyCodeKey, defaultValue: Int(defaultConfiguration.keyCode))
            ),
            modifiers: UInt32(
                integer(forKey: modifiersKey, defaultValue: Int(defaultConfiguration.modifiers))
            )
        )
    }

    private func setShortcutConfiguration(
        _ configuration: ShortcutConfiguration,
        keyCodeKey: Key,
        modifiersKey: Key
    ) {
        setInteger(Int(configuration.keyCode), forKey: keyCodeKey)
        setInteger(Int(configuration.modifiers), forKey: modifiersKey)
    }

    private func positiveInteger(forKey key: Key, defaultValue: Int) -> Int {
        let value = integer(forKey: key, defaultValue: defaultValue)
        return value > 0 ? value : defaultValue
    }

    private func normalizedRolePrompt(forKey key: Key, defaultPrompt: String) -> String {
        guard let stored = string(forKey: key) else {
            return defaultPrompt
        }
        let trimmed = stored.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else {
            return defaultPrompt
        }
        return String(trimmed.prefix(DefaultSettings.maxRolePromptCharacters))
    }

    private func persistRolePrompt(_ value: String, forKey key: Key) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else {
            removeValue(forKey: key)
            return
        }
        let bounded = String(trimmed.prefix(DefaultSettings.maxRolePromptCharacters))
        setString(bounded, forKey: key)
    }

    private func legacyRules(includeDisabled: Bool) -> [ApplicationRule] {
        blockedApps.compactMap { entry in
            guard includeDisabled || entry.isEnabled else { return nil }
            return try? ApplicationRule(
                bundleID: entry.bundleID,
                displayName: entry.displayName,
                action: .dontRecord,
                isEnabled: entry.isEnabled,
                createdAt: entry.createdAt,
                updatedAt: entry.updatedAt
            )
        }
    }

    private func persistApplicationRules(_ rules: [ApplicationRule]) {
        guard let data = try? JSONEncoder().encode(
            ApplicationRulesEnvelope(rules: Self.deduplicatedRules(rules))
        ) else {
            return
        }
        guard let encoded = String(data: data, encoding: .utf8) else { return }
        setString(encoded, forKey: .applicationRules)
    }

    private static func deduplicatedRules(_ rules: [ApplicationRule]) -> [ApplicationRule] {
        var identities = Set<String>()
        return rules.filter { identities.insert($0.bundleID).inserted }
    }
}
