import Carbon
import Combine
import Foundation

@MainActor
final class SettingsViewModel: ObservableObject {
    @Published var shouldRecordText = DefaultSettings.shouldRecordText
    @Published var shouldRecordImage = DefaultSettings.shouldRecordImage
    @Published var filterSensitiveContent = DefaultSettings.filterSensitiveContent
    @Published var showSensitiveContentWarning = false
    @Published var launchAtStartup = false
    @Published var showDockIcon = false
    @Published var historyRetentionDays = DefaultSettings.historyRetentionDays
    @Published var maxTextHistoryCount = DefaultSettings.maxTextHistoryCount
    @Published var maxImageHistoryCount = DefaultSettings.maxImageHistoryCount
    @Published var singleImageSizeLimit = 20
    @Published var totalStorageCap = DefaultSettings.totalStorageCapInBytes / (1024 * 1024)
    @Published var launchAtStartupErrorMessage: String?
    @Published var appPreferenceMessage: String?
    @Published var selectedLanguage: AppLanguage
    @Published var selectedAppearance: AppAppearance
    @Published var showRestartAlert = false
    @Published var recordingPaused = false
    @Published var blockedApps: [BlockedAppEntry] = []
    @Published var blockedAppBundleID = ""
    @Published var blockedAppDisplayName = ""
    @Published var blockedAppErrorMessage: String?
    @Published var applicationRules: [ApplicationRule] = []
    @Published var applicationRuleBundleID = ""
    @Published var applicationRuleDisplayName = ""
    @Published var applicationRuleAction: ApplicationRuleAction = .dontRecord
    @Published var applicationRuleErrorMessage: String?
    @Published private(set) var editingApplicationRuleID: String?
    @Published var shortcutConfiguration: ShortcutConfiguration
    @Published var shortcutMessage: String?
    @Published private(set) var pinnedSlotShortcutPreferences: [PinnedSlotShortcutPreference] = []
    @Published private(set) var pinnedSlotShortcutStates: [PinnedSlotNumber: ShortcutRegistrationState] = [:]
    @Published private(set) var pinnedSlotShortcutMessages: [PinnedSlotNumber: String] = [:]
    @Published var automaticPasteEnabled = DefaultSettings.automaticPasteEnabled
    @Published private(set) var isAutomaticPastePermissionRequired = false
    @Published var inlineAIPolishEnabled = DefaultSettings.inlineAIPolishEnabled
    @Published var inlineAIPolishShortcutConfiguration: ShortcutConfiguration
    @Published var inlineAIPolishShortcutMessage: String?
    @Published private(set) var isInlineAIPolishPermissionRequired = false
    @Published var inlineAITranslateEnabled = DefaultSettings.inlineAITranslateEnabled
    @Published var inlineAITranslateShortcutConfiguration: ShortcutConfiguration
    @Published var inlineAITranslateShortcutMessage: String?
    @Published var inlineAITranslationTarget = DefaultSettings.inlineAITranslationTarget
    @Published private(set) var isInlineAITranslatePermissionRequired = false
    @Published var inlineAIPolishRolePrompt = DefaultSettings.inlineAIPolishRolePrompt
    @Published var inlineAITranslateRolePrompt = DefaultSettings.inlineAITranslateRolePrompt
    @Published var screenshotWorkbenchEnabled = DefaultSettings.screenshotWorkbenchEnabled
    @Published var screenshotWorkbenchShortcutConfiguration: ShortcutConfiguration
    @Published var screenshotWorkbenchShortcutMessage: String?
    @Published var screenshotOCREnabled = DefaultSettings.screenshotOCREnabled
    @Published var screenshotOCRShortcutConfiguration: ShortcutConfiguration
    @Published var screenshotOCRShortcutMessage: String?
    @Published var screenshotTranslateEnabled = DefaultSettings.screenshotTranslateEnabled
    @Published var screenshotTranslateShortcutConfiguration: ShortcutConfiguration
    @Published var screenshotTranslateShortcutMessage: String?
    @Published var screenshotScrollingEnabled = DefaultSettings.screenshotScrollingEnabled
    @Published var screenshotScrollingShortcutConfiguration: ShortcutConfiguration
    @Published var screenshotScrollingShortcutMessage: String?
    @Published var screenshotTranslationTarget = DefaultSettings.screenshotTranslationTarget
    @Published var screenshotAutoCopyResult = DefaultSettings.screenshotAutoCopyResult
    @Published private(set) var isScreenRecordingPermissionRequired = false
    @Published var aiModelIdentifier = DefaultSettings.aiModelIdentifier {
        didSet {
            let normalizedValue = aiModelIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
            guard normalizedValue.isEmpty == false,
                  normalizedValue != config.aiModelIdentifier else { return }
            config.aiModelIdentifier = normalizedValue
            refreshAITokenUsage()
        }
    }
    @Published var aiAPIKeyEntry = ""
    @Published var aiTranslationTarget = DefaultSettings.aiTranslationTarget
    @Published private(set) var hasStoredAIAPIKey = false
    @Published var aiCredentialMessage: String?
    @Published private(set) var allModelsAIUsage = AITokenUsageSummary.zero
    @Published private(set) var selectedModelAIUsage = AITokenUsageSummary.zero

    private var config: UserDefaultsConfig
    private let loginItemService: LoginItemService
    private let languageManager: LanguageManager
    private let appPreferencesService: AppPreferencesService
    private let appearanceService: AppearanceService
    let shortcutService: ShortcutService
    private let pinnedSlotShortcutService: PinnedSlotShortcutService
    private let inlineAIPolishShortcutService: InlineAIPolishShortcutService
    private let inlineAITranslateShortcutService: InlineAIPolishShortcutService
    private let screenshotWorkbenchShortcutService: InlineAIPolishShortcutService
    private let screenshotOCRShortcutService: InlineAIPolishShortcutService
    private let screenshotTranslateShortcutService: InlineAIPolishShortcutService
    private let screenshotScrollingShortcutService: InlineAIPolishShortcutService
    private let sourceApplicationProvider: SourceApplicationProviding
    private let accessibilityPermissionService: any AccessibilityPermissionServing
    private let screenRecordingPermissionService: any ScreenRecordingPermissionServing
    private let aiCredentialStore: any AICredentialStoring
    private let aiTokenUsageRepository: AITokenUsageRepository?
    private var aiTokenUsageDidChangeCancellable: AnyCancellable?

    init(
        config: UserDefaultsConfig = UserDefaultsConfig(),
        loginItemService: LoginItemService? = nil,
        languageManager: LanguageManager = LanguageManager(),
        appPreferencesService: AppPreferencesService? = nil,
        appearanceService: AppearanceService? = nil,
        shortcutService: ShortcutService? = nil,
        pinnedSlotShortcutService: PinnedSlotShortcutService? = nil,
        inlineAIPolishShortcutService: InlineAIPolishShortcutService? = nil,
        inlineAITranslateShortcutService: InlineAIPolishShortcutService? = nil,
        screenshotWorkbenchShortcutService: InlineAIPolishShortcutService? = nil,
        screenshotOCRShortcutService: InlineAIPolishShortcutService? = nil,
        screenshotTranslateShortcutService: InlineAIPolishShortcutService? = nil,
        screenshotScrollingShortcutService: InlineAIPolishShortcutService? = nil,
        sourceApplicationProvider: SourceApplicationProviding = SourceApplicationProvider(),
        accessibilityPermissionService: any AccessibilityPermissionServing = AccessibilityPermissionService(),
        screenRecordingPermissionService: any ScreenRecordingPermissionServing = ScreenRecordingPermissionService(),
        aiCredentialStore: any AICredentialStoring = LocalFileAICredentialStore(),
        aiTokenUsageRepository: AITokenUsageRepository? = nil
    ) {
        self.config = config
        self.loginItemService = loginItemService ?? LoginItemService(config: config)
        self.languageManager = languageManager
        self.appPreferencesService = appPreferencesService ?? AppPreferencesService(config: config)
        self.appearanceService = appearanceService ?? AppearanceService(config: config)
        self.shortcutService = shortcutService ?? ShortcutService(config: config)
        self.pinnedSlotShortcutService = pinnedSlotShortcutService ?? PinnedSlotShortcutService(
            registrationManager: CarbonMultiShortcutRegistrationManager()
        )
        self.inlineAIPolishShortcutService = inlineAIPolishShortcutService
            ?? InlineAIPolishShortcutService(config: config, descriptor: .polish)
        self.inlineAITranslateShortcutService = inlineAITranslateShortcutService
            ?? InlineAIPolishShortcutService(config: config, descriptor: .translate)
        self.screenshotWorkbenchShortcutService = screenshotWorkbenchShortcutService
            ?? InlineAIPolishShortcutService(config: config, descriptor: .screenshotWorkbench)
        self.screenshotOCRShortcutService = screenshotOCRShortcutService
            ?? InlineAIPolishShortcutService(config: config, descriptor: .screenshotOCR)
        self.screenshotTranslateShortcutService = screenshotTranslateShortcutService
            ?? InlineAIPolishShortcutService(config: config, descriptor: .screenshotTranslate)
        self.screenshotScrollingShortcutService = screenshotScrollingShortcutService
            ?? InlineAIPolishShortcutService(config: config, descriptor: .screenshotScrolling)
        self.sourceApplicationProvider = sourceApplicationProvider
        self.accessibilityPermissionService = accessibilityPermissionService
        self.screenRecordingPermissionService = screenRecordingPermissionService
        self.aiCredentialStore = aiCredentialStore
        self.aiTokenUsageRepository = aiTokenUsageRepository
        self.selectedLanguage = languageManager.currentLanguage
        self.selectedAppearance = config.appAppearance
        self.shortcutConfiguration = config.shortcutConfiguration
        self.inlineAIPolishEnabled = config.inlineAIPolishEnabled
        self.inlineAIPolishShortcutConfiguration = config.inlineAIPolishShortcutConfiguration
        self.inlineAITranslateEnabled = config.inlineAITranslateEnabled
        self.inlineAITranslateShortcutConfiguration = config.inlineAITranslateShortcutConfiguration
        self.inlineAITranslationTarget = config.inlineAITranslationTarget
        self.inlineAIPolishRolePrompt = config.inlineAIPolishRolePrompt
        self.inlineAITranslateRolePrompt = config.inlineAITranslateRolePrompt
        self.screenshotWorkbenchEnabled = config.screenshotWorkbenchEnabled
        self.screenshotWorkbenchShortcutConfiguration = config.screenshotWorkbenchShortcutConfiguration
        self.screenshotOCREnabled = config.screenshotOCREnabled
        self.screenshotOCRShortcutConfiguration = config.screenshotOCRShortcutConfiguration
        self.screenshotTranslateEnabled = config.screenshotTranslateEnabled
        self.screenshotTranslateShortcutConfiguration = config.screenshotTranslateShortcutConfiguration
        self.screenshotScrollingEnabled = config.screenshotScrollingEnabled
        self.screenshotScrollingShortcutConfiguration = config.screenshotScrollingShortcutConfiguration
        self.screenshotTranslationTarget = config.screenshotTranslationTarget
        self.screenshotAutoCopyResult = config.screenshotAutoCopyResult
        aiTokenUsageDidChangeCancellable = NotificationCenter.default.publisher(for: .aiTokenUsageDidChange)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.refreshAITokenUsage()
            }
    }

    func loadSettings() {
        shouldRecordText = config.shouldRecordText
        shouldRecordImage = config.shouldRecordImage
        filterSensitiveContent = config.filterSensitiveContent
        launchAtStartup = config.launchAtStartup
        showDockIcon = config.showDockIcon
        historyRetentionDays = config.historyRetentionDays
        maxTextHistoryCount = config.maxTextHistoryCount
        maxImageHistoryCount = config.maxImageHistoryCount
        singleImageSizeLimit = config.maxImageSizeInBytes / (1024 * 1024)
        totalStorageCap = config.totalStorageCapInBytes / (1024 * 1024)
        recordingPaused = config.recordingPaused
        blockedApps = config.blockedApps
        applicationRules = config.applicationRules
        shortcutConfiguration = config.shortcutConfiguration
        pinnedSlotShortcutPreferences = config.pinnedSlotShortcutPreferences
        selectedAppearance = config.appAppearance
        automaticPasteEnabled = config.automaticPasteEnabled
        inlineAIPolishEnabled = config.inlineAIPolishEnabled
        inlineAIPolishShortcutConfiguration = config.inlineAIPolishShortcutConfiguration
        inlineAITranslateEnabled = config.inlineAITranslateEnabled
        inlineAITranslateShortcutConfiguration = config.inlineAITranslateShortcutConfiguration
        inlineAITranslationTarget = config.inlineAITranslationTarget
        inlineAIPolishRolePrompt = config.inlineAIPolishRolePrompt
        inlineAITranslateRolePrompt = config.inlineAITranslateRolePrompt
        screenshotWorkbenchEnabled = config.screenshotWorkbenchEnabled
        screenshotWorkbenchShortcutConfiguration = config.screenshotWorkbenchShortcutConfiguration
        screenshotOCREnabled = config.screenshotOCREnabled
        screenshotOCRShortcutConfiguration = config.screenshotOCRShortcutConfiguration
        screenshotTranslateEnabled = config.screenshotTranslateEnabled
        screenshotTranslateShortcutConfiguration = config.screenshotTranslateShortcutConfiguration
        screenshotScrollingEnabled = config.screenshotScrollingEnabled
        screenshotScrollingShortcutConfiguration = config.screenshotScrollingShortcutConfiguration
        screenshotTranslationTarget = config.screenshotTranslationTarget
        screenshotAutoCopyResult = config.screenshotAutoCopyResult
        aiModelIdentifier = config.aiModelIdentifier
        aiTranslationTarget = config.aiTranslationTarget
        syncRuntimeShortcutRegistrationDiagnostics()
        refreshAutomaticPastePermissionState()
        refreshAISettingsState()
    }

    func updateShouldRecordText(_ value: Bool) {
        config.shouldRecordText = value
    }

    func updateShouldRecordImage(_ value: Bool) {
        config.shouldRecordImage = value
    }

    func requestSensitiveContentFiltering(_ enabled: Bool) {
        if enabled {
            config.filterSensitiveContent = true
            filterSensitiveContent = true
            return
        }

        guard config.hasAcknowledgedSensitiveContentRisk else {
            filterSensitiveContent = true
            showSensitiveContentWarning = true
            return
        }

        config.filterSensitiveContent = false
        filterSensitiveContent = false
    }

    func confirmSensitiveContentFilteringDisabled() {
        config.hasAcknowledgedSensitiveContentRisk = true
        config.filterSensitiveContent = false
        filterSensitiveContent = false
        showSensitiveContentWarning = false
    }

    func cancelSensitiveContentFilteringDisabled() {
        filterSensitiveContent = true
        showSensitiveContentWarning = false
    }

    func updateLaunchAtStartup(_ value: Bool) {
        do {
            try loginItemService.setLaunchAtLoginEnabled(value)
            launchAtStartup = config.launchAtStartup
            launchAtStartupErrorMessage = nil
        } catch {
            launchAtStartup = config.launchAtStartup
            launchAtStartupErrorMessage = L10n.string("Unable to update the login item. Check macOS Login Items permissions and try again.")
        }
    }

    func updateShowDockIcon(_ value: Bool) {
        let result = appPreferencesService.setDockIconVisible(value)
        appPreferenceMessage = result == .restartRequired
            ? L10n.string("Restart the app to finish applying the Dock icon setting.")
            : nil
    }

    func updateHistoryRetentionDays(_ value: Int) {
        config.historyRetentionDays = value
    }

    func updateMaxTextHistoryCount(_ value: Int) {
        config.maxTextHistoryCount = value
    }

    func updateMaxImageHistoryCount(_ value: Int) {
        config.maxImageHistoryCount = value
    }

    func updateSingleImageSizeLimit(_ megabytes: Int) {
        config.maxImageSizeInBytes = megabytes * 1024 * 1024
    }

    func updateTotalStorageCap(_ megabytes: Int) {
        config.totalStorageCapInBytes = megabytes * 1024 * 1024
    }

    func clearAllData() {
        // Post notification so AppDelegate can trigger repository + file cleanup
        NotificationCenter.default.post(name: .clearAllDataRequested, object: nil)
    }

    func updateLanguage(_ language: AppLanguage) {
        languageManager.setLanguage(language)
        selectedLanguage = language
        showRestartAlert = true
    }

    func updateAppearance(_ appearance: AppAppearance) {
        appearanceService.setAppearance(appearance)
        selectedAppearance = appearance
    }

    func updateRecordingPaused(_ value: Bool) {
        config.recordingPaused = value
        recordingPaused = value
    }

    func updateAutomaticPasteEnabled(_ value: Bool) {
        config.automaticPasteEnabled = value
        automaticPasteEnabled = value
        refreshAutomaticPastePermissionState()
    }

    func openAccessibilitySettings() {
        accessibilityPermissionService.openSystemSettings()
    }

    func updateAIModelIdentifier(_ value: String) {
        config.aiModelIdentifier = value
        aiModelIdentifier = config.aiModelIdentifier
        refreshAITokenUsage()
    }

    func resetAIModelIdentifier() {
        config.removeValue(forKey: .aiModelIdentifier)
        aiModelIdentifier = config.aiModelIdentifier
        refreshAITokenUsage()
    }

    func updateAITranslationTarget(_ target: AITranslationTarget) {
        config.aiTranslationTarget = target
        aiTranslationTarget = target
    }

    func saveAIAPIKey() {
        do {
            try aiCredentialStore.saveAPIKey(aiAPIKeyEntry)
            aiAPIKeyEntry = ""
            hasStoredAIAPIKey = true
            aiCredentialMessage = L10n.string("ai.settings.key-saved")
        } catch {
            aiCredentialMessage = L10n.string("ai.settings.key-save-failed")
        }
    }

    func removeAIAPIKey() {
        do {
            try aiCredentialStore.deleteAPIKey()
            aiAPIKeyEntry = ""
            hasStoredAIAPIKey = false
            aiCredentialMessage = L10n.string("ai.settings.key-removed")
        } catch {
            aiCredentialMessage = L10n.string("ai.settings.key-remove-failed")
        }
    }

    func addBlockedAppFromFields() {
        let bundleID = blockedAppBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName = blockedAppDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        addBlockedApp(bundleID: bundleID, displayName: displayName.isEmpty ? bundleID : displayName)
    }

    func addCurrentForegroundAppToBlockedApps() {
        let source = sourceApplicationProvider.currentSourceApplication()
        guard let bundleID = source.bundleID else {
            blockedAppErrorMessage = L10n.string("Unable to detect the current app.")
            return
        }
        addBlockedApp(bundleID: bundleID, displayName: source.name ?? bundleID)
    }

    func setBlockedAppEnabled(_ entry: BlockedAppEntry, isEnabled: Bool) {
        var entries = config.blockedApps
        guard let index = entries.firstIndex(where: { $0.bundleID == entry.bundleID }) else { return }
        entries[index].isEnabled = isEnabled
        entries[index].updatedAt = Date()
        config.blockedApps = entries
        blockedApps = entries
    }

    func removeBlockedApp(_ entry: BlockedAppEntry) {
        let entries = config.blockedApps.filter { $0.bundleID != entry.bundleID }
        config.blockedApps = entries
        blockedApps = entries
    }

    func addApplicationRuleFromFields() {
        if let editingApplicationRuleID,
           let rule = applicationRules.first(where: { $0.bundleID == editingApplicationRuleID }) {
            updateApplicationRule(
                rule,
                bundleID: applicationRuleBundleID,
                displayName: applicationRuleDisplayName,
                action: applicationRuleAction
            )
            if applicationRuleErrorMessage == nil {
                clearApplicationRuleEditor()
            }
            return
        }
        addApplicationRule(
            bundleID: applicationRuleBundleID,
            displayName: applicationRuleDisplayName,
            action: applicationRuleAction
        )
    }

    func beginEditingApplicationRule(_ rule: ApplicationRule) {
        editingApplicationRuleID = rule.bundleID
        applicationRuleBundleID = rule.bundleID
        applicationRuleDisplayName = rule.displayName
        applicationRuleAction = rule.action
        applicationRuleErrorMessage = nil
    }

    func addLastExternalApplicationToRules() {
        guard let source = sourceApplicationProvider.lastExternalApplication,
              let bundleID = source.bundleID else {
            applicationRuleErrorMessage = L10n.string("Unable to detect the current app.")
            return
        }
        addApplicationRule(
            bundleID: bundleID,
            displayName: source.name ?? bundleID,
            action: applicationRuleAction
        )
    }

    func updateApplicationRule(
        _ rule: ApplicationRule,
        bundleID: String,
        displayName: String,
        action: ApplicationRuleAction
    ) {
        guard let index = applicationRules.firstIndex(where: { $0.bundleID == rule.bundleID }) else {
            return
        }
        do {
            let updated = try ApplicationRule(
                bundleID: bundleID,
                displayName: displayName,
                action: action,
                isEnabled: rule.isEnabled,
                createdAt: rule.createdAt,
                updatedAt: Date()
            )
            guard applicationRules.contains(where: {
                $0.bundleID == updated.bundleID && $0.bundleID != rule.bundleID
            }) == false else {
                applicationRuleErrorMessage = L10n.string("Enter a valid bundle identifier, for example com.apple.Safari.")
                return
            }
            applicationRules[index] = updated
            persistApplicationRules()
        } catch {
            applicationRuleErrorMessage = L10n.string("Enter a valid bundle identifier, for example com.apple.Safari.")
        }
    }

    func setApplicationRuleEnabled(_ rule: ApplicationRule, isEnabled: Bool) {
        guard let index = applicationRules.firstIndex(where: { $0.bundleID == rule.bundleID }) else {
            return
        }
        applicationRules[index].isEnabled = isEnabled
        applicationRules[index].updatedAt = Date()
        persistApplicationRules()
    }

    func removeApplicationRule(_ rule: ApplicationRule) {
        applicationRules.removeAll { $0.bundleID == rule.bundleID }
        persistApplicationRules()
    }

    func updateShortcut(_ shortcut: ShortcutConfiguration) {
        if hasInAppConflict(for: shortcut, excluding: .showMainPanel) {
            shortcutConfiguration = config.shortcutConfiguration
            shortcutMessage = L10n.string("ai.inline-polish.shortcut.conflict")
            return
        }
        let state = shortcutService.register(configuration: shortcut)
        shortcutConfiguration = config.shortcutConfiguration
        switch state {
        case .registered(let configuration):
            shortcutConfiguration = configuration
            shortcutMessage = nil
        case .invalid:
            shortcutMessage = L10n.string("Choose a shortcut with at least one modifier and a non-reserved key.")
        case .conflict(_, let status):
            shortcutMessage = String(format: L10n.string("Shortcut registration failed (%lld). Choose another shortcut."), Int64(status))
        case .unregistered:
            shortcutMessage = L10n.string("Shortcut is not registered.")
        }
    }

    func resetShortcut() {
        updateShortcut(.default)
    }

    func updatePinnedSlotShortcut(
        number: PinnedSlotNumber,
        configuration: ShortcutConfiguration,
        isEnabled: Bool
    ) {
        var preferences = config.pinnedSlotShortcutPreferences
        guard let index = preferences.firstIndex(where: { $0.number == number }) else { return }
        preferences[index] = PinnedSlotShortcutPreference(
            number: number,
            configuration: configuration,
            isEnabled: isEnabled
        )

        if isEnabled == false {
            pinnedSlotShortcutService.unregister(number)
            pinnedSlotShortcutStates[number] = .unregistered
            pinnedSlotShortcutMessages[number] = nil
            config.pinnedSlotShortcutPreferences = preferences
            pinnedSlotShortcutPreferences = preferences
            return
        }

        if hasInAppConflict(for: configuration, excluding: .pinnedSlot(number)) {
            pinnedSlotShortcutStates[number] = .conflict(configuration, OSStatus(eventHotKeyExistsErr))
            pinnedSlotShortcutMessages[number] = L10n.string("pinned.shortcut.conflict")
            return
        }
        let state = pinnedSlotShortcutService.register(configuration: configuration, for: number)
        pinnedSlotShortcutStates[number] = state
        switch state {
        case .registered:
            pinnedSlotShortcutMessages[number] = nil
            config.pinnedSlotShortcutPreferences = preferences
            pinnedSlotShortcutPreferences = preferences
        case .invalid:
            pinnedSlotShortcutMessages[number] = L10n.string("pinned.shortcut.invalid")
        case .conflict:
            pinnedSlotShortcutMessages[number] = L10n.string("pinned.shortcut.conflict")
        case .unregistered:
            pinnedSlotShortcutMessages[number] = L10n.string("pinned.shortcut.unregistered")
        }
    }

    func updatePinnedSlotShortcutConfiguration(
        number: PinnedSlotNumber,
        configuration: ShortcutConfiguration
    ) {
        let isEnabled = pinnedSlotShortcutPreferences.first { $0.number == number }?.isEnabled ?? false
        updatePinnedSlotShortcut(
            number: number,
            configuration: configuration,
            isEnabled: isEnabled
        )
    }

    func updateInlineAIPolishEnabled(_ isEnabled: Bool) {
        if isEnabled == false {
            _ = inlineAIPolishShortcutService.setEnabled(false, configuration: inlineAIPolishShortcutConfiguration)
            inlineAIPolishEnabled = false
            inlineAIPolishShortcutMessage = nil
            refreshAutomaticPastePermissionState()
            return
        }

        if hasInAppConflict(forInlinePolishShortcut: inlineAIPolishShortcutConfiguration) {
            inlineAIPolishEnabled = false
            config.inlineAIPolishEnabled = false
            inlineAIPolishShortcutMessage = L10n.string("ai.inline-polish.shortcut.conflict")
            refreshAutomaticPastePermissionState()
            return
        }

        let state = inlineAIPolishShortcutService.setEnabled(true, configuration: inlineAIPolishShortcutConfiguration)
        applyInlineAIPolishShortcutState(state, attemptedEnable: true)
    }

    func updateInlineAIPolishShortcut(_ shortcut: ShortcutConfiguration) {
        guard shortcut.isValid else {
            inlineAIPolishShortcutMessage = L10n.string(
                "Choose a shortcut with at least one modifier and a non-reserved key."
            )
            inlineAIPolishShortcutConfiguration = config.inlineAIPolishShortcutConfiguration
            return
        }

        if hasInAppConflict(forInlinePolishShortcut: shortcut) {
            inlineAIPolishShortcutMessage = L10n.string("ai.inline-polish.shortcut.conflict")
            inlineAIPolishShortcutConfiguration = config.inlineAIPolishShortcutConfiguration
            return
        }

        let state = inlineAIPolishShortcutService.updateConfiguration(shortcut)
        applyInlineAIPolishShortcutState(state, attemptedEnable: false)
    }

    func resetInlineAIPolishShortcut() {
        updateInlineAIPolishShortcut(.inlineAIPolishDefault)
    }

    private func hasInAppConflict(forInlinePolishShortcut shortcut: ShortcutConfiguration) -> Bool {
        hasInAppConflict(for: shortcut, excluding: .inlineAIPolish)
    }

    func updateInlineAITranslationTarget(_ target: AITranslationTarget) {
        config.inlineAITranslationTarget = target
        inlineAITranslationTarget = target
    }

    func updateInlineAIPolishRolePrompt(_ prompt: String) {
        let clamped = Self.clampRolePrompt(prompt)
        if inlineAIPolishRolePrompt != clamped {
            inlineAIPolishRolePrompt = clamped
        }
        config.inlineAIPolishRolePrompt = clamped
    }

    func resetInlineAIPolishRolePrompt() {
        config.removeValue(forKey: .inlineAIPolishRolePrompt)
        inlineAIPolishRolePrompt = DefaultSettings.inlineAIPolishRolePrompt
    }

    func updateInlineAITranslateRolePrompt(_ prompt: String) {
        let clamped = Self.clampRolePrompt(prompt)
        if inlineAITranslateRolePrompt != clamped {
            inlineAITranslateRolePrompt = clamped
        }
        config.inlineAITranslateRolePrompt = clamped
    }

    func resetInlineAITranslateRolePrompt() {
        config.removeValue(forKey: .inlineAITranslateRolePrompt)
        inlineAITranslateRolePrompt = DefaultSettings.inlineAITranslateRolePrompt
    }

    private static func clampRolePrompt(_ prompt: String) -> String {
        guard prompt.count > DefaultSettings.maxRolePromptCharacters else {
            return prompt
        }
        return String(prompt.prefix(DefaultSettings.maxRolePromptCharacters))
    }

    func updateInlineAITranslateEnabled(_ isEnabled: Bool) {
        if isEnabled == false {
            _ = inlineAITranslateShortcutService.setEnabled(
                false,
                configuration: inlineAITranslateShortcutConfiguration
            )
            inlineAITranslateEnabled = false
            inlineAITranslateShortcutMessage = nil
            refreshAutomaticPastePermissionState()
            return
        }

        if hasInAppConflict(forInlineTranslateShortcut: inlineAITranslateShortcutConfiguration) {
            inlineAITranslateEnabled = false
            config.inlineAITranslateEnabled = false
            inlineAITranslateShortcutMessage = L10n.string("ai.inline-polish.shortcut.conflict")
            refreshAutomaticPastePermissionState()
            return
        }

        let state = inlineAITranslateShortcutService.setEnabled(
            true,
            configuration: inlineAITranslateShortcutConfiguration
        )
        applyInlineAITranslateShortcutState(state, attemptedEnable: true)
    }

    func updateInlineAITranslateShortcut(_ shortcut: ShortcutConfiguration) {
        guard shortcut.isValid else {
            inlineAITranslateShortcutMessage = L10n.string(
                "Choose a shortcut with at least one modifier and a non-reserved key."
            )
            inlineAITranslateShortcutConfiguration = config.inlineAITranslateShortcutConfiguration
            return
        }

        if hasInAppConflict(forInlineTranslateShortcut: shortcut) {
            inlineAITranslateShortcutMessage = L10n.string("ai.inline-polish.shortcut.conflict")
            inlineAITranslateShortcutConfiguration = config.inlineAITranslateShortcutConfiguration
            return
        }

        let state = inlineAITranslateShortcutService.updateConfiguration(shortcut)
        applyInlineAITranslateShortcutState(state, attemptedEnable: false)
    }

    func resetInlineAITranslateShortcut() {
        updateInlineAITranslateShortcut(.inlineAITranslateDefault)
    }

    private func hasInAppConflict(forInlineTranslateShortcut shortcut: ShortcutConfiguration) -> Bool {
        hasInAppConflict(for: shortcut, excluding: .inlineAITranslate)
    }

    func updateScreenshotWorkbenchEnabled(_ isEnabled: Bool) {
        updateFeatureShortcutEnabled(
            isEnabled,
            action: .screenshotWorkbench,
            service: screenshotWorkbenchShortcutService,
            configuration: screenshotWorkbenchShortcutConfiguration,
            enabledKeyPath: \.screenshotWorkbenchEnabled,
            configurationProperty: \.screenshotWorkbenchShortcutConfiguration,
            enabledProperty: \.screenshotWorkbenchEnabled,
            messageProperty: \.screenshotWorkbenchShortcutMessage
        )
    }

    func updateScreenshotWorkbenchShortcut(_ shortcut: ShortcutConfiguration) {
        updateFeatureShortcutConfiguration(
            shortcut,
            action: .screenshotWorkbench,
            service: screenshotWorkbenchShortcutService,
            enabledKeyPath: \.screenshotWorkbenchEnabled,
            persistedConfigurationKeyPath: \.screenshotWorkbenchShortcutConfiguration,
            configurationProperty: \.screenshotWorkbenchShortcutConfiguration,
            enabledProperty: \.screenshotWorkbenchEnabled,
            messageProperty: \.screenshotWorkbenchShortcutMessage,
            autoEnableWhenDisabled: true
        )
    }

    func resetScreenshotWorkbenchShortcut() {
        updateFeatureShortcutConfiguration(
            .screenshotWorkbenchDefault,
            action: .screenshotWorkbench,
            service: screenshotWorkbenchShortcutService,
            enabledKeyPath: \.screenshotWorkbenchEnabled,
            persistedConfigurationKeyPath: \.screenshotWorkbenchShortcutConfiguration,
            configurationProperty: \.screenshotWorkbenchShortcutConfiguration,
            enabledProperty: \.screenshotWorkbenchEnabled,
            messageProperty: \.screenshotWorkbenchShortcutMessage,
            autoEnableWhenDisabled: screenshotWorkbenchShortcutMessage != nil
        )
    }

    func updateScreenshotOCREnabled(_ isEnabled: Bool) {
        updateFeatureShortcutEnabled(
            isEnabled,
            action: .screenshotOCR,
            service: screenshotOCRShortcutService,
            configuration: screenshotOCRShortcutConfiguration,
            enabledKeyPath: \.screenshotOCREnabled,
            configurationProperty: \.screenshotOCRShortcutConfiguration,
            enabledProperty: \.screenshotOCREnabled,
            messageProperty: \.screenshotOCRShortcutMessage
        )
    }

    func updateScreenshotOCRShortcut(_ shortcut: ShortcutConfiguration) {
        updateFeatureShortcutConfiguration(
            shortcut,
            action: .screenshotOCR,
            service: screenshotOCRShortcutService,
            enabledKeyPath: \.screenshotOCREnabled,
            persistedConfigurationKeyPath: \.screenshotOCRShortcutConfiguration,
            configurationProperty: \.screenshotOCRShortcutConfiguration,
            enabledProperty: \.screenshotOCREnabled,
            messageProperty: \.screenshotOCRShortcutMessage,
            autoEnableWhenDisabled: true
        )
    }

    func resetScreenshotOCRShortcut() {
        updateFeatureShortcutConfiguration(
            .screenshotOCRDefault,
            action: .screenshotOCR,
            service: screenshotOCRShortcutService,
            enabledKeyPath: \.screenshotOCREnabled,
            persistedConfigurationKeyPath: \.screenshotOCRShortcutConfiguration,
            configurationProperty: \.screenshotOCRShortcutConfiguration,
            enabledProperty: \.screenshotOCREnabled,
            messageProperty: \.screenshotOCRShortcutMessage,
            autoEnableWhenDisabled: screenshotOCRShortcutMessage != nil
        )
    }

    func updateScreenshotTranslateEnabled(_ isEnabled: Bool) {
        updateFeatureShortcutEnabled(
            isEnabled,
            action: .screenshotTranslate,
            service: screenshotTranslateShortcutService,
            configuration: screenshotTranslateShortcutConfiguration,
            enabledKeyPath: \.screenshotTranslateEnabled,
            configurationProperty: \.screenshotTranslateShortcutConfiguration,
            enabledProperty: \.screenshotTranslateEnabled,
            messageProperty: \.screenshotTranslateShortcutMessage
        )
    }

    func updateScreenshotTranslateShortcut(_ shortcut: ShortcutConfiguration) {
        updateFeatureShortcutConfiguration(
            shortcut,
            action: .screenshotTranslate,
            service: screenshotTranslateShortcutService,
            enabledKeyPath: \.screenshotTranslateEnabled,
            persistedConfigurationKeyPath: \.screenshotTranslateShortcutConfiguration,
            configurationProperty: \.screenshotTranslateShortcutConfiguration,
            enabledProperty: \.screenshotTranslateEnabled,
            messageProperty: \.screenshotTranslateShortcutMessage,
            autoEnableWhenDisabled: true
        )
    }

    func resetScreenshotTranslateShortcut() {
        updateFeatureShortcutConfiguration(
            .screenshotTranslateDefault,
            action: .screenshotTranslate,
            service: screenshotTranslateShortcutService,
            enabledKeyPath: \.screenshotTranslateEnabled,
            persistedConfigurationKeyPath: \.screenshotTranslateShortcutConfiguration,
            configurationProperty: \.screenshotTranslateShortcutConfiguration,
            enabledProperty: \.screenshotTranslateEnabled,
            messageProperty: \.screenshotTranslateShortcutMessage,
            autoEnableWhenDisabled: screenshotTranslateShortcutMessage != nil
        )
    }

    func updateScreenshotScrollingEnabled(_ isEnabled: Bool) {
        updateFeatureShortcutEnabled(
            isEnabled,
            action: .screenshotScrolling,
            service: screenshotScrollingShortcutService,
            configuration: screenshotScrollingShortcutConfiguration,
            enabledKeyPath: \.screenshotScrollingEnabled,
            configurationProperty: \.screenshotScrollingShortcutConfiguration,
            enabledProperty: \.screenshotScrollingEnabled,
            messageProperty: \.screenshotScrollingShortcutMessage
        )
    }

    func updateScreenshotScrollingShortcut(_ shortcut: ShortcutConfiguration) {
        updateFeatureShortcutConfiguration(
            shortcut,
            action: .screenshotScrolling,
            service: screenshotScrollingShortcutService,
            enabledKeyPath: \.screenshotScrollingEnabled,
            persistedConfigurationKeyPath: \.screenshotScrollingShortcutConfiguration,
            configurationProperty: \.screenshotScrollingShortcutConfiguration,
            enabledProperty: \.screenshotScrollingEnabled,
            messageProperty: \.screenshotScrollingShortcutMessage,
            autoEnableWhenDisabled: true
        )
    }

    func resetScreenshotScrollingShortcut() {
        updateFeatureShortcutConfiguration(
            .screenshotScrollingDefault,
            action: .screenshotScrolling,
            service: screenshotScrollingShortcutService,
            enabledKeyPath: \.screenshotScrollingEnabled,
            persistedConfigurationKeyPath: \.screenshotScrollingShortcutConfiguration,
            configurationProperty: \.screenshotScrollingShortcutConfiguration,
            enabledProperty: \.screenshotScrollingEnabled,
            messageProperty: \.screenshotScrollingShortcutMessage,
            autoEnableWhenDisabled: screenshotScrollingShortcutMessage != nil
        )
    }

    func updateScreenshotTranslationTarget(_ target: AITranslationTarget) {
        config.screenshotTranslationTarget = target
        screenshotTranslationTarget = target
    }

    func updateScreenshotAutoCopyResult(_ isEnabled: Bool) {
        config.screenshotAutoCopyResult = isEnabled
        screenshotAutoCopyResult = isEnabled
    }

    func openScreenRecordingSystemSettings() {
        screenRecordingPermissionService.openSystemSettings()
    }

    private func updateFeatureShortcutEnabled(
        _ isEnabled: Bool,
        action: GlobalShortcutAction,
        service: InlineAIPolishShortcutService,
        configuration: ShortcutConfiguration,
        enabledKeyPath: WritableKeyPath<UserDefaultsConfig, Bool>,
        configurationProperty: ReferenceWritableKeyPath<SettingsViewModel, ShortcutConfiguration>,
        enabledProperty: ReferenceWritableKeyPath<SettingsViewModel, Bool>,
        messageProperty: ReferenceWritableKeyPath<SettingsViewModel, String?>
    ) {
        if isEnabled == false {
            _ = service.setEnabled(false, configuration: configuration)
            self[keyPath: enabledProperty] = false
            self[keyPath: messageProperty] = nil
            refreshAutomaticPastePermissionState()
            return
        }

        if hasInAppConflict(for: configuration, excluding: action) {
            self[keyPath: enabledProperty] = false
            config[keyPath: enabledKeyPath] = false
            self[keyPath: messageProperty] = L10n.string("ai.inline-polish.shortcut.conflict")
            refreshAutomaticPastePermissionState()
            return
        }

        let state = service.setEnabled(true, configuration: configuration)
        applyFeatureShortcutState(
            state,
            attemptedEnable: true,
            enabledKeyPath: enabledKeyPath,
            configurationProperty: configurationProperty,
            enabledProperty: enabledProperty,
            messageProperty: messageProperty,
            fallbackConfiguration: configuration
        )
    }

    private func updateFeatureShortcutConfiguration(
        _ shortcut: ShortcutConfiguration,
        action: GlobalShortcutAction,
        service: InlineAIPolishShortcutService,
        enabledKeyPath: WritableKeyPath<UserDefaultsConfig, Bool>,
        persistedConfigurationKeyPath: WritableKeyPath<UserDefaultsConfig, ShortcutConfiguration>,
        configurationProperty: ReferenceWritableKeyPath<SettingsViewModel, ShortcutConfiguration>,
        enabledProperty: ReferenceWritableKeyPath<SettingsViewModel, Bool>,
        messageProperty: ReferenceWritableKeyPath<SettingsViewModel, String?>,
        autoEnableWhenDisabled: Bool
    ) {
        guard shortcut.isValid else {
            self[keyPath: messageProperty] = L10n.string(
                "Choose a shortcut with at least one modifier and a non-reserved key."
            )
            self[keyPath: configurationProperty] = config[keyPath: persistedConfigurationKeyPath]
            return
        }

        if hasInAppConflict(for: shortcut, excluding: action) {
            self[keyPath: messageProperty] = L10n.string("ai.inline-polish.shortcut.conflict")
            self[keyPath: configurationProperty] = config[keyPath: persistedConfigurationKeyPath]
            return
        }

        if self[keyPath: enabledProperty] == false && autoEnableWhenDisabled {
            updateFeatureShortcutEnabled(
                true,
                action: action,
                service: service,
                configuration: shortcut,
                enabledKeyPath: enabledKeyPath,
                configurationProperty: configurationProperty,
                enabledProperty: enabledProperty,
                messageProperty: messageProperty
            )
            return
        }

        let state = service.updateConfiguration(shortcut)
        applyFeatureShortcutState(
            state,
            attemptedEnable: false,
            enabledKeyPath: enabledKeyPath,
            configurationProperty: configurationProperty,
            enabledProperty: enabledProperty,
            messageProperty: messageProperty,
            fallbackConfiguration: config[keyPath: persistedConfigurationKeyPath]
        )
    }

    private func syncRuntimeShortcutRegistrationDiagnostics() {
        if case .conflict(_, let status) = shortcutService.registrationState {
            shortcutMessage = String(
                format: L10n.string("Shortcut registration failed (%lld). Choose another shortcut."),
                Int64(status)
            )
        }
        syncSingleFeatureDiagnostic(
            isEnabled: inlineAIPolishEnabled,
            state: inlineAIPolishShortcutService.registrationState,
            messageProperty: \.inlineAIPolishShortcutMessage
        )
        syncSingleFeatureDiagnostic(
            isEnabled: inlineAITranslateEnabled,
            state: inlineAITranslateShortcutService.registrationState,
            messageProperty: \.inlineAITranslateShortcutMessage
        )
        syncSingleFeatureDiagnostic(
            isEnabled: screenshotWorkbenchEnabled,
            state: screenshotWorkbenchShortcutService.registrationState,
            messageProperty: \.screenshotWorkbenchShortcutMessage
        )
        syncSingleFeatureDiagnostic(
            isEnabled: screenshotOCREnabled,
            state: screenshotOCRShortcutService.registrationState,
            messageProperty: \.screenshotOCRShortcutMessage
        )
        syncSingleFeatureDiagnostic(
            isEnabled: screenshotTranslateEnabled,
            state: screenshotTranslateShortcutService.registrationState,
            messageProperty: \.screenshotTranslateShortcutMessage
        )
        syncSingleFeatureDiagnostic(
            isEnabled: screenshotScrollingEnabled,
            state: screenshotScrollingShortcutService.registrationState,
            messageProperty: \.screenshotScrollingShortcutMessage
        )
    }

    private func syncSingleFeatureDiagnostic(
        isEnabled: Bool,
        state: ShortcutRegistrationState,
        messageProperty: ReferenceWritableKeyPath<SettingsViewModel, String?>
    ) {
        guard isEnabled else { return }
        if case .conflict = state {
            self[keyPath: messageProperty] = L10n.string("ai.inline-polish.shortcut.conflict")
        }
    }

    private func applyFeatureShortcutState(
        _ state: ShortcutRegistrationState,
        attemptedEnable: Bool,
        enabledKeyPath: WritableKeyPath<UserDefaultsConfig, Bool>?,
        configurationProperty: ReferenceWritableKeyPath<SettingsViewModel, ShortcutConfiguration>,
        enabledProperty: ReferenceWritableKeyPath<SettingsViewModel, Bool>,
        messageProperty: ReferenceWritableKeyPath<SettingsViewModel, String?>,
        fallbackConfiguration: ShortcutConfiguration
    ) {
        self[keyPath: configurationProperty] = fallbackConfiguration
        switch state {
        case .registered(let registeredConfiguration):
            if attemptedEnable {
                self[keyPath: enabledProperty] = true
            }
            self[keyPath: configurationProperty] = registeredConfiguration
            self[keyPath: messageProperty] = nil
        case .unregistered:
            if let enabledKeyPath {
                self[keyPath: enabledProperty] = config[keyPath: enabledKeyPath]
            }
            self[keyPath: messageProperty] = nil
        case .invalid:
            if attemptedEnable {
                self[keyPath: enabledProperty] = false
            }
            self[keyPath: messageProperty] = L10n.string(
                "Choose a shortcut with at least one modifier and a non-reserved key."
            )
        case .conflict:
            if attemptedEnable {
                self[keyPath: enabledProperty] = false
            }
            self[keyPath: messageProperty] = L10n.string("ai.inline-polish.shortcut.conflict")
        }
        refreshAutomaticPastePermissionState()
    }

    private func hasInAppConflict(
        for shortcut: ShortcutConfiguration,
        excluding excludedAction: GlobalShortcutAction
    ) -> Bool {
        if excludedAction != .showMainPanel && shortcut == shortcutConfiguration {
            return true
        }
        if excludedAction != .inlineAIPolish
            && inlineAIPolishEnabled
            && shortcut == inlineAIPolishShortcutConfiguration {
            return true
        }
        if excludedAction != .inlineAITranslate
            && inlineAITranslateEnabled
            && shortcut == inlineAITranslateShortcutConfiguration {
            return true
        }
        if excludedAction != .screenshotWorkbench
            && screenshotWorkbenchEnabled
            && shortcut == screenshotWorkbenchShortcutConfiguration {
            return true
        }
        if excludedAction != .screenshotOCR
            && screenshotOCREnabled
            && shortcut == screenshotOCRShortcutConfiguration {
            return true
        }
        if excludedAction != .screenshotTranslate
            && screenshotTranslateEnabled
            && shortcut == screenshotTranslateShortcutConfiguration {
            return true
        }
        if excludedAction != .screenshotScrolling
            && screenshotScrollingEnabled
            && shortcut == screenshotScrollingShortcutConfiguration {
            return true
        }
        for (slotNumber, slotShortcut) in config.enabledPinnedSlotShortcutConfigurations {
            if excludedAction != .pinnedSlot(slotNumber) && shortcut == slotShortcut {
                return true
            }
        }
        return false
    }

    private func applyInlineAITranslateShortcutState(
        _ state: ShortcutRegistrationState,
        attemptedEnable: Bool
    ) {
        inlineAITranslateShortcutConfiguration = config.inlineAITranslateShortcutConfiguration
        switch state {
        case .registered(let configuration):
            inlineAITranslateEnabled = true
            inlineAITranslateShortcutConfiguration = configuration
            inlineAITranslateShortcutMessage = nil
        case .unregistered:
            inlineAITranslateEnabled = config.inlineAITranslateEnabled
            inlineAITranslateShortcutMessage = nil
        case .invalid:
            if attemptedEnable { inlineAITranslateEnabled = false }
            inlineAITranslateShortcutMessage = L10n.string(
                "Choose a shortcut with at least one modifier and a non-reserved key."
            )
        case .conflict:
            if attemptedEnable { inlineAITranslateEnabled = false }
            inlineAITranslateShortcutMessage = L10n.string("ai.inline-polish.shortcut.conflict")
        }
        refreshAutomaticPastePermissionState()
    }

    private func applyInlineAIPolishShortcutState(
        _ state: ShortcutRegistrationState,
        attemptedEnable: Bool
    ) {
        inlineAIPolishShortcutConfiguration = config.inlineAIPolishShortcutConfiguration
        switch state {
        case .registered(let configuration):
            inlineAIPolishEnabled = true
            inlineAIPolishShortcutConfiguration = configuration
            inlineAIPolishShortcutMessage = nil
        case .unregistered:
            inlineAIPolishEnabled = config.inlineAIPolishEnabled
            inlineAIPolishShortcutMessage = nil
        case .invalid:
            if attemptedEnable { inlineAIPolishEnabled = false }
            inlineAIPolishShortcutMessage = L10n.string(
                "Choose a shortcut with at least one modifier and a non-reserved key."
            )
        case .conflict:
            if attemptedEnable { inlineAIPolishEnabled = false }
            inlineAIPolishShortcutMessage = L10n.string("ai.inline-polish.shortcut.conflict")
        }
        refreshAutomaticPastePermissionState()
    }

    private func addBlockedApp(bundleID: String, displayName: String) {
        guard BlockedAppEntry.isValidBundleID(bundleID) else {
            blockedAppErrorMessage = L10n.string("Enter a valid bundle identifier, for example com.apple.Safari.")
            return
        }
        var entries = config.blockedApps
        let now = Date()
        if let index = entries.firstIndex(where: { $0.bundleID == bundleID }) {
            entries[index].displayName = displayName
            entries[index].isEnabled = true
            entries[index].updatedAt = now
        } else {
            entries.append(BlockedAppEntry(bundleID: bundleID, displayName: displayName, createdAt: now, updatedAt: now))
        }
        config.blockedApps = entries.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        blockedApps = config.blockedApps
        blockedAppBundleID = ""
        blockedAppDisplayName = ""
        blockedAppErrorMessage = nil
    }

    private func addApplicationRule(
        bundleID: String,
        displayName: String,
        action: ApplicationRuleAction
    ) {
        do {
            let rule = try ApplicationRule(
                bundleID: bundleID,
                displayName: displayName.isEmpty ? bundleID : displayName,
                action: action
            )
            guard applicationRules.contains(where: { $0.bundleID == rule.bundleID }) == false else {
                applicationRuleErrorMessage = L10n.string("Enter a valid bundle identifier, for example com.apple.Safari.")
                return
            }
            applicationRules.append(rule)
            persistApplicationRules()
            clearApplicationRuleEditor()
        } catch {
            applicationRuleErrorMessage = L10n.string("Enter a valid bundle identifier, for example com.apple.Safari.")
        }
    }

    private func persistApplicationRules() {
        config.applicationRules = applicationRules
        applicationRules = config.applicationRules
        applicationRuleErrorMessage = nil
    }

    private func clearApplicationRuleEditor() {
        editingApplicationRuleID = nil
        applicationRuleBundleID = ""
        applicationRuleDisplayName = ""
    }

    func refreshAutomaticPastePermissionState() {
        let missingAccessibility = accessibilityPermissionService.hasAccessibilityPermission == false
        isAutomaticPastePermissionRequired = automaticPasteEnabled && missingAccessibility
        isInlineAIPolishPermissionRequired = inlineAIPolishEnabled && missingAccessibility
        isInlineAITranslatePermissionRequired = inlineAITranslateEnabled && missingAccessibility
        let anyScreenshotShortcutEnabled = screenshotWorkbenchEnabled
            || screenshotOCREnabled
            || screenshotTranslateEnabled
            || screenshotScrollingEnabled
        isScreenRecordingPermissionRequired = anyScreenshotShortcutEnabled
            && screenRecordingPermissionService.hasScreenRecordingPermission == false
    }

    private func refreshAISettingsState() {
        do {
            hasStoredAIAPIKey = try aiCredentialStore.hasAPIKey()
        } catch {
            hasStoredAIAPIKey = false
            aiCredentialMessage = L10n.string("ai.settings.key-status-failed")
        }
        refreshAITokenUsage()
    }

    private func refreshAITokenUsage() {
        guard let aiTokenUsageRepository else {
            allModelsAIUsage = .zero
            selectedModelAIUsage = .zero
            return
        }
        do {
            allModelsAIUsage = try aiTokenUsageRepository.summary()
            selectedModelAIUsage = try aiTokenUsageRepository.summary(modelIdentifier: aiModelIdentifier)
        } catch {
            allModelsAIUsage = .zero
            selectedModelAIUsage = .zero
        }
    }
}

extension Notification.Name {
    static let clearAllDataRequested = Notification.Name("clearAllDataRequested")
    static let aiTokenUsageDidChange = Notification.Name("aiTokenUsageDidChange")
}
